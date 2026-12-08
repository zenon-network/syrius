import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/main.dart'
    show pruneSyriusLogDirectory, redactSensitiveLogText;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/splash/bloc/splash_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart'
    show
        parseDeepLinkAddress,
        parsePositiveDeepLinkAmount,
        redactDeepLinkUriForDisplay;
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

    test('configures iOS paths inside app support and excludes znn root from '
        'backup', () async {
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
      expect(excludedPaths, <String>[paths.main.path]);
    });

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

    test('collapses wallet filename only inside znnDefaultWalletDirectory and '
        'preserves full paths outside it while migrating legacy iOS container '
        'UUID paths', () {
      final Directory newContainerWalletDir = Directory(
        path.join(tempRoot.path, 'NEW-UUID', 'znn', 'wallet'),
      )..createSync(recursive: true);
      final File migratedFile = File(
        path.join(newContainerWalletDir.path, 'main_wallet'),
      )..writeAsStringSync('{}');
      final Directory externalDir = Directory(
        path.join(tempRoot.path, 'external_storage'),
      )..createSync(recursive: true);
      final File externalWalletFile = File(
        path.join(externalDir.path, 'main_wallet'),
      )..writeAsStringSync('{}');
      const String legacyIosPath =
          '/var/mobile/Containers/Data/Application/OLD-UUID/'
          'Library/Application Support/znn/wallet/main_wallet';

      configureZnnPaths(
        ZnnPaths(
          main: Directory(path.join(tempRoot.path, 'NEW-UUID', 'znn')),
          wallet: newContainerWalletDir,
          cache: Directory(
            path.join(tempRoot.path, 'NEW-UUID', 'znn', 'syrius'),
          ),
        ),
      );

      // Wallet inside znnDefaultWalletDirectory collapses to filename.
      expect(
        encodePersistedWalletPath(
          migratedFile.path,
          capabilities: const RuntimePlatformCapabilities.ios(),
        ),
        'main_wallet',
      );
      // Normalized parent matching handles redundant dot segments.
      expect(
        encodePersistedWalletPath(
          path.join(newContainerWalletDir.path, '.', 'main_wallet'),
          capabilities: const RuntimePlatformCapabilities.android(),
        ),
        'main_wallet',
      );
      // Wallet outside znnDefaultWalletDirectory preserves its full path.
      expect(
        encodePersistedWalletPath(
          externalWalletFile.path,
          capabilities: const RuntimePlatformCapabilities.ios(),
        ),
        externalWalletFile.path,
      );
      expect(
        encodePersistedWalletPath(
          legacyIosPath,
          capabilities: const RuntimePlatformCapabilities.ios(),
        ),
        legacyIosPath,
      );
      expect(
        encodePersistedWalletPath(
          '/Users/alice/Library/znn/wallet/main_wallet',
          capabilities: const RuntimePlatformCapabilities.macOS(),
        ),
        '/Users/alice/Library/znn/wallet/main_wallet',
      );

      // Relative filename resolves to current container wallet directory.
      expect(
        resolvePersistedWalletPath(
          'main_wallet',
          walletDirectory: newContainerWalletDir,
          capabilities: const RuntimePlatformCapabilities.ios(),
        ),
        migratedFile.path,
      );

      // Existing external wallet outside znnDefaultWalletDirectory keeps its
      // full path even when a same-named wallet exists inside walletDirectory.
      expect(
        resolvePersistedWalletPath(
          externalWalletFile.path,
          walletDirectory: newContainerWalletDir,
          capabilities: const RuntimePlatformCapabilities.ios(),
        ),
        externalWalletFile.path,
      );

      // Legacy absolute path with stale iOS container UUID (missing on disk)
      // migrates to the matching filename inside the active container wallet
      // directory.
      expect(
        resolvePersistedWalletPath(
          legacyIosPath,
          walletDirectory: newContainerWalletDir,
          capabilities: const RuntimePlatformCapabilities.ios(),
        ),
        migratedFile.path,
      );
    });

    test(
      'returns false and logs MissingPluginException at WARNING outside '
      'Flutter test bindings while surfacing degraded iOS backup exclusion',
      () async {
        final List<LogRecord> logs = <LogRecord>[];
        final StreamSubscription<LogRecord> logSub = Logger(
          'MobileBootstrap',
        ).onRecord.listen(logs.add);
        addTearDown(logSub.cancel);

        final bool excluded = await excludeRootDirectoryFromBackupForTesting(
          path.join(tempRoot.path, 'znn'),
          excludeFromIosBackup: (_) async =>
              throw MissingPluginException('channel missing'),
          isTestBinding: false,
        );
        expect(excluded, isFalse);
        expect(
          logs.any(
            (LogRecord r) =>
                r.level == Level.WARNING && r.error is MissingPluginException,
          ),
          isTrue,
        );

        logs.clear();
        final List<String> degradedDirs = <String>[];
        final ZnnPaths configured = await configureAppZnnDataDirectories(
          capabilities: const RuntimePlatformCapabilities.ios(),
          customDirectoryName: '',
          getAppSupportDirectory: () async => tempRoot,
          excludeFromIosBackup: (_) async =>
              throw MissingPluginException('channel missing'),
          onIosBackupExclusionDegraded: degradedDirs.add,
          isTestBinding: false,
        );
        expect(degradedDirs, <String>[configured.main.path]);
        expect(
          logs.any(
            (LogRecord r) =>
                r.level == Level.WARNING &&
                r.message.contains('degraded backup exclusion'),
          ),
          isTrue,
        );
      },
    );

    test('Android build.gradle.kts applies Kotlin plugin and AppCompat themes '
        'for local_auth compatibility', () {
      final String gradleSource = File(
        'android/app/build.gradle.kts',
      ).readAsStringSync();
      final int kotlinIndex = gradleSource.indexOf(
        'id("org.jetbrains.kotlin.android")',
      );
      final int flutterIndex = gradleSource.indexOf(
        'id("dev.flutter.flutter-gradle-plugin")',
      );
      expect(kotlinIndex, greaterThanOrEqualTo(0));
      expect(flutterIndex, greaterThan(kotlinIndex));
      expect(gradleSource, contains('androidx.appcompat:appcompat:'));

      final String lightStyles = File(
        'android/app/src/main/res/values/styles.xml',
      ).readAsStringSync();
      expect(
        lightStyles,
        contains(
          '<style name="LaunchTheme" '
          'parent="Theme.AppCompat.Light.NoActionBar">',
        ),
      );
      expect(
        lightStyles,
        contains(
          '<style name="NormalTheme" '
          'parent="Theme.AppCompat.Light.NoActionBar">',
        ),
      );

      final String nightStyles = File(
        'android/app/src/main/res/values-night/styles.xml',
      ).readAsStringSync();
      expect(
        nightStyles,
        contains(
          '<style name="LaunchTheme" parent="Theme.AppCompat.NoActionBar">',
        ),
      );
      expect(
        nightStyles,
        contains(
          '<style name="NormalTheme" parent="Theme.AppCompat.NoActionBar">',
        ),
      );
    });

    test(
      'SplashBloc routes to accessWallet on mobile when persisted wallet file '
      'is missing',
      () async {
        final SplashBloc bloc = SplashBloc(
          capabilities: const RuntimePlatformCapabilities.ios(),
          getWalletPath: () => path.join(tempRoot.path, 'missing_wallet'),
          getSelectedNode: () => 'wss://my.hc1node.com:35998',
          walletFileExists: (_) => false,
        );
        addTearDown(bloc.close);

        bloc.add(SplashStarted(flow: SplashFlow.normal, initApp: () async {}));

        await expectLater(
          bloc.stream,
          emitsInOrder(const <SplashState>[
            SplashInProgress(),
            SplashNavigateTo(SplashDestination.accessWallet),
          ]),
        );
      },
    );

    test(
      'redactSensitiveLogText strips WalletConnect URIs, syrius deep-link '
      'queries, and secret JSON fields',
      () {
        const String raw =
            'INFO Main wc:abc123def@2?relay-protocol=irn&symKey=deadbeef '
            'syrius://transfer?amount=10&address=z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7 '
            '{"cipherData":"aabbcc","mnemonic":"abandon abandon", '
            '"entropy":"001122","password":"secret"} '
            'symKey=cafebabe';

        final String sanitized = redactSensitiveLogText(raw);

        expect(sanitized, contains('wc:[REDACTED]'));
        expect(sanitized, contains('syrius://transfer?[REDACTED]'));
        expect(sanitized, isNot(contains('abc123def')));
        expect(sanitized, isNot(contains('deadbeef')));
        expect(
          sanitized,
          isNot(contains('z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7')),
        );
        expect(sanitized, isNot(contains('aabbcc')));
        expect(sanitized, isNot(contains('abandon abandon')));
        expect(sanitized, isNot(contains('001122')));
        expect(sanitized, isNot(contains('secret')));
        expect(sanitized, isNot(contains('cafebabe')));

        expect(
          redactDeepLinkUriForDisplay(
            Uri.parse('wc:abc123@2?symKey=deadbeef'),
          ),
          'wc:[REDACTED]',
        );
        expect(
          redactDeepLinkUriForDisplay(
            Uri.parse('syrius://transfer?amount=5&zts=znn'),
          ),
          'syrius://transfer',
        );
        expect(parsePositiveDeepLinkAmount('1.5', 8), BigInt.from(150000000));
        expect(parsePositiveDeepLinkAmount('-5', 8), isNull);
        expect(parsePositiveDeepLinkAmount('0', 8), isNull);
        expect(parsePositiveDeepLinkAmount('1.123456789', 8), isNull);
        expect(parsePositiveDeepLinkAmount('notanumber', 8), isNull);

        // Comma inside a syrius:// deep-link query must not truncate
        // redaction of subsequent query parameters.
        const String commaUri =
            'syrius://transfer?note=one,two&address='
            'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7&amount=42';
        final String redactedCommaUri = redactSensitiveLogText(commaUri);
        expect(redactedCommaUri, 'syrius://transfer?[REDACTED]');
        expect(
          redactedCommaUri,
          isNot(contains('z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7')),
        );
        expect(redactedCommaUri, isNot(contains('amount=42')));

        // Bech32 deep-link destination addresses accept lowercase and
        // all-uppercase forms (canonicalizing to lowercase) while rejecting
        // mixed-case, wrong-HRP, and invalid-checksum inputs.
        const String validLower = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        expect(parseDeepLinkAddress(validLower), validLower);
        expect(parseDeepLinkAddress(validLower.toUpperCase()), validLower);
        expect(
          parseDeepLinkAddress('Z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'),
          isNull,
        );
        expect(
          parseDeepLinkAddress('z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww8'),
          isNull,
        );
        expect(parseDeepLinkAddress('zts1znnxxxxxxxxxxxxx9z4ulx'), isNull);
      },
    );

    test('pruneSyriusLogDirectory retains only the newest maxFiles logs', () {
      final Directory logDir = Directory(path.join(tempRoot.path, 'log'))
        ..createSync(recursive: true);
      for (int i = 1; i <= 7; i += 1) {
        File(
          path.join(logDir.path, 'syrius-100000000$i-0.log'),
        ).writeAsStringSync('log $i');
      }
      File(path.join(logDir.path, 'other.txt')).writeAsStringSync('keep');

      pruneSyriusLogDirectory(logDir, maxFiles: 3);

      final List<String> remaining =
          logDir
              .listSync()
              .whereType<File>()
              .map((File f) => path.basename(f.path))
              .toList()
            ..sort();
      expect(remaining, <String>[
        'other.txt',
        'syrius-1000000005-0.log',
        'syrius-1000000006-0.log',
        'syrius-1000000007-0.log',
      ]);
    });
  });
}
