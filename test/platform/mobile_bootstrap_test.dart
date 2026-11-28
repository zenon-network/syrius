import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('Mobile ZNN path bootstrap', () {
    late Directory tempRoot;
    late ZnnPaths previousPaths;

    setUp(() {
      previousPaths = znnDefaultPaths;
      tempRoot = Directory.systemTemp.createTempSync('syrius_mobile_boot_');
    });

    tearDown(() {
      configureZnnPaths(previousPaths);
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'configures Android paths inside app support without reading HOME',
      () async {
        final List<String> excludedPaths = <String>[];

        final ZnnPaths paths = await configureAppZnnDataDirectories(
          capabilities: const RuntimePlatformCapabilities.android(),
          customDirectoryName: '',
          getAppSupportDirectory: () async => tempRoot,
          getDesktopDefaultDirectory: () => throw StateError(
            'Desktop default path getter must not be invoked on mobile',
          ),
          excludeFromIosBackup: (String dirPath) async {
            excludedPaths.add(dirPath);
          },
        );

        expect(paths.main.path, path.join(tempRoot.path, 'znn'));
        expect(paths.wallet.path, path.join(tempRoot.path, 'znn', 'wallet'));
        expect(paths.cache.path, path.join(tempRoot.path, 'znn', 'syrius'));
        expect(paths.main.existsSync(), isTrue);
        expect(paths.wallet.existsSync(), isTrue);
        expect(paths.cache.existsSync(), isTrue);
        expect(znnDefaultWalletDirectory.path, paths.wallet.path);
        expect(
          KeyStoreWalletFile.keyStoreWalletManager.walletPath.path,
          paths.wallet.path,
        );
        expect(excludedPaths, isEmpty);
      },
    );

    test(
      'configures iOS paths inside app support and excludes wallet from backup',
      () async {
        final List<String> excludedPaths = <String>[];

        final ZnnPaths paths = await configureAppZnnDataDirectories(
          capabilities: const RuntimePlatformCapabilities.ios(),
          customDirectoryName: '',
          getAppSupportDirectory: () async => tempRoot,
          getDesktopDefaultDirectory: () => throw StateError(
            'Desktop default path getter must not be invoked on mobile',
          ),
          excludeFromIosBackup: (String dirPath) async {
            excludedPaths.add(dirPath);
          },
        );

        expect(paths.wallet.existsSync(), isTrue);
        expect(excludedPaths, <String>[paths.wallet.path]);
      },
    );

    test(
      'uses persistent cache directory for HydratedBloc on mobile',
      () async {
        final ZnnPaths mobilePaths = ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'znn')),
          wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
          cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
        );
        bool tempDirRequested = false;

        final Directory hydratedDir = await resolveHydratedStorageDirectory(
          capabilities: const RuntimePlatformCapabilities.ios(),
          paths: mobilePaths,
          customDirectoryName: '',
          getTempDirectory: () async {
            tempDirRequested = true;
            return tempRoot;
          },
        );

        expect(tempDirRequested, isFalse);
        expect(
          hydratedDir.path,
          path.join(mobilePaths.cache.path, 'hydrated_bloc'),
        );
        expect(hydratedDir.existsSync(), isTrue);
      },
    );

    test(
      'preserves desktop temp directory for HydratedBloc when no custom dir',
      () async {
        final ZnnPaths desktopPaths = ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'znn')),
          wallet: Directory(path.join(tempRoot.path, 'znn', 'wallet')),
          cache: Directory(path.join(tempRoot.path, 'znn', 'syrius')),
        );
        final Directory fakeTemp = Directory(
          path.join(tempRoot.path, 'desktop_tmp'),
        );

        final Directory hydratedDir = await resolveHydratedStorageDirectory(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          paths: desktopPaths,
          customDirectoryName: '',
          getTempDirectory: () async => fakeTemp,
        );

        expect(hydratedDir.path, fakeTemp.path);
        expect(hydratedDir.existsSync(), isTrue);
      },
    );
  });
}
