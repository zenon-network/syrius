import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/wallet_connect_fallback_banner.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/sticky_fallback_secure_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/web3wallet_service.dart';

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _MockWalletKit extends Mock implements ReownWalletKit {}

class _MockCore extends Mock implements IReownCore {}

class _UnentitledMacSecureStorage extends FlutterSecureStorage {
  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => null;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw PlatformException(
      code: 'Unexpected security result code',
      message: "Code: -34018, Message: A required entitlement isn't present.",
      details: -34018,
    );
  }
}

void main() {
  testWidgets(
    'WalletConnectFallbackBanner distinguishes plaintext fallback from '
    'post-cutover pending OS keychain cleanup including fallback-to-pending '
    'transition on Retry',
    (WidgetTester tester) async {
      final _MockWeb3WalletService service = _MockWeb3WalletService();
      final ValueNotifier<bool> usingFallback = ValueNotifier<bool>(false);
      final ValueNotifier<bool> pendingKeyDeletion = ValueNotifier<bool>(false);
      final ValueNotifier<bool> pausedLegacyImport = ValueNotifier<bool>(false);
      addTearDown(usingFallback.dispose);
      addTearDown(pendingKeyDeletion.dispose);
      addTearDown(pausedLegacyImport.dispose);

      when(
        () => service.isUsingInsecureFallbackStorage,
      ).thenReturn(usingFallback);
      when(
        () => service.hasPendingKeychainKeyDeletion,
      ).thenReturn(pendingKeyDeletion);
      when(
        () => service.hasPausedLegacyKeychainImport,
      ).thenReturn(pausedLegacyImport);
      when(service.retrySecureStorage).thenAnswer((_) async => false);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: WalletConnectFallbackBanner(service: service)),
        ),
      );

      // Hidden when neither fallback nor pending cleanup is active.
      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsNothing,
      );

      // Actual plaintext fallback shows the unencrypted storage warning.
      usingFallback.value = true;
      await tester.pump();
      expect(find.text('OS keychain unavailable'), findsOneWidget);
      expect(
        find.text(
          'WalletConnect session keys are stored unencrypted because OS secure '
          'storage is unavailable.',
        ),
        findsOneWidget,
      );

      // Transition from plaintext fallback to post-cutover pending cleanup
      // during Retry: banner MUST show cleanup-specific title, description, AND
      // post-retry status message (NOT "OS keychain is still unavailable.").
      when(service.retrySecureStorage).thenAnswer((_) async {
        usingFallback.value = false;
        pendingKeyDeletion.value = true;
        return false;
      });
      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsOneWidget,
      );
      expect(find.text('OS keychain cleanup pending'), findsOneWidget);
      expect(
        find.text(
          'Pending WalletConnect cleanup is still waiting to finish in the OS '
          'keychain.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Pending OS keychain cleanup is still incomplete.'),
        findsOneWidget,
      );
      expect(find.text('OS keychain is still unavailable.'), findsNothing);
      expect(
        find.text(
          'WalletConnect session keys are stored unencrypted because OS secure '
          'storage is unavailable.',
        ),
        findsNothing,
      );

      // Follow-up Retry succeeds and hides the banner cleanly.
      when(service.retrySecureStorage).thenAnswer((_) async {
        pendingKeyDeletion.value = false;
        return true;
      });
      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsNothing,
      );

      // A second pending cleanup episode later MUST NOT display the stale
      // completion message from the previous episode.
      pendingKeyDeletion.value = true;
      await tester.pump();
      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsOneWidget,
      );
      expect(find.text('OS keychain cleanup pending'), findsOneWidget);
      expect(find.text('Pending OS keychain cleanup completed.'), findsNothing);
      expect(
        find.text('Pending OS keychain cleanup is still incomplete.'),
        findsNothing,
      );

      // Similarly, if a retry fails and the episode subsequently ends
      // out-of-band (e.g., background recovery), a later episode MUST NOT
      // display the stale failure message either.
      when(service.retrySecureStorage).thenAnswer((_) async => false);
      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Pending OS keychain cleanup is still incomplete.'),
        findsOneWidget,
      );
      pendingKeyDeletion.value = false;
      await tester.pump();
      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsNothing,
      );
      pendingKeyDeletion.value = true;
      await tester.pump();
      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsOneWidget,
      );
      expect(
        find.text('Pending OS keychain cleanup is still incomplete.'),
        findsNothing,
      );

      // Direct mode switch without going hidden (pending cleanup -> plaintext
      // fallback, setting usingFallback true before clearing pendingDeletion)
      // MUST clear the stale cleanup status message under the fallback header.
      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Pending OS keychain cleanup is still incomplete.'),
        findsOneWidget,
      );
      usingFallback.value = true;
      pendingKeyDeletion.value = false;
      await tester.pump();
      expect(find.text('OS keychain unavailable'), findsOneWidget);
      expect(
        find.text('Pending OS keychain cleanup is still incomplete.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'WalletConnectFallbackBanner shows retrying spinner while waiting on '
    'OS keychain, prevents duplicate retries, and clears automatically on '
    'success',
    (WidgetTester tester) async {
      final _MockWeb3WalletService service = _MockWeb3WalletService();
      final ValueNotifier<bool> usingFallback = ValueNotifier<bool>(true);
      final ValueNotifier<bool> pendingKeyDeletion = ValueNotifier<bool>(false);
      final ValueNotifier<bool> pausedLegacyImport = ValueNotifier<bool>(false);
      addTearDown(usingFallback.dispose);
      addTearDown(pendingKeyDeletion.dispose);
      addTearDown(pausedLegacyImport.dispose);

      when(
        () => service.isUsingInsecureFallbackStorage,
      ).thenReturn(usingFallback);
      when(
        () => service.hasPendingKeychainKeyDeletion,
      ).thenReturn(pendingKeyDeletion);
      when(
        () => service.hasPausedLegacyKeychainImport,
      ).thenReturn(pausedLegacyImport);

      final Completer<bool> firstAttempt = Completer<bool>();
      int retryCalls = 0;
      when(service.retrySecureStorage).thenAnswer((_) {
        retryCalls++;
        return firstAttempt.future;
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: WalletConnectFallbackBanner(service: service)),
        ),
      );

      expect(find.text('Retry OS Keychain'), findsOneWidget);
      expect(
        find.byKey(const Key('wc_retry_os_keychain_spinner')),
        findsNothing,
      );

      // Start first retry; while waiting on interactive OS Keychain prompt,
      // banner displays spinner + "Retrying..." and ignores extra taps.
      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pump();

      expect(retryCalls, equals(1));
      expect(
        find.byKey(const Key('wc_retry_os_keychain_spinner')),
        findsOneWidget,
      );
      expect(find.text('Retrying...'), findsOneWidget);
      expect(find.text('Retry OS Keychain'), findsNothing);

      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pump();
      expect(retryCalls, equals(1));

      // Failing attempt restores the Retry button and reports unavailability.
      firstAttempt.complete(false);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('wc_retry_os_keychain_spinner')),
        findsNothing,
      );
      expect(find.text('Retrying...'), findsNothing);
      expect(find.text('Retry OS Keychain'), findsOneWidget);
      expect(find.text('OS keychain is still unavailable.'), findsOneWidget);

      // Second attempt shows spinner, then disappears automatically on cutover.
      final Completer<bool> secondAttempt = Completer<bool>();
      when(service.retrySecureStorage).thenAnswer((_) {
        retryCalls++;
        return secondAttempt.future;
      });

      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pump();
      expect(retryCalls, equals(2));
      expect(
        find.byKey(const Key('wc_retry_os_keychain_spinner')),
        findsOneWidget,
      );
      expect(find.text('Retrying...'), findsOneWidget);
      expect(find.text('OS keychain is still unavailable.'), findsNothing);

      usingFallback.value = false;
      secondAttempt.complete(true);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'WalletConnectFallbackBanner stays hidden when Web3WalletService falls '
    'back to encrypted local storage on unsigned macOS (-34018)',
    (WidgetTester tester) async {
      final SharedPrefsStores memoryBacking = SharedPrefsStores(
        memoryStore: true,
      );
      await memoryBacking.init();
      final StickyFallbackSecureStore encryptedFallbackStore =
          StickyFallbackSecureStore(
            fallbackStorage: memoryBacking,
            fallbackIsEncrypted: true,
            secureStorage: MacOsKeychainFallbackSecureStorage(
              delegate: _UnentitledMacSecureStorage(),
              isMacOsOverride: true,
              allowLegacyLoginKeychain: false,
            ),
          );
      await encryptedFallbackStore.init();
      expect(encryptedFallbackStore.isUsingFallback, isTrue);
      expect(encryptedFallbackStore.isUsingUnencryptedFallback, isFalse);

      final _MockWalletKit mockKit = _MockWalletKit();
      final _MockCore mockCore = _MockCore();
      when(() => mockKit.core).thenReturn(mockCore);
      when(() => mockCore.secureStorage).thenReturn(encryptedFallbackStore);
      when(() => mockCore.storage).thenReturn(memoryBacking);

      final Web3WalletService realService = Web3WalletService(
        walletKit: mockKit,
      );
      addTearDown(realService.onDispose);
      // Trigger fallback state sync via retrySecureStorage (returns false on
      // unsigned macOS -34018 while keeping banner hidden).
      expect(await realService.retrySecureStorage(), isFalse);
      expect(realService.isUsingInsecureFallbackStorage.value, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: WalletConnectFallbackBanner(service: realService),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsNothing,
      );
      expect(find.text('OS keychain unavailable'), findsNothing);
    },
  );

  testWidgets(
    'WalletConnectFallbackBanner displays paused legacy Keychain import '
    'notice, calls retryLegacyKeychainImport(), reports still-paused on '
    'failure, and hides on success',
    (WidgetTester tester) async {
      final _MockWeb3WalletService service = _MockWeb3WalletService();
      final ValueNotifier<bool> usingFallback = ValueNotifier<bool>(false);
      final ValueNotifier<bool> pendingKeyDeletion = ValueNotifier<bool>(false);
      final ValueNotifier<bool> pausedLegacyImport = ValueNotifier<bool>(true);
      addTearDown(usingFallback.dispose);
      addTearDown(pendingKeyDeletion.dispose);
      addTearDown(pausedLegacyImport.dispose);

      when(
        () => service.isUsingInsecureFallbackStorage,
      ).thenReturn(usingFallback);
      when(
        () => service.hasPendingKeychainKeyDeletion,
      ).thenReturn(pendingKeyDeletion);
      when(
        () => service.hasPausedLegacyKeychainImport,
      ).thenReturn(pausedLegacyImport);

      int retryCalls = 0;
      when(service.retryLegacyKeychainImport).thenAnswer((_) async {
        retryCalls++;
        return false;
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: WalletConnectFallbackBanner(service: service)),
        ),
      );

      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsOneWidget,
      );
      expect(find.text('Legacy keychain import paused'), findsOneWidget);
      expect(find.text('Retry Import'), findsOneWidget);

      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pumpAndSettle();
      expect(retryCalls, 1);
      expect(
        find.text('Legacy keychain import is still paused.'),
        findsOneWidget,
      );
      verifyNever(service.retrySecureStorage);

      when(service.retryLegacyKeychainImport).thenAnswer((_) async {
        retryCalls++;
        pausedLegacyImport.value = false;
        return true;
      });
      await tester.tap(find.byKey(const Key('wc_retry_os_keychain_button')));
      await tester.pumpAndSettle();
      expect(retryCalls, 2);
      expect(
        find.byKey(const Key('wc_insecure_fallback_banner')),
        findsNothing,
      );
    },
  );
}
