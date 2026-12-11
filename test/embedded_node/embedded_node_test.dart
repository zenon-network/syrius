import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('EmbeddedNode library search & SHA-256 verification (P2)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('syrius_embedded_node_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('committed libznn.manifest.json parses cleanly with valid SHA-256 '
        'hashes for all 3 desktop platforms', () {
      final String manifestJson = File(
        kLibznnManifestAssetPath,
      ).readAsStringSync();
      final Map<String, String> hashes =
          EmbeddedNode.parseManifestExpectedSha256(manifestJson);

      expect(
        hashes.keys,
        containsAll(<String>['libznn.so', 'libznn.dylib', 'libznn.dll']),
      );
      for (final String digest in hashes.values) {
        expect(digest, matches(RegExp(r'^[0-9a-f]{64}$')));
      }
    });

    test('release search paths never include Directory.current (prevents '
        'CWD library planting)', () {
      final List<String> macDirs = EmbeddedNode.resolveTrustedSearchDirectories(
        resolvedExecutablePath:
            '/Applications/Syrius.app/Contents/MacOS/syrius',
        isMacOS: true,
        allowDebugRepoFallback: false,
        debugWorkingDirectory: '/tmp/untrusted-cwd',
      );
      expect(macDirs.map(path.normalize).toList(), <String>[
        path.normalize('/Applications/Syrius.app/Contents/Resources'),
        path.normalize('/Applications/Syrius.app/Contents/MacOS'),
      ]);
      expect(macDirs, isNot(contains('/tmp/untrusted-cwd')));

      final List<String> linuxDirs =
          EmbeddedNode.resolveTrustedSearchDirectories(
            resolvedExecutablePath: '/opt/syrius/syrius',
            isMacOS: false,
            allowDebugRepoFallback: false,
            debugWorkingDirectory: '/tmp/untrusted-cwd',
          );
      expect(linuxDirs, <String>['/opt/syrius']);
      expect(linuxDirs, isNot(contains('/tmp/untrusted-cwd')));
    });

    test('rejects tampered binary whose SHA-256 mismatches manifest before '
        'calling DynamicLibrary.open', () async {
      final Directory bundleDir = Directory(
        path.join(tempRoot.path, 'app', 'Contents', 'Resources'),
      )..createSync(recursive: true);
      final Directory macOsDir = Directory(
        path.join(tempRoot.path, 'app', 'Contents', 'MacOS'),
      )..createSync(recursive: true);
      final File fakeBlob = File(path.join(bundleDir.path, 'libznn.dylib'))
        ..writeAsBytesSync(utf8.encode('tampered malicious payload'));

      final String manifestJson = json.encode(<String, Object>{
        'blobs': <String, Object>{
          'lib/embedded_node/blobs/libznn.dylib': <String, Object>{
            'extracted_sha256': '0' * 64,
          },
        },
      });

      bool openCalled = false;
      await expectLater(
        EmbeddedNode.initializeNodeLib(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          manifestJson: manifestJson,
          resolvedExecutablePath: path.join(macOsDir.path, 'syrius'),
          isMacOS: true,
          isWindows: false,
          allowDebugRepoFallback: false,
          openLibrary: (String _) {
            openCalled = true;
            throw StateError('must not open unverified binary');
          },
        ),
        throwsA(
          isA<ZnnSdkException>().having(
            (ZnnSdkException e) => e.message,
            'message',
            contains('integrity verification failed'),
          ),
        ),
      );
      expect(openCalled, isFalse);
      expect(fakeBlob.existsSync(), isTrue);
    });

    test(
      'rejects symlinked libznn binary before calling DynamicLibrary.open',
      () async {
        final Directory bundleDir = Directory(
          path.join(tempRoot.path, 'linux_bundle'),
        )..createSync(recursive: true);
        final File externalTarget = File(path.join(tempRoot.path, 'evil.so'))
          ..writeAsBytesSync(utf8.encode('evil'));
        final String validHash = HEX.encode(
          await Crypto.sha256Bytes(externalTarget.readAsBytesSync()),
        );
        Link(
          path.join(bundleDir.path, 'libznn.so'),
        ).createSync(externalTarget.path);

        final String manifestJson = json.encode(<String, Object>{
          'blobs': <String, Object>{
            'lib/embedded_node/blobs/libznn.so': <String, Object>{
              'extracted_sha256': validHash,
            },
          },
        });

        bool openCalled = false;
        await expectLater(
          EmbeddedNode.initializeNodeLib(
            capabilities: const RuntimePlatformCapabilities.linux(),
            manifestJson: manifestJson,
            resolvedExecutablePath: path.join(bundleDir.path, 'syrius'),
            isMacOS: false,
            isWindows: false,
            allowDebugRepoFallback: false,
            openLibrary: (String _) {
              openCalled = true;
              throw StateError('must not open symlink');
            },
          ),
          throwsA(
            isA<ZnnSdkException>().having(
              (ZnnSdkException e) => e.message,
              'message',
              contains('symbolic link'),
            ),
          ),
        );
        expect(openCalled, isFalse);
      },
    );

    test('invokes DynamicLibrary.open only after SHA-256 matches manifest '
        'and ignores planted binary in CWD', () async {
      final Directory cwdDir = Directory(path.join(tempRoot.path, 'cwd'))
        ..createSync(recursive: true);
      final Directory bundleDir = Directory(path.join(tempRoot.path, 'bundle'))
        ..createSync(recursive: true);

      // Planted attacker file in CWD with wrong bytes.
      File(
        path.join(cwdDir.path, 'libznn.so'),
      ).writeAsBytesSync(utf8.encode('planted attacker library'));

      // Authentic bundled file.
      final List<int> authenticBytes = utf8.encode('authentic-libznn-bytes');
      final File bundledFile = File(path.join(bundleDir.path, 'libznn.so'))
        ..writeAsBytesSync(authenticBytes);
      final String expectedHash = HEX.encode(
        await Crypto.sha256Bytes(authenticBytes),
      );

      final String manifestJson = json.encode(<String, Object>{
        'blobs': <String, Object>{
          'lib/embedded_node/blobs/libznn.so': <String, Object>{
            'extracted_sha256': expectedHash,
          },
        },
      });

      String? openedPath;
      await expectLater(
        EmbeddedNode.initializeNodeLib(
          capabilities: const RuntimePlatformCapabilities.linux(),
          manifestJson: manifestJson,
          resolvedExecutablePath: path.join(bundleDir.path, 'syrius'),
          isMacOS: false,
          isWindows: false,
          allowDebugRepoFallback: false,
          debugWorkingDirectory: cwdDir.path,
          openLibrary: (String libraryPath) {
            openedPath = libraryPath;
            // Throw sentinel after verifying the exact opened path so we don't
            // attempt dlopen on synthetic test bytes.
            throw const _VerifiedOpenSentinel();
          },
        ),
        throwsA(isA<_VerifiedOpenSentinel>()),
      );
      expect(openedPath, bundledFile.path);
    });

    test('runNode unregisters embeddedIsolate stop port when library '
        'initialization fails', () async {
      IsolateNameServer.removePortNameMapping('embeddedIsolate');
      await expectLater(
        EmbeddedNode.runNode(<String>['not-valid-manifest-json']),
        throwsFormatException,
      );
      expect(IsolateNameServer.lookupPortByName('embeddedIsolate'), isNull);
      expect(EmbeddedNode.stopNode(), isFalse);
    });

    test('computeFileSha256Hex matches NIST vectors, block-padding boundaries, '
        'multi-chunk streams, and committed libznn manifest', () async {
      // NIST empty input vector.
      final File emptyFile = File(path.join(tempRoot.path, 'empty.bin'))
        ..writeAsBytesSync(const <int>[]);
      expect(
        await EmbeddedNode.computeFileSha256Hex(emptyFile),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );

      // NIST "abc" vector.
      final File abcFile = File(path.join(tempRoot.path, 'abc.bin'))
        ..writeAsBytesSync(utf8.encode('abc'));
      expect(
        await EmbeddedNode.computeFileSha256Hex(abcFile),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );

      // Padding boundary lengths (55, 56, 63, 64, 65, 128) + multi-chunk
      // 300 KB payload compared directly against SDK Crypto.sha256Bytes.
      for (final int length in const <int>[
        55,
        56,
        63,
        64,
        65,
        128,
        300 * 1024 + 17,
      ]) {
        final List<int> payload = List<int>.generate(
          length,
          (int i) => (i * 31 + 7) & 0xff,
        );
        final File f = File(path.join(tempRoot.path, 'len_$length.bin'))
          ..writeAsBytesSync(payload);
        final String expected = HEX
            .encode(await Crypto.sha256Bytes(payload))
            .toLowerCase();
        expect(await EmbeddedNode.computeFileSha256Hex(f), expected);
      }

      // Verify real committed desktop blob against libznn.manifest.json.
      final File dylib = File('lib/embedded_node/blobs/libznn.dylib');
      if (dylib.existsSync()) {
        final Map<String, String> manifestHashes =
            EmbeddedNode.parseManifestExpectedSha256(
              File(kLibznnManifestAssetPath).readAsStringSync(),
            );
        expect(
          await EmbeddedNode.computeFileSha256Hex(dylib),
          manifestHashes['libznn.dylib'],
        );
      }
    });
  });
}

class _VerifiedOpenSentinel implements Exception {
  const _VerifiedOpenSentinel();
}
