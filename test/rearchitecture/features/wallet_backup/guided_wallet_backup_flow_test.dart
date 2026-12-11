import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/onboarding.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/wallet_backup.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _FakeSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    store[key] = value;
  }
}

class _FakeKeyStore extends Fake implements KeyStore {
  _FakeKeyStore(this.mnemonic);

  @override
  final String? mnemonic;
}

class _FakeWalletFile extends Fake implements WalletFile {
  _FakeWalletFile({required this.isHardwareWallet});

  @override
  final bool isHardwareWallet;

  @override
  bool get isClosed => false;

  bool closeCalled = false;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) async {
    return await accessSection(_FakeKeyStore(_kSampleSeed));
  }

  @override
  Future<void> close() async {
    closeCalled = true;
  }
}

class _FakeMobileAuthService implements MobileAuthService {
  _FakeMobileAuthService({
    this.enabled = false,
    this.result = const BiometricAuthCancelled(),
  });

  bool enabled;
  BiometricAuthResult result;
  bool cleared = false;
  int authCalls = 0;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async {
    authCalls += 1;
    return result;
  }

  @override
  Future<void> clearStoredCredential({String? walletPath}) async {
    cleared = true;
    enabled = false;
  }

  @override
  Future<void> disableBiometricUnlock() => clearStoredCredential();

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async => true;

  @override
  Future<bool> isBiometricAvailable() async => enabled;

  @override
  Future<bool> isBiometricUnlockEnabled() async => enabled;
}

const String _kSampleSeed =
    'alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima';

Widget _wrapApp(Widget home) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );
}

class _ToggleFailureSharedPrefsService extends SharedPrefsService {
  _ToggleFailureSharedPrefsService({required this.shouldThrowOnPut});

  final bool Function() shouldThrowOnPut;
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    if (shouldThrowOnPut()) {
      throw StateError('Simulated storage write error');
    }
    store[key] = value;
  }
}

void main() {
  group('GuidedWalletBackupScreen', () {
    late _FakeSharedPrefsService prefs;
    late WalletBackupStore store;
    late WalletBackupStatusCubit cubit;
    late List<String> haptics;

    setUp(() async {
      prefs = _FakeSharedPrefsService();
      store = WalletBackupStore(
        prefsService: prefs,
        walletPathProvider: () => '/wallets/guided_wallet',
      );
      await store.markCreatedUnbacked();
      cubit = WalletBackupStatusCubit(
        store: store,
        isHardwareWalletProvider: () => false,
      );
      haptics = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (
            MethodCall call,
          ) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments?.toString() ?? 'default');
            }
            return null;
          });
    });

    tearDown(() async {
      WidgetsBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      await cubit.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets(
      'renders ZERO plaintext pre-auth, reveals after fresh auth, warns on '
      'screenshot, and immediately clears words on AppLifecycleState.inactive',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final List<bool> captureProtectionLog = <bool>[];
        final StreamController<void> screenshotController =
            StreamController<void>.broadcast();
        addTearDown(screenshotController.close);

        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              backupStatusCubit: cubit,
              initialStage: GuidedWalletBackupInitialStage.reveal,
              authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
              securityHooks: WalletBackupSecurityHooks(
                setSecureCaptureProtection: ({required bool enabled}) async {
                  captureProtectionLog.add(enabled);
                  return true;
                },
                onScreenshotDetected: screenshotController.stream,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pre-auth: masked placeholders only, ZERO plaintext in widget tree.
        expect(tester.takeException(), isNull);
        expect(find.text('•••••'), findsWidgets);
        for (final String word in _kSampleSeed.split(' ')) {
          expect(find.text(word), findsNothing);
        }
        expect(captureProtectionLog, isEmpty);

        // Tap Reveal Recovery Phrase -> fresh auth runs -> words revealed.
        await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
        await tester.pumpAndSettle();

        expect(find.text('alpha'), findsOneWidget);
        expect(find.text('lima'), findsOneWidget);
        expect(find.text('•••••'), findsNothing);
        expect(captureProtectionLog, <bool>[true]);
        // No prominent Copy Seed button on reveal screen.
        expect(find.textContaining('Copy'), findsNothing);

        // Screenshot event shows immediate warning banner.
        screenshotController.add(null);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('guided_backup_screenshot_warning')),
          findsOneWidget,
        );

        // AppLifecycleState.inactive immediately clears revealed words & turns
        // off secure capture protection.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pumpAndSettle();

        for (final String word in _kSampleSeed.split(' ')) {
          expect(find.text(word), findsNothing);
        }
        expect(find.text('•••••'), findsWidgets);
        expect(
          find.byKey(const Key('guided_backup_lifecycle_cleared_notice')),
          findsOneWidget,
        );
        expect(captureProtectionLog, <bool>[true, false]);
      },
    );

    testWidgets(
      'aborts reveal without showing plaintext if AppLifecycleState.inactive '
      'fires while capture protection setup is in flight',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Completer<void> enableGate = Completer<void>();
        final List<bool> captureProtectionLog = <bool>[];

        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              backupStatusCubit: cubit,
              initialStage: GuidedWalletBackupInitialStage.reveal,
              authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
              securityHooks: WalletBackupSecurityHooks(
                setSecureCaptureProtection: ({required bool enabled}) async {
                  captureProtectionLog.add(enabled);
                  if (enabled) {
                    await enableGate.future;
                  }
                  return true;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
        await tester.pump();
        expect(captureProtectionLog, <bool>[true]);

        // Lifecycle transitions to inactive while enable protection is still
        // awaiting native completion.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();

        enableGate.complete();
        await tester.pumpAndSettle();

        // Plaintext words must NEVER be revealed and capture protection must
        // be disabled.
        for (final String word in _kSampleSeed.split(' ')) {
          expect(find.text(word), findsNothing);
        }
        expect(find.text('•••••'), findsWidgets);
        expect(
          find.byKey(const Key('guided_backup_lifecycle_cleared_notice')),
          findsOneWidget,
        );
        expect(captureProtectionLog, <bool>[true, false]);
      },
    );

    testWidgets(
      'aborts reveal with zero plaintext if AppLifecycleState.paused or '
      'hidden occurs during re-auth',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final AppLifecycleState bgState in const <AppLifecycleState>[
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          final Completer<String?> reauthCompleter = Completer<String?>();
          final List<bool> captureProtectionLog = <bool>[];

          await tester.pumpWidget(
            _wrapApp(
              GuidedWalletBackupScreen(
                key: ValueKey<AppLifecycleState>(bgState),
                backupStatusCubit: cubit,
                initialStage: GuidedWalletBackupInitialStage.reveal,
                authenticateAndLoadMnemonic: (_) => reauthCompleter.future,
                securityHooks: WalletBackupSecurityHooks(
                  setSecureCaptureProtection: ({required bool enabled}) async {
                    captureProtectionLog.add(enabled);
                    return true;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('guided_backup_reauth_button')),
          );
          await tester.pump();

          // App backgrounds while password dialog / keystore decrypt is running.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          if (bgState == AppLifecycleState.paused) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
          }
          await tester.pump();

          // For the hidden case, return to foreground BEFORE decrypt finishes
          // to prove backgrounding at any point during re-auth aborts reveal.
          if (bgState == AppLifecycleState.hidden) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
          }

          reauthCompleter.complete(_kSampleSeed);
          await tester.pump();

          // While paused, frames are disabled by SchedulerBinding; verify zero
          // plaintext before resuming, then resume so the notice paints.
          for (final String word in _kSampleSeed.split(' ')) {
            expect(find.text(word), findsNothing);
          }
          if (bgState == AppLifecycleState.paused) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          }
          await tester.pumpAndSettle();

          for (final String word in _kSampleSeed.split(' ')) {
            expect(find.text(word), findsNothing);
          }
          expect(find.text('•••••'), findsWidgets);
          expect(
            find.byKey(const Key('guided_backup_lifecycle_cleared_notice')),
            findsOneWidget,
          );
          expect(captureProtectionLog, isEmpty);
        }
      },
    );

    testWidgets(
      'waits briefly for resumed after inactive biometric transition and '
      'aborts if app remains inactive',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Case 1: Brief inactive from biometric sheet followed by resumed.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              key: const ValueKey<String>('biometric_resume_ok'),
              backupStatusCubit: cubit,
              initialStage: GuidedWalletBackupInitialStage.reveal,
              authenticateAndLoadMnemonic: (_) async {
                tester.binding.handleAppLifecycleStateChanged(
                  AppLifecycleState.inactive,
                );
                return _kSampleSeed;
              },
              securityHooks: WalletBackupSecurityHooks(
                setSecureCaptureProtection: ({required bool enabled}) async =>
                    true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('alpha'), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.text('alpha'), findsOneWidget);

        // Case 2: App stays inactive past grace period -> abort with zero
        // plaintext.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              key: const ValueKey<String>('inactive_timeout_abort'),
              backupStatusCubit: cubit,
              initialStage: GuidedWalletBackupInitialStage.reveal,
              authenticateAndLoadMnemonic: (_) async {
                tester.binding.handleAppLifecycleStateChanged(
                  AppLifecycleState.inactive,
                );
                return _kSampleSeed;
              },
              securityHooks: WalletBackupSecurityHooks(
                setSecureCaptureProtection: ({required bool enabled}) async =>
                    true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pumpAndSettle();

        for (final String word in _kSampleSeed.split(' ')) {
          expect(find.text(word), findsNothing);
        }
        expect(find.text('•••••'), findsWidgets);
        expect(
          find.byKey(const Key('guided_backup_lifecycle_cleared_notice')),
          findsOneWidget,
        );
      },
    );

    testWidgets('completes Option A (choice -> reminder -> reveal -> '
        'NewWalletConfirmSeedScreen -> Back -> reveal -> verify -> success) '
        'and marks backed up with mediumImpact haptic at 375x667', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          GuidedWalletBackupScreen(
            backupStatusCubit: cubit,
            spotCheckIndexes: const <int>[0, 5, 11],
            authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Step 1: Choose Write Down Recovery Phrase.
      await tester.tap(find.byKey(const Key('guided_backup_option_phrase')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // No checkbox clutter on security reminder.
      expect(find.byType(Checkbox), findsNothing);

      // Step 2: Tap Reveal Recovery Phrase.
      await tester.tap(find.byKey(const Key('guided_backup_reveal_cta')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('alpha'), findsOneWidget);

      // Step 3: Proceed to 3-word spot-check quiz reusing
      // NewWalletConfirmSeedScreen.
      final Finder writtenDownButton = find.byKey(
        const Key('guided_backup_written_down_button'),
      );
      await tester.ensureVisible(writtenDownButton);
      await tester.tap(writtenDownButton);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(NewWalletConfirmSeedScreen), findsOneWidget);

      // Tapping Back inside NewWalletConfirmSeedScreen returns cleanly to the
      // reveal stage instead of exiting the guided backup flow.
      final Finder confirmBackButton = find.byKey(
        const Key('confirm_seed_back_button'),
      );
      await tester.ensureVisible(confirmBackButton);
      await tester.tap(confirmBackButton);
      await tester.pumpAndSettle();
      expect(find.byType(GuidedWalletBackupScreen), findsOneWidget);
      expect(find.byType(NewWalletConfirmSeedScreen), findsNothing);
      expect(find.text('alpha'), findsOneWidget);

      // Re-enter NewWalletConfirmSeedScreen and verify the 3 spot-checked
      // words.
      await tester.ensureVisible(writtenDownButton);
      await tester.tap(writtenDownButton);
      await tester.pumpAndSettle();
      expect(find.byType(NewWalletConfirmSeedScreen), findsOneWidget);

      for (final MapEntry<int, String> entry in const <int, String>{
        0: 'alpha',
        5: 'foxtrot',
        11: 'lima',
      }.entries) {
        final Finder pill = find.byKey(
          Key('confirm_seed_pill_${entry.key}_${entry.value}'),
        );
        await tester.ensureVisible(pill);
        await tester.tap(pill);
        await tester.pump();
      }

      final Finder verifyButton = find.byKey(
        const Key('confirm_seed_verify_button'),
      );
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(cubit.state.isBackedUp, isTrue);
      expect(cubit.state.urgency, BackupUrgency.none);
      expect(store.read()!.isBackedUp, isTrue);
      expect(
        find.byKey(const Key('guided_backup_done_button')),
        findsOneWidget,
      );
      expect(haptics, contains('HapticFeedbackType.mediumImpact'));
    });

    testWidgets('wires default WalletBackupSecurityHooks to '
        'resolveMobilePrivacyScreenService() for capture protection and '
        'screenshot warnings', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final List<bool> captureProtectionLog = <bool>[];
      final MobilePrivacyScreenService privacyService =
          MobilePrivacyScreenService(
            capabilities: const RuntimePlatformCapabilities.ios(),
            applySecureCaptureProtection: ({required bool enabled}) async {
              captureProtectionLog.add(enabled);
            },
          );
      if (sl.isRegistered<MobilePrivacyScreenService>()) {
        await sl.unregister<MobilePrivacyScreenService>();
      }
      sl.registerSingleton<MobilePrivacyScreenService>(privacyService);
      addTearDown(() async {
        if (sl.isRegistered<MobilePrivacyScreenService>()) {
          await sl.unregister<MobilePrivacyScreenService>();
        }
      });

      await tester.pumpWidget(
        _wrapApp(
          GuidedWalletBackupScreen(
            backupStatusCubit: cubit,
            initialStage: GuidedWalletBackupInitialStage.reveal,
            authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(captureProtectionLog, isEmpty);

      // Revealing engages MobilePrivacyScreenService capture protection.
      await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
      await tester.pumpAndSettle();
      expect(captureProtectionLog, <bool>[true]);

      // Native screenshot detection stream surfaces warning banner & SnackBar.
      privacyService.notifyScreenshotDetected();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('guided_backup_screenshot_warning')),
        findsOneWidget,
      );

      // Transitioning to verify and backgrounding wipes words, tears down
      // NewWalletConfirmSeedScreen, and disables capture protection.
      final Finder writtenDownButton = find.byKey(
        const Key('guided_backup_written_down_button'),
      );
      await tester.ensureVisible(writtenDownButton);
      await tester.tap(writtenDownButton);
      await tester.pumpAndSettle();
      expect(find.byType(NewWalletConfirmSeedScreen), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();

      expect(find.byType(NewWalletConfirmSeedScreen), findsNothing);
      for (final String word in _kSampleSeed.split(' ')) {
        expect(find.text(word), findsNothing);
      }
      expect(find.text('•••••'), findsWidgets);
      expect(captureProtectionLog, <bool>[true, false]);
    });

    testWidgets(
      'supports Option B encrypted Seed Vault export marking wallet backed up '
      'on success',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        bool exportFlowOpened = false;
        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              backupStatusCubit: cubit,
              authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
              exportVaultBuilder:
                  (
                    BuildContext context,
                    String seed,
                    FutureOr<void> Function() onExportSuccess,
                  ) {
                    exportFlowOpened = true;
                    return Scaffold(
                      body: Center(
                        child: ElevatedButton(
                          key: const Key('fake_export_finish_button'),
                          onPressed: () async {
                            await onExportSuccess();
                            if (context.mounted) {
                              Navigator.of(context).pop();
                            }
                          },
                          child: const Text('Finish Export'),
                        ),
                      ),
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_option_vault')));
        await tester.pumpAndSettle();
        expect(exportFlowOpened, isTrue);
        expect(cubit.state.isBackedUp, isFalse);

        await tester.tap(find.byKey(const Key('fake_export_finish_button')));
        await tester.pumpAndSettle();

        expect(cubit.state.isBackedUp, isTrue);
        expect(store.read()!.isBackedUp, isTrue);
        expect(
          find.byKey(const Key('guided_backup_done_button')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Your encrypted Seed Vault has been exported. Keep the file and '
            'its key stored safely offline.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'aborts reveal with clear error when setSecureCaptureProtection(enabled: '
      'true) returns false without displaying plaintext words',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              backupStatusCubit: cubit,
              initialStage: GuidedWalletBackupInitialStage.reveal,
              authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
              securityHooks: WalletBackupSecurityHooks(
                setSecureCaptureProtection: ({required bool enabled}) async =>
                    !enabled,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('guided_backup_reveal_error_banner')),
          findsOneWidget,
        );
        for (final String word in _kSampleSeed.split(' ')) {
          expect(find.text(word), findsNothing);
        }
        expect(find.text('•••••'), findsWidgets);
      },
    );

    testWidgets(
      'cancels in-flight reveal when user taps Back so late auth never '
      'displays plaintext words',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final Completer<String?> reauthCompleter = Completer<String?>();
        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              backupStatusCubit: cubit,
              initialStage: GuidedWalletBackupInitialStage.reveal,
              authenticateAndLoadMnemonic: (_) => reauthCompleter.future,
              securityHooks: WalletBackupSecurityHooks(
                setSecureCaptureProtection: ({required bool enabled}) async =>
                    true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
        await tester.pump();

        // Tap Back while re-authentication is still in flight.
        await tester.tap(
          find.byKey(const Key('guided_backup_reveal_back_button')),
        );
        await tester.pumpAndSettle();

        reauthCompleter.complete(_kSampleSeed);
        await tester.pumpAndSettle();

        for (final String word in _kSampleSeed.split(' ')) {
          expect(find.text(word), findsNothing);
        }
        expect(
          find.byKey(const Key('guided_backup_reveal_cta')),
          findsOneWidget,
        );
      },
    );

    testWidgets('surfaces storage failure with Retry instead of claiming '
        'backup succeeded when markBackedUp throws', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      bool shouldFailWrite = true;
      final _ToggleFailureSharedPrefsService flakyPrefs =
          _ToggleFailureSharedPrefsService(
            shouldThrowOnPut: () => shouldFailWrite,
          );
      final WalletBackupStore flakyStore = WalletBackupStore(
        prefsService: flakyPrefs,
        walletPathProvider: () => '/wallets/flaky_backup',
      );
      final WalletBackupStatusCubit flakyCubit = WalletBackupStatusCubit(
        store: flakyStore,
        isHardwareWalletProvider: () => false,
      );
      addTearDown(flakyCubit.close);

      await tester.pumpWidget(
        _wrapApp(
          GuidedWalletBackupScreen(
            backupStatusCubit: flakyCubit,
            initialStage: GuidedWalletBackupInitialStage.reveal,
            authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
            confirmSeedBuilder:
                (
                  BuildContext context,
                  List<String> seedWords,
                  VoidCallback onVerified,
                ) => Scaffold(
                  body: ElevatedButton(
                    key: const Key('trigger_verify_save'),
                    onPressed: onVerified,
                    child: const Text('Verify'),
                  ),
                ),
            securityHooks: WalletBackupSecurityHooks(
              setSecureCaptureProtection: ({required bool enabled}) async =>
                  true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
      await tester.pumpAndSettle();
      final Finder writtenBtn = find.byKey(
        const Key('guided_backup_written_down_button'),
      );
      await tester.ensureVisible(writtenBtn);
      await tester.tap(writtenBtn);
      await tester.pumpAndSettle();

      // Storage fails -> MUST NOT show success screen, must show retry banner.
      await tester.tap(find.byKey(const Key('trigger_verify_save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('guided_backup_done_button')), findsNothing);
      expect(
        find.byKey(const Key('guided_backup_save_error_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('guided_backup_save_retry_button')),
        findsOneWidget,
      );

      // Storage recovers -> Retry saves backup status and shows success.
      shouldFailWrite = false;
      await tester.tap(
        find.byKey(const Key('guided_backup_save_retry_button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('guided_backup_done_button')),
        findsOneWidget,
      );
      expect(flakyCubit.state.isBackedUp, isTrue);
    });

    testWidgets(
      'requires wallet password (disabling biometrics) for repeat reveal and '
      'Seed Vault export after wallet is already marked backed up',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await cubit.markBackedUp();
        expect(cubit.state.isBackedUp, isTrue);

        final _FakeWalletFile activeWallet = _FakeWalletFile(
          isHardwareWallet: false,
        );
        final _FakeMobileAuthService bioAuth = _FakeMobileAuthService(
          enabled: true,
          result: const BiometricAuthSuccess('correct-pass'),
        );

        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              backupStatusCubit: cubit,
              walletFile: activeWallet,
              walletPathProvider: () => '/wallets/backed_up_main',
              mobileAuthService: bioAuth,
              decryptWalletFile: (_, _) async =>
                  _FakeWalletFile(isHardwareWallet: false),
              securityHooks: WalletBackupSecurityHooks(
                setSecureCaptureProtection: ({required bool enabled}) async =>
                    true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Option B (Encrypted Seed Vault export) MUST require password without
        // biometric bypass when isBackedUp == true.
        await tester.tap(find.byKey(const Key('guided_backup_option_vault')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(const Key('wallet_backup_reauth_password_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_backup_reauth_biometrics_button')),
          findsNothing,
        );
        expect(bioAuth.authCalls, 0);

        await tester.tap(
          find.byKey(const Key('wallet_backup_reauth_cancel_button')),
        );
        await tester.pumpAndSettle();

        // Option A (Recovery Phrase repeat reveal) MUST also require password
        // without biometric bypass when isBackedUp == true.
        await tester.tap(find.byKey(const Key('guided_backup_option_phrase')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('guided_backup_reveal_cta')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(const Key('wallet_backup_reauth_password_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_backup_reauth_biometrics_button')),
          findsNothing,
        );
        expect(bioAuth.authCalls, 0);
      },
    );

    testWidgets(
      'invokes custom confirmSeedBuilder seam and marks wallet backed up on '
      'onVerified callback',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        List<String>? passedWords;
        await tester.pumpWidget(
          _wrapApp(
            GuidedWalletBackupScreen(
              backupStatusCubit: cubit,
              initialStage: GuidedWalletBackupInitialStage.reveal,
              authenticateAndLoadMnemonic: (_) async => _kSampleSeed,
              confirmSeedBuilder:
                  (
                    BuildContext context,
                    List<String> seedWords,
                    VoidCallback onVerified,
                  ) {
                    passedWords = seedWords;
                    return Scaffold(
                      body: Center(
                        child: ElevatedButton(
                          key: const Key('custom_confirm_seed_done_btn'),
                          onPressed: onVerified,
                          child: const Text('Verified'),
                        ),
                      ),
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('guided_backup_reauth_button')));
        await tester.pumpAndSettle();

        final Finder writtenDown = find.byKey(
          const Key('guided_backup_written_down_button'),
        );
        await tester.ensureVisible(writtenDown);
        await tester.tap(writtenDown);
        await tester.pumpAndSettle();

        expect(passedWords, _kSampleSeed.split(' '));
        await tester.tap(find.byKey(const Key('custom_confirm_seed_done_btn')));
        await tester.pumpAndSettle();

        expect(cubit.state.isBackedUp, isTrue);
        expect(
          find.byKey(const Key('guided_backup_done_button')),
          findsOneWidget,
        );
      },
    );
  });

  group('authenticateAndLoadBackupMnemonic', () {
    testWidgets(
      'returns null immediately for locked or hardware wallet without '
      'prompting',
      (WidgetTester tester) async {
        String? lockedResult;
        String? hwResult;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  return Column(
                    children: <Widget>[
                      ElevatedButton(
                        onPressed: () async {
                          lockedResult =
                              await authenticateAndLoadBackupMnemonic(
                                context: context,
                              );
                        },
                        child: const Text('Locked'),
                      ),
                      ElevatedButton(
                        onPressed: () async {
                          hwResult = await authenticateAndLoadBackupMnemonic(
                            context: context,
                            walletFile: _FakeWalletFile(isHardwareWallet: true),
                          );
                        },
                        child: const Text('HW'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('Locked'));
        await tester.pumpAndSettle();
        expect(lockedResult, isNull);
        expect(find.byType(AlertDialog), findsNothing);

        await tester.tap(find.text('HW'));
        await tester.pumpAndSettle();
        expect(hwResult, isNull);
        expect(find.byType(AlertDialog), findsNothing);
      },
    );

    testWidgets(
      'verifies biometrics when enabled and falls back to password dialog '
      'rejecting wrong passwords',
      (WidgetTester tester) async {
        final _FakeWalletFile activeWallet = _FakeWalletFile(
          isHardwareWallet: false,
        );
        final _FakeWalletFile tempDecrypted = _FakeWalletFile(
          isHardwareWallet: false,
        );
        final _FakeMobileAuthService bioAuth = _FakeMobileAuthService(
          enabled: true,
          result: const BiometricAuthSuccess('correct-pass'),
        );

        String? bioMnemonic;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  return ElevatedButton(
                    onPressed: () async {
                      bioMnemonic = await authenticateAndLoadBackupMnemonic(
                        context: context,
                        walletFile: activeWallet,
                        walletPathProvider: () => '/wallets/main',
                        mobileAuthService: bioAuth,
                        decryptWalletFile:
                            (String path, String password) async {
                              if (password != 'correct-pass') {
                                throw IncorrectPasswordException();
                              }
                              return tempDecrypted;
                            },
                      );
                    },
                    child: const Text('Reauth'),
                  );
                },
              ),
            ),
          ),
        );

        // Biometric success path.
        await tester.tap(find.text('Reauth'));
        await tester.pumpAndSettle();
        expect(bioMnemonic, _kSampleSeed);
        expect(tempDecrypted.closeCalled, isTrue);

        // Now simulate biometrics disabled -> password dialog rejects wrong
        // password and accepts correct password.
        bioAuth.enabled = false;
        bioMnemonic = null;

        await tester.tap(find.text('Reauth'));
        await tester.pumpAndSettle();

        final Finder passwordField = find.byKey(
          const Key('wallet_backup_reauth_password_field'),
        );
        expect(passwordField, findsOneWidget);

        await tester.enterText(passwordField, 'wrong-pass');
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('wallet_backup_reauth_confirm_button')),
        );
        await tester.pumpAndSettle();
        expect(bioMnemonic, isNull);
        expect(find.text('Incorrect password'), findsOneWidget);

        await tester.enterText(passwordField, 'correct-pass');
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('wallet_backup_reauth_confirm_button')),
        );
        await tester.pumpAndSettle();
        expect(bioMnemonic, _kSampleSeed);
      },
    );

    testWidgets(
      'logs unexpected decrypt errors and displays localized message instead '
      'of raw error.toString()',
      (WidgetTester tester) async {
        final _FakeWalletFile activeWallet = _FakeWalletFile(
          isHardwareWallet: false,
        );
        final _FakeMobileAuthService bioAuth = _FakeMobileAuthService();
        final List<LogRecord> logs = <LogRecord>[];
        final StreamSubscription<LogRecord> logSub = Logger(
          'WalletBackupReauth',
        ).onRecord.listen(logs.add);
        addTearDown(logSub.cancel);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  return ElevatedButton(
                    onPressed: () {
                      unawaited(
                        authenticateAndLoadBackupMnemonic(
                          context: context,
                          walletFile: activeWallet,
                          walletPathProvider: () => '/wallets/main',
                          mobileAuthService: bioAuth,
                          decryptWalletFile: (_, _) async {
                            throw StateError(
                              'internal_secret_keystore_path:/tmp/private',
                            );
                          },
                        ),
                      );
                    },
                    child: const Text('OpenReauth'),
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('OpenReauth'));
        await tester.pumpAndSettle();

        expect(
          find.text('Enter your wallet password to continue with your backup.'),
          findsOneWidget,
        );

        final Finder passwordField = find.byKey(
          const Key('wallet_backup_reauth_password_field'),
        );
        await tester.enterText(passwordField, 'any-pass');
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('wallet_backup_reauth_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Error while accessing wallet for backup'),
          findsOneWidget,
        );
        expect(
          find.textContaining('internal_secret_keystore_path'),
          findsNothing,
        );
        expect(
          logs.any(
            (LogRecord r) =>
                r.level == Level.WARNING &&
                r.error is StateError &&
                r.error.toString().contains('internal_secret_keystore_path'),
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'skips biometrics completely when allowBiometrics is false and handles '
      'dialog disposal during decrypt without throwing',
      (WidgetTester tester) async {
        final _FakeWalletFile activeWallet = _FakeWalletFile(
          isHardwareWallet: false,
        );
        final _FakeMobileAuthService bioAuth = _FakeMobileAuthService(
          enabled: true,
          result: const BiometricAuthSuccess('correct-pass'),
        );
        final Completer<WalletFile> decryptCompleter = Completer<WalletFile>();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  return ElevatedButton(
                    onPressed: () {
                      unawaited(
                        authenticateAndLoadBackupMnemonic(
                          context: context,
                          walletFile: activeWallet,
                          walletPathProvider: () => '/wallets/main',
                          mobileAuthService: bioAuth,
                          decryptWalletFile: (_, _) => decryptCompleter.future,
                          allowBiometrics: false,
                        ),
                      );
                    },
                    child: const Text('PasswordOnlyReauth'),
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('PasswordOnlyReauth'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('wallet_backup_reauth_password_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_backup_reauth_biometrics_button')),
          findsNothing,
        );

        await tester.enterText(
          find.byKey(const Key('wallet_backup_reauth_password_field')),
          'correct-pass',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('wallet_backup_reauth_confirm_button')),
        );
        await tester.pump();

        // Dispose widget tree while decrypt is still in flight; completing
        // afterward must NOT throw on _passwordController.clear().
        await tester.pumpWidget(const SizedBox.shrink());
        decryptCompleter.complete(_FakeWalletFile(isHardwareWallet: false));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
