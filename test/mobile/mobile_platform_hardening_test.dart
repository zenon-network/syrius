import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockMultipleBalanceBloc
    extends MockBloc<MultipleBalanceEvent, MultipleBalanceState>
    implements MultipleBalanceBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockPlasmaStatsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<PlasmaInfoWrapper>>
    implements PlasmaStatsBloc {}

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockWalletBackupStatusCubit extends MockCubit<WalletBackupStatusState>
    implements WalletBackupStatusCubit {}

void main() {
  const String addr1 = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

  group('MobileDeviceIntegrityService (spec §3.4)', () {
    test('always returns false on desktop without invoking detector', () async {
      bool invoked = false;
      final MobileDeviceIntegrityService service = MobileDeviceIntegrityService(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        checkCompromised: () async {
          invoked = true;
          return true;
        },
      );
      expect(await service.isDeviceCompromised(), isFalse);
      expect(invoked, isFalse);
    });

    test('caches mobile detection result and honors forceRefresh', () async {
      int calls = 0;
      bool nextValue = true;
      final MobileDeviceIntegrityService service = MobileDeviceIntegrityService(
        capabilities: const RuntimePlatformCapabilities.ios(),
        checkCompromised: () async {
          calls++;
          return nextValue;
        },
      );

      expect(await service.isDeviceCompromised(), isTrue);
      expect(await service.isDeviceCompromised(), isTrue);
      expect(calls, 1);

      nextValue = false;
      expect(await service.isDeviceCompromised(forceRefresh: true), isFalse);
      expect(calls, 2);
    });

    test('fails open (returns false) when platform detector throws', () async {
      final MobileDeviceIntegrityService service = MobileDeviceIntegrityService(
        capabilities: const RuntimePlatformCapabilities.android(),
        checkCompromised: () async => throw StateError('channel unavailable'),
      );
      expect(await service.isDeviceCompromised(), isFalse);
    });
  });

  group('MobileAppShell compromised-device warning banner (spec §3.4)', () {
    late String? prevSelectedAddress;
    late List<String?> prevAddressList;
    late PlatformCapabilities? prevCaps;

    setUp(() async {
      prevSelectedAddress = kSelectedAddress;
      prevAddressList = List<String?>.of(kDefaultAddressList);
      prevCaps = sl.isRegistered<PlatformCapabilities>()
          ? sl<PlatformCapabilities>()
          : null;
      kSelectedAddress = addr1;
      kDefaultAddressList = <String?>[addr1];
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      sl.registerSingleton<PlatformCapabilities>(
        const RuntimePlatformCapabilities.ios(),
      );
    });

    tearDown(() async {
      kSelectedAddress = prevSelectedAddress;
      kDefaultAddressList = prevAddressList;
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      if (prevCaps != null) {
        sl.registerSingleton<PlatformCapabilities>(prevCaps!);
      }
    });

    Future<void> pumpShell(
      WidgetTester tester, {
      required MobileDeviceIntegrityService integrityService,
    }) async {
      final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier(
        loadImmediately: false,
      );
      addTearDown(prefs.dispose);
      final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
      addTearDown(addrNotifier.dispose);

      final _MockMultipleBalanceBloc balBloc = _MockMultipleBalanceBloc();
      when(() => balBloc.state).thenReturn(
        const MultipleBalanceState(
          status: MultipleBalanceStatus.success,
          data: <String, AccountInfo>{},
        ),
      );
      whenListen(balBloc, const Stream<MultipleBalanceState>.empty());

      final _MockPendingTransactionsBloc pendingBloc =
          _MockPendingTransactionsBloc();
      when(() => pendingBloc.state).thenReturn(
        const InfiniteListState<AccountBlock>(
          status: InfiniteListStatus.success,
          data: <AccountBlock>[],
          hasReachedMax: true,
        ),
      );
      whenListen(
        pendingBloc,
        const Stream<InfiniteListState<AccountBlock>>.empty(),
      );

      final _MockPlasmaStatsBloc plasmaBloc = _MockPlasmaStatsBloc();
      when(() => plasmaBloc.state).thenReturn(
        const InfiniteListState<PlasmaInfoWrapper>(
          status: InfiniteListStatus.success,
          data: <PlasmaInfoWrapper>[],
          hasReachedMax: true,
        ),
      );
      whenListen(
        plasmaBloc,
        const Stream<InfiniteListState<PlasmaInfoWrapper>>.empty(),
      );

      final _MockLatestTransactionsBloc latestBloc =
          _MockLatestTransactionsBloc();
      when(() => latestBloc.state).thenReturn(
        const InfiniteListState<AccountBlock>(
          status: InfiniteListStatus.success,
          data: <AccountBlock>[],
          hasReachedMax: true,
        ),
      );
      whenListen(
        latestBloc,
        const Stream<InfiniteListState<AccountBlock>>.empty(),
      );

      final _MockWalletBackupStatusCubit backupCubit =
          _MockWalletBackupStatusCubit();
      const WalletBackupStatusState backedUp = WalletBackupStatusState(
        isBackedUp: true,
        hasNonZeroBalance: false,
        hasPendingIncoming: false,
        isHardwareWallet: false,
        urgency: BackupUrgency.none,
      );
      when(() => backupCubit.state).thenReturn(backedUp);
      when(backupCubit.refresh).thenAnswer((_) async {});
      whenListen(backupCubit, const Stream<WalletBackupStatusState>.empty());

      await tester.pumpWidget(
        MultiProvider(
          providers: <SingleChildWidget>[
            ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
              value: prefs,
            ),
            ChangeNotifierProvider<SelectedAddressNotifier>.value(
              value: addrNotifier,
            ),
            BlocProvider<MultipleBalanceBloc>.value(value: balBloc),
            BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            BlocProvider<PlasmaStatsBloc>.value(value: plasmaBloc),
            BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileAppShell(
              network: WalletNetwork.zenon(
                rpcUrl: 'wss://my.hc1node.com:35998',
              ),
              onLockPressed: () {},
              onRefreshRequested: () async {},
              onChangeAutoLockTime: () async {},
              walletBackupStatusCubit: backupCubit,
              deviceIntegrityService: integrityService,
              mobilePrivacyScreenService: MobilePrivacyScreenService(
                capabilities: const RuntimePlatformCapabilities.ios(),
                applyNativeFlag: ({required bool enabled}) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('hides banner on healthy mobile device', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpShell(
        tester,
        integrityService: MobileDeviceIntegrityService(
          capabilities: const RuntimePlatformCapabilities.ios(),
          checkCompromised: () async => false,
        ),
      );

      expect(
        find.byKey(const Key('mobile_compromised_device_banner')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'shows non-blocking, dismissible banner with zero overflow at 375x667 '
      'on compromised mobile device',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await pumpShell(
          tester,
          integrityService: MobileDeviceIntegrityService(
            capabilities: const RuntimePlatformCapabilities.android(),
            checkCompromised: () async => true,
          ),
        );

        expect(
          find.byKey(const Key('mobile_compromised_device_banner')),
          findsOneWidget,
        );
        expect(find.text('Device security warning'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Non-blocking: bottom navigation remains interactive while shown.
        await tester.tap(find.byKey(const Key('mobile_nav_activity')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_compromised_device_banner')),
          findsOneWidget,
        );

        // Dismissible for the session.
        await tester.tap(
          find.byKey(const Key('mobile_compromised_device_dismiss_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mobile_compromised_device_banner')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ExportWalletBloc stale temp export sweep', () {
    test(
      'cleanupStaleTempExports removes expired files and preserves fresh ones',
      () {
        final Directory tmpRoot = Directory.systemTemp.createTempSync(
          'syrius_export_cleanup_',
        );
        addTearDown(() => tmpRoot.deleteSync(recursive: true));
        final Directory exportDir = Directory(
          path.join(tmpRoot.path, 'syrius_export'),
        )..createSync(recursive: true);

        final DateTime now = DateTime(2026, 12, 27, 12);
        final File staleFile = File(path.join(exportDir.path, 'stale.json'))
          ..writeAsStringSync('{"stale":true}')
          ..setLastModifiedSync(now.subtract(const Duration(hours: 2)));
        final File freshFile = File(path.join(exportDir.path, 'fresh.json'))
          ..writeAsStringSync('{"fresh":true}')
          ..setLastModifiedSync(now.subtract(const Duration(minutes: 10)));

        final int removed = ExportWalletBloc.cleanupStaleTempExports(
          exportDir: exportDir,
          now: now,
        );
        expect(removed, 1);
        expect(staleFile.existsSync(), isFalse);
        expect(freshFile.existsSync(), isTrue);

        // Deleting remaining file when aged removes the now-empty exportDir.
        freshFile.setLastModifiedSync(now.subtract(const Duration(hours: 2)));
        final int removedSecond = ExportWalletBloc.cleanupStaleTempExports(
          exportDir: exportDir,
          now: now,
        );
        expect(removedSecond, 1);
        expect(exportDir.existsSync(), isFalse);
      },
    );

    test(
      'mobile share export sweeps pre-existing stale temp files before sharing',
      () async {
        final Directory tmpRoot = Directory.systemTemp.createTempSync(
          'syrius_export_mobile_sweep_',
        );
        addTearDown(() => tmpRoot.deleteSync(recursive: true));
        final Directory exportDir = Directory(
          path.join(tmpRoot.path, 'syrius_export'),
        )..createSync(recursive: true);
        final DateTime now = DateTime(2026, 12, 27, 12);
        final File orphaned = File(path.join(exportDir.path, 'orphaned.json'))
          ..writeAsStringSync('{"old":true}')
          ..setLastModifiedSync(now.subtract(const Duration(hours: 3)));

        final ExportWalletBloc bloc = ExportWalletBloc(
          capabilities: const RuntimePlatformCapabilities.android(),
          getTempDirectory: () async => tmpRoot,
          now: () => now,
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {
                File(filePath).writeAsStringSync('{"encrypted":true}');
              },
          shareKeyStore:
              ({
                required String filePath,
                required String suggestedName,
                Rect? sharePositionOrigin,
              }) async {
                // Orphaned file was already swept before share sheet opened!
                expect(orphaned.existsSync(), isFalse);
                expect(File(filePath).existsSync(), isTrue);
                return const ShareResult(
                  'saved',
                  ShareResultStatus.success,
                );
              },
          addNotification: (_) async {},
          reportError: (_, _) async {},
        );
        addTearDown(bloc.close);

        bloc.add(
          ExportWalletRequested(
            seed: 'abandon abandon abandon abandon abandon abandon '
                'abandon abandon abandon abandon abandon about',
            password: 'StrongPassword123!',
            backupWalletFlow: false,
            successTitle: 'Exported',
            successDetailsBuilder: (String p) => p,
            errorTitle: 'Error',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsThrough(isA<ExportWalletSuccess>()),
        );
        // Active temp file + empty dir cleaned up in finally as well.
        expect(exportDir.existsSync(), isFalse);
      },
    );
  });
}
