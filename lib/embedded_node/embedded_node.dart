import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:hex/hex.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Flutter asset path for the committed `libznn` provenance manifest.
const String kLibznnManifestAssetPath =
    'lib/embedded_node/blobs/libznn.manifest.json';

/// Exception thrown when the native `libznn` shared library cannot be found.
ZnnSdkException invalidZnnLibPathException = ZnnSdkException(
  'Library libznn could not be found',
);

final RegExp _sha256HexPattern = RegExp(r'^[0-9a-f]{64}$');

typedef _StopNodeFunc = Pointer<Utf8> Function();
_StopNodeFunc? _stopNodeFunction;

typedef _RunNodeFunc = Pointer<Utf8> Function();
_RunNodeFunc? _runNodeFunction;

/// Manages loading, integrity verification, running, and stopping the embedded
/// Zenon node library.
class EmbeddedNode {
  /// Loads the bundled `libznn.manifest.json` content on the root isolate so
  /// it can be forwarded to the embedded-node background isolate.
  static Future<String> loadBundledManifestJson() async {
    try {
      return await rootBundle.loadString(kLibznnManifestAssetPath);
    } on Object {
      if (kDebugMode) {
        final File localManifest = File(kLibznnManifestAssetPath);
        if (localManifest.existsSync()) {
          return await localManifest.readAsString();
        }
      }
      rethrow;
    }
  }

  /// Parses `libznn.manifest.json` and returns a map of library file name
  /// (`libznn.so`, `libznn.dylib`, `libznn.dll`) to expected lowercase SHA-256
  /// hex digest.
  @visibleForTesting
  static Map<String, String> parseManifestExpectedSha256(String manifestJson) {
    final Object? decoded = json.decode(manifestJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid libznn manifest JSON root');
    }
    final Object? blobs = decoded['blobs'];
    if (blobs is! Map<String, dynamic>) {
      throw const FormatException('Invalid libznn manifest blobs section');
    }
    final Map<String, String> hashes = <String, String>{};
    for (final MapEntry<String, dynamic> entry in blobs.entries) {
      final Object? value = entry.value;
      if (value is! Map<String, dynamic>) {
        continue;
      }
      final Object? rawHash = value['extracted_sha256'];
      if (rawHash is! String) {
        continue;
      }
      final String normalized = rawHash.trim().toLowerCase();
      if (!_sha256HexPattern.hasMatch(normalized)) {
        throw FormatException(
          'Invalid extracted_sha256 in libznn manifest for ${entry.key}',
        );
      }
      hashes[path.basename(entry.key)] = normalized;
    }
    return hashes;
  }

  /// Returns the ordered list of trusted bundle directories searched for
  /// `libznn`.
  ///
  /// Release builds ONLY search the application bundle / executable directory
  /// and never search [Directory.current] (preventing library-planting
  /// attacks). Debug builds additionally fall back to
  /// `<cwd>/lib/embedded_node/blobs` after bundle locations for local
  /// `flutter run` development.
  @visibleForTesting
  static List<String> resolveTrustedSearchDirectories({
    required String resolvedExecutablePath,
    required bool isMacOS,
    required bool allowDebugRepoFallback,
    String? debugWorkingDirectory,
  }) {
    final String executableDir = path.dirname(resolvedExecutablePath);
    final List<String> dirs = <String>[
      if (isMacOS) path.join(path.dirname(executableDir), 'Resources'),
      executableDir,
    ];
    if (allowDebugRepoFallback) {
      final String cwd = debugWorkingDirectory ?? Directory.current.path;
      dirs.add(path.join(cwd, 'lib', 'embedded_node', 'blobs'));
    }
    return dirs;
  }

  /// Resolves the platform-specific `libznn` binary file name.
  @visibleForTesting
  static String libraryFileNameForPlatform({
    required bool isMacOS,
    required bool isWindows,
  }) {
    if (isMacOS) {
      return 'libznn.dylib';
    }
    if (isWindows) {
      return 'libznn.dll';
    }
    return 'libznn.so';
  }

  static String? _loadManifestFromDiskFallback({
    required String resolvedExecutablePath,
    required bool isMacOS,
    required bool allowDebugRepoFallback,
    String? debugWorkingDirectory,
  }) {
    final String executableDir = path.dirname(resolvedExecutablePath);
    final List<String> candidateManifestPaths = <String>[
      if (isMacOS)
        path.join(
          path.dirname(executableDir),
          'Frameworks',
          'App.framework',
          'Resources',
          'flutter_assets',
          kLibznnManifestAssetPath,
        )
      else
        path.join(
          executableDir,
          'data',
          'flutter_assets',
          kLibznnManifestAssetPath,
        ),
      if (allowDebugRepoFallback)
        path.join(
          debugWorkingDirectory ?? Directory.current.path,
          kLibznnManifestAssetPath,
        ),
    ];

    for (final String candidate in candidateManifestPaths) {
      if (FileSystemEntity.typeSync(candidate, followLinks: false) ==
          FileSystemEntityType.file) {
        return File(candidate).readAsStringSync();
      }
    }
    return null;
  }

  /// Locates, verifies against `libznn.manifest.json`, and loads the native
  /// `libznn` dynamic library and its symbols.
  static Future<void> initializeNodeLib({
    PlatformCapabilities? capabilities,
    String? manifestJson,
    @visibleForTesting String? resolvedExecutablePath,
    @visibleForTesting bool? isMacOS,
    @visibleForTesting bool? isWindows,
    @visibleForTesting bool? allowDebugRepoFallback,
    @visibleForTesting String? debugWorkingDirectory,
    @visibleForTesting DynamicLibrary Function(String libraryPath)? openLibrary,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!caps.supportsEmbeddedNode) {
      throw UnsupportedError(
        'Embedded node is not supported on this platform.',
      );
    }

    final bool effectiveMacOS = isMacOS ?? Platform.isMacOS;
    final bool effectiveWindows = isWindows ?? Platform.isWindows;
    final bool effectiveDebugFallback = allowDebugRepoFallback ?? kDebugMode;
    final String executablePath =
        resolvedExecutablePath ?? Platform.resolvedExecutable;
    final String fileName = libraryFileNameForPlatform(
      isMacOS: effectiveMacOS,
      isWindows: effectiveWindows,
    );

    final String? effectiveManifest =
        (manifestJson != null && manifestJson.trim().isNotEmpty)
        ? manifestJson
        : _loadManifestFromDiskFallback(
            resolvedExecutablePath: executablePath,
            isMacOS: effectiveMacOS,
            allowDebugRepoFallback: effectiveDebugFallback,
            debugWorkingDirectory: debugWorkingDirectory,
          );
    if (effectiveManifest == null) {
      Logger('EmbeddedNode').log(
        Level.SEVERE,
        'Could not locate libznn provenance manifest for integrity '
        'verification',
      );
      throw ZnnSdkException(
        'Library libznn provenance manifest is missing; refusing to load',
      );
    }

    final Map<String, String> expectedHashes = parseManifestExpectedSha256(
      effectiveManifest,
    );
    final String? expectedSha256 = expectedHashes[fileName];
    if (expectedSha256 == null) {
      Logger('EmbeddedNode').log(
        Level.SEVERE,
        'No expected SHA-256 recorded in libznn manifest for $fileName',
      );
      throw ZnnSdkException(
        'Library libznn integrity hash missing for $fileName',
      );
    }

    final List<String> searchDirs = resolveTrustedSearchDirectories(
      resolvedExecutablePath: executablePath,
      isMacOS: effectiveMacOS,
      allowDebugRepoFallback: effectiveDebugFallback,
      debugWorkingDirectory: debugWorkingDirectory,
    );

    String? libraryPath;
    for (final String dir in searchDirs) {
      final String candidate = path.join(dir, fileName);
      final FileSystemEntityType entityType = FileSystemEntity.typeSync(
        candidate,
        followLinks: false,
      );
      if (entityType == FileSystemEntityType.link) {
        Logger(
          'EmbeddedNode',
        ).log(Level.SEVERE, 'Refusing to load symlinked libznn at $candidate');
        throw ZnnSdkException('Library libznn must not be a symbolic link');
      }
      if (entityType == FileSystemEntityType.file) {
        libraryPath = candidate;
        break;
      }
    }

    if (libraryPath == null) {
      Logger('EmbeddedNode').log(Level.SEVERE, 'Could not locate $fileName');
      throw invalidZnnLibPathException;
    }

    final String actualSha256 = await computeFileSha256Hex(File(libraryPath));
    // Note: macOS release builds currently bundle libznn.dylib unmodified into
    // Contents/Resources, so its bytes match the upstream manifest SHA-256. If
    // macOS Developer ID notarization is enabled later, `codesign` will rewrite
    // nested Mach-O binaries; at that point record the post-signing hash at
    // build time or verify the macOS code-signing identity instead.
    if (actualSha256 != expectedSha256) {
      Logger('EmbeddedNode').log(
        Level.SEVERE,
        'SHA-256 mismatch for $libraryPath: expected $expectedSha256, '
        'got $actualSha256',
      );
      throw ZnnSdkException(
        'Library libznn integrity verification failed for $fileName',
      );
    }

    Logger(
      'EmbeddedNode',
    ).log(Level.INFO, 'Loading verified libznn from path $libraryPath');

    // Open the verified dynamic library
    final DynamicLibrary dylib = (openLibrary ?? DynamicLibrary.open)(
      libraryPath,
    );

    final Pointer<NativeFunction<_StopNodeFunc>> stopNodeFunctionPointer = dylib
        .lookup<NativeFunction<_StopNodeFunc>>('StopNode');
    _stopNodeFunction = stopNodeFunctionPointer
        .asFunction<Pointer<Utf8> Function()>();

    final Pointer<NativeFunction<_RunNodeFunc>> runNodeFunctionPointer = dylib
        .lookup<NativeFunction<_RunNodeFunc>>('RunNode');
    _runNodeFunction = runNodeFunctionPointer
        .asFunction<Pointer<Utf8> Function()>();
  }

  /// Starts the embedded node inside an isolate and awaits a stop signal.
  static Future<void> runNode(List<String> args) async {
    if (!platformCapabilities.supportsEmbeddedNode) {
      throw UnsupportedError(
        'Embedded node is not supported on this platform.',
      );
    }
    final ReceivePort commandsPort = ReceivePort();
    final SendPort sendPort = commandsPort.sendPort;

    IsolateNameServer.registerPortWithName(sendPort, 'embeddedIsolate');
    try {
      final String? manifestJson =
          args.isNotEmpty && args.first.trim().isNotEmpty ? args.first : null;
      if (_runNodeFunction == null) {
        await initializeNodeLib(manifestJson: manifestJson);
      }
      _runNodeFunction!();

      final Completer<void> embeddedIsolateCompleter = Completer<void>();
      commandsPort.listen((dynamic event) {
        if (embeddedIsolateCompleter.isCompleted) {
          return;
        }
        try {
          _stopNodeFunction!();
        } finally {
          embeddedIsolateCompleter.complete();
        }
      });
      await embeddedIsolateCompleter.future;
    } finally {
      IsolateNameServer.removePortNameMapping('embeddedIsolate');
      commandsPort.close();
    }
  }

  /// Invokes the native stop function directly in the current isolate.
  static Future<void> stopNodeIsolate() async {
    if (_stopNodeFunction == null) {
      await initializeNodeLib();
    }
    _stopNodeFunction!();
  }

  /// Computes the lowercase hexadecimal SHA-256 digest of [file] by streaming
  /// chunks via [File.openRead] without buffering the entire file in memory.
  @visibleForTesting
  static Future<String> computeFileSha256Hex(File file) async {
    final _StreamingSha256 hasher = _StreamingSha256();
    await file.openRead().forEach(hasher.add);
    return HEX.encode(hasher.digest()).toLowerCase();
  }

  /// Signals the running embedded node isolate to stop.
  ///
  /// Returns `true` if a registered isolate port was found and signaled.
  static bool stopNode() {
    final SendPort? embeddedIsolate = IsolateNameServer.lookupPortByName(
      'embeddedIsolate',
    );
    if (embeddedIsolate != null) {
      embeddedIsolate.send('stop');
      return true;
    }
    return false;
  }
}

/// Incremental FIPS 180-4 SHA-256 hasher operating over streamed chunks with
/// O(1) (~1 KB) working memory instead of allocating a contiguous file buffer.
class _StreamingSha256 {
  static const List<int> _k = <int>[
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ];

  final Uint32List _h = Uint32List.fromList(const <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ]);
  final Uint32List _w = Uint32List(64);
  final Uint8List _buffer = Uint8List(64);
  int _bufferLength = 0;
  int _totalBytes = 0;

  void add(List<int> chunk) {
    final int chunkLen = chunk.length;
    if (chunkLen == 0) {
      return;
    }
    _totalBytes += chunkLen;
    int offset = 0;

    if (_bufferLength > 0) {
      final int needed = 64 - _bufferLength;
      if (chunkLen < needed) {
        for (int i = 0; i < chunkLen; i += 1) {
          _buffer[_bufferLength + i] = chunk[i] & 0xff;
        }
        _bufferLength += chunkLen;
        return;
      }
      for (int i = 0; i < needed; i += 1) {
        _buffer[_bufferLength + i] = chunk[i] & 0xff;
      }
      _compressBlock(_buffer, 0);
      _bufferLength = 0;
      offset = needed;
    }

    while (offset + 64 <= chunkLen) {
      _compressBlock(chunk, offset);
      offset += 64;
    }

    final int remaining = chunkLen - offset;
    if (remaining > 0) {
      for (int i = 0; i < remaining; i += 1) {
        _buffer[i] = chunk[offset + i] & 0xff;
      }
      _bufferLength = remaining;
    }
  }

  Uint8List digest() {
    _buffer[_bufferLength] = 0x80;
    _bufferLength += 1;

    if (_bufferLength > 56) {
      for (int i = _bufferLength; i < 64; i += 1) {
        _buffer[i] = 0;
      }
      _compressBlock(_buffer, 0);
      _bufferLength = 0;
    }

    for (int i = _bufferLength; i < 56; i += 1) {
      _buffer[i] = 0;
    }

    final int highBits = (_totalBytes ~/ 0x20000000) & 0xffffffff;
    final int lowBits = (_totalBytes << 3) & 0xffffffff;
    _buffer[56] = (highBits >>> 24) & 0xff;
    _buffer[57] = (highBits >>> 16) & 0xff;
    _buffer[58] = (highBits >>> 8) & 0xff;
    _buffer[59] = highBits & 0xff;
    _buffer[60] = (lowBits >>> 24) & 0xff;
    _buffer[61] = (lowBits >>> 16) & 0xff;
    _buffer[62] = (lowBits >>> 8) & 0xff;
    _buffer[63] = lowBits & 0xff;

    _compressBlock(_buffer, 0);

    final Uint8List out = Uint8List(32);
    for (int i = 0; i < 8; i += 1) {
      final int word = _h[i];
      out[i * 4] = (word >>> 24) & 0xff;
      out[i * 4 + 1] = (word >>> 16) & 0xff;
      out[i * 4 + 2] = (word >>> 8) & 0xff;
      out[i * 4 + 3] = word & 0xff;
    }
    return out;
  }

  void _compressBlock(List<int> block, int offset) {
    final Uint32List w = _w;
    for (int i = 0; i < 16; i += 1) {
      final int j = offset + (i << 2);
      w[i] =
          ((block[j] & 0xff) << 24) |
          ((block[j + 1] & 0xff) << 16) |
          ((block[j + 2] & 0xff) << 8) |
          (block[j + 3] & 0xff);
    }

    for (int i = 16; i < 64; i += 1) {
      final int w15 = w[i - 15];
      final int s0 =
          (((w15 >>> 7) | (w15 << 25)) ^
              ((w15 >>> 18) | (w15 << 14)) ^
              (w15 >>> 3)) &
          0xffffffff;
      final int w2 = w[i - 2];
      final int s1 =
          (((w2 >>> 17) | (w2 << 15)) ^
              ((w2 >>> 19) | (w2 << 13)) ^
              (w2 >>> 10)) &
          0xffffffff;
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }

    int a = _h[0];
    int b = _h[1];
    int c = _h[2];
    int d = _h[3];
    int e = _h[4];
    int f = _h[5];
    int g = _h[6];
    int h = _h[7];

    for (int i = 0; i < 64; i += 1) {
      final int s1 =
          (((e >>> 6) | (e << 26)) ^
              ((e >>> 11) | (e << 21)) ^
              ((e >>> 25) | (e << 7))) &
          0xffffffff;
      final int ch = ((e & f) ^ ((~e & 0xffffffff) & g)) & 0xffffffff;
      final int temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xffffffff;
      final int s0 =
          (((a >>> 2) | (a << 30)) ^
              ((a >>> 13) | (a << 19)) ^
              ((a >>> 22) | (a << 10))) &
          0xffffffff;
      final int maj = ((a & b) ^ (a & c) ^ (b & c)) & 0xffffffff;
      final int temp2 = (s0 + maj) & 0xffffffff;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    _h[0] = (_h[0] + a) & 0xffffffff;
    _h[1] = (_h[1] + b) & 0xffffffff;
    _h[2] = (_h[2] + c) & 0xffffffff;
    _h[3] = (_h[3] + d) & 0xffffffff;
    _h[4] = (_h[4] + e) & 0xffffffff;
    _h[5] = (_h[5] + f) & 0xffffffff;
    _h[6] = (_h[6] + g) & 0xffffffff;
    _h[7] = (_h[7] + h) & 0xffffffff;
  }
}
