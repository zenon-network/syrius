import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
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
    final Digest digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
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
