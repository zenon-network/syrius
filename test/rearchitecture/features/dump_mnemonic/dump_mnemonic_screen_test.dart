import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/dump_mnemonic/dump_mnemonic.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

const List<String> _sample24Words = <String>[
  'abandon',
  'ability',
  'able',
  'about',
  'above',
  'absent',
  'absorb',
  'abstract',
  'absurd',
  'abuse',
  'access',
  'accident',
  'account',
  'accuse',
  'achieve',
  'acid',
  'acoustic',
  'acquire',
  'across',
  'act',
  'action',
  'actor',
  'actress',
  'actual',
];

class _FakeKeyStore extends Fake implements KeyStore {
  _FakeKeyStore(this.mnemonic);

  @override
  final String? mnemonic;
}

class _FakeWalletFile extends Fake implements WalletFile {
  _FakeWalletFile(this.mnemonic);

  final String mnemonic;
  int closeCalls = 0;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) async {
    return await accessSection(_FakeKeyStore(mnemonic));
  }

  @override
  Future<void> close() async {
    closeCalls += 1;
  }
}

class _FakeMobileAuthService implements MobileAuthService {
  bool biometricEnabled = false;
  BiometricAuthResult nextResult = const BiometricAuthSuccess('StrongPass1!');
  int authCalls = 0;
  String? lastReason;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) async {
    authCalls += 1;
    lastReason = localizedReason;
    if (nextResult is BiometricAuthInvalidated) {
      biometricEnabled = false;
    }
    return nextResult;
  }

  @override
  Future<void> clearStoredCredential({String? walletPath}) async {
    biometricEnabled = false;
  }

  @override
  Future<void> disableBiometricUnlock() => clearStoredCredential();

  @override
  Future<bool> enableBiometricUnlock({
    required String password,
    required String localizedReason,
  }) async {
    biometricEnabled = true;
    return true;
  }

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<bool> isBiometricUnlockEnabled() async => biometricEnabled;
}

Widget _buildTestApp(Widget child) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void _configureViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _closeBloc(WidgetTester tester, BlocBase<dynamic> bloc) async {
  bool done = false;
  unawaited(bloc.close().whenComplete(() => done = true));
  for (int i = 0; i < 10 && !done; i++) {
    await tester.pump();
  }
}

class _DelayedBiometricAuthService extends _FakeMobileAuthService {
  _DelayedBiometricAuthService(this._pendingResult) {
    biometricEnabled = true;
  }

  final Future<BiometricAuthResult> _pendingResult;

  @override
  Future<BiometricAuthResult> authenticateAndRetrievePassword({
    required String localizedReason,
  }) {
    authCalls += 1;
    return _pendingResult;
  }
}

void main() {
  group('DumpMnemonicBloc clear behavior', () {
    test(
      'clears unlocked seed words immediately on DumpMnemonicCleared',
      () async {
        final _FakeWalletFile walletFile = _FakeWalletFile('alpha beta gamma');
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/wallet',
          decryptWalletFile: (_, _) async => walletFile,
        );
        addTearDown(bloc.close);

        bloc.add(const DumpMnemonicSubmitted(password: 'secret'));
        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<DumpMnemonicLoading>(),
            equals(
              const DumpMnemonicUnlocked(
                seedWords: <String>['alpha', 'beta', 'gamma'],
              ),
            ),
          ]),
        );

        bloc.add(const DumpMnemonicCleared());
        await expectLater(bloc.stream, emits(const DumpMnemonicInitial()));
        expect(bloc.state, const DumpMnemonicInitial());
      },
    );

    test('cancels pending unlock and still closes wallet file when cleared '
        'mid-decryption', () async {
      final Completer<WalletFile> completer = Completer<WalletFile>();
      final _FakeWalletFile walletFile = _FakeWalletFile('alpha beta gamma');
      final DumpMnemonicBloc bloc = DumpMnemonicBloc(
        walletPathProvider: () => '/tmp/wallet',
        decryptWalletFile: (_, _) => completer.future,
      );
      addTearDown(bloc.close);

      bloc.add(const DumpMnemonicSubmitted(password: 'secret'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state, const DumpMnemonicLoading());

      bloc.add(const DumpMnemonicCleared());
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state, const DumpMnemonicInitial());

      completer.complete(walletFile);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state, const DumpMnemonicInitial());
      expect(walletFile.closeCalls, 1);
    });
  });

  group('DumpMnemonicScreen security hardening', () {
    tearDown(() {
      WidgetsBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('clears revealed seed words from widget and BLoC state on '
        'AppLifecycleState.inactive and toggles secure capture protection', (
      WidgetTester tester,
    ) async {
      _configureViewport(tester, const Size(390, 844));
      final List<bool> captureFlags = <bool>[];
      final MobilePrivacyScreenService privacyService =
          MobilePrivacyScreenService(
            capabilities: const RuntimePlatformCapabilities.ios(),
            applySecureCaptureProtection: ({required bool enabled}) async {
              captureFlags.add(enabled);
            },
          );
      final DumpMnemonicBloc bloc = DumpMnemonicBloc(
        walletPathProvider: () => '/tmp/wallet',
        decryptWalletFile: (_, _) async =>
            _FakeWalletFile(_sample24Words.join(' ')),
      );

      try {
        await tester.pumpWidget(
          _buildTestApp(
            DumpMnemonicScreen(
              bloc: bloc,
              privacyScreenService: privacyService,
              mobileAuthService: _FakeMobileAuthService(),
              capabilities: const RuntimePlatformCapabilities.ios(),
            ),
          ),
        );
        await tester.pump();

        // Compact CTA hierarchy: Continue sits above Cancel.
        final Rect continueRect = tester.getRect(find.text('Continue'));
        final Rect cancelRect = tester.getRect(find.text('Cancel'));
        expect(continueRect.bottom, lessThanOrEqualTo(cancelRect.top));

        await tester.enterText(find.byType(TextFormField), 'StrongPass1!');
        await tester.pump();
        await tester.tap(find.text('Continue'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(bloc.state, isA<DumpMnemonicUnlocked>());
        expect(find.byType(CompactSeedWordsGrid), findsOneWidget);
        expect(find.text('abandon'), findsOneWidget);
        expect(find.text('actual'), findsOneWidget);
        expect(captureFlags, <bool>[true]);

        // No prominent Copy Seed button on seed reveal screen.
        expect(find.textContaining('Copy'), findsNothing);

        // Backgrounding / entering app switcher must wipe seed immediately.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        await tester.pump();

        expect(bloc.state, const DumpMnemonicInitial());
        expect(find.byType(CompactSeedWordsGrid), findsNothing);
        expect(find.text('abandon'), findsNothing);
        expect(find.text('actual'), findsNothing);
        expect(find.byType(TextFormField), findsOneWidget);
        expect(captureFlags, <bool>[true, false]);
      } finally {
        await _closeBloc(tester, bloc);
      }
    });

    testWidgets(
      'displays warning SnackBar and banner when screenshot detected while '
      'seed words are revealed',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final List<bool> captureFlags = <bool>[];
        final MobilePrivacyScreenService privacyService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {
                captureFlags.add(enabled);
              },
            );
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                bloc: bloc,
                privacyScreenService: privacyService,
                mobileAuthService: _FakeMobileAuthService(),
                capabilities: const RuntimePlatformCapabilities.ios(),
              ),
            ),
          );
          await tester.pump();

          // Screenshot while locked does not show revealed-seed alert.
          privacyService.notifyScreenshotDetected();
          await tester.pump();
          expect(
            find.byKey(const Key('dump_mnemonic_screenshot_warning')),
            findsNothing,
          );

          await tester.enterText(find.byType(TextFormField), 'StrongPass1!');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(find.byType(CompactSeedWordsGrid), findsOneWidget);

          privacyService.notifyScreenshotDetected();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          expect(
            find.byKey(const Key('dump_mnemonic_screenshot_warning')),
            findsOneWidget,
          );
          expect(find.byType(SnackBar), findsOneWidget);
          expect(
            find.text(
              'Screenshot detected — delete it from Photos and iCloud '
              'immediately',
            ),
            findsNWidgets(2),
          );

          // Disposing screen disables secure capture protection.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          expect(captureFlags, <bool>[true, false]);
        } finally {
          await _closeBloc(tester, bloc);
        }
      },
    );

    testWidgets(
      'allows biometric authentication on mobile before initial backup and '
      'triggers haptic feedback on success and error',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final List<Object?> haptics = <Object?>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall call,
            ) async {
              if (call.method == 'HapticFeedback.vibrate') {
                haptics.add(call.arguments);
              }
              return null;
            });

        final _FakeMobileAuthService authService = _FakeMobileAuthService()
          ..biometricEnabled = true
          ..nextResult = const BiometricAuthFailure('Touch ID failed');
        final MobilePrivacyScreenService privacyService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {},
            );
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/wallet',
          decryptWalletFile: (_, String password) async {
            if (password != 'BiometricSecret1!') {
              throw IncorrectPasswordException();
            }
            return _FakeWalletFile(_sample24Words.join(' '));
          },
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                bloc: bloc,
                privacyScreenService: privacyService,
                mobileAuthService: authService,
                capabilities: const RuntimePlatformCapabilities.ios(),
                allowBiometrics: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          final Finder bioButton = find.byKey(
            const Key('dump_mnemonic_biometric_button'),
          );
          expect(bioButton, findsOneWidget);

          // Error case triggers failure notice + heavy impact haptic.
          await tester.tap(bioButton);
          await tester.pump();
          await tester.pump();
          expect(find.text('Biometric authentication failed'), findsOneWidget);
          expect(haptics, contains('HapticFeedbackType.heavyImpact'));

          // Success case submits password to DumpMnemonicBloc + medium impact.
          authService.nextResult = const BiometricAuthSuccess(
            'BiometricSecret1!',
          );
          // Simulating OS biometric prompt lifecycle transition while locked.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.tap(bioButton);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(authService.authCalls, 2);
          expect(bloc.state, isA<DumpMnemonicUnlocked>());
          expect(find.byType(CompactSeedWordsGrid), findsOneWidget);
          expect(haptics, contains('HapticFeedbackType.mediumImpact'));
        } finally {
          await _closeBloc(tester, bloc);
        }
      },
    );

    testWidgets(
      'hides biometric button and displays notice when biometrics invalidated',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final _FakeMobileAuthService authService = _FakeMobileAuthService()
          ..biometricEnabled = true
          ..nextResult = const BiometricAuthInvalidated();
        final MobilePrivacyScreenService privacyService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {},
            );
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                bloc: bloc,
                privacyScreenService: privacyService,
                mobileAuthService: authService,
                capabilities: const RuntimePlatformCapabilities.ios(),
                allowBiometrics: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          final Finder bioButton = find.byKey(
            const Key('dump_mnemonic_biometric_button'),
          );
          expect(bioButton, findsOneWidget);

          await tester.tap(bioButton);
          await tester.pump();
          await tester.pump();

          expect(bioButton, findsNothing);
          expect(
            find.text(
              'Biometrics changed. Please enter your password to unlock.',
            ),
            findsOneWidget,
          );
        } finally {
          await _closeBloc(tester, bloc);
        }
      },
    );

    testWidgets('hides biometric button on desktop and keeps desktop layout', (
      WidgetTester tester,
    ) async {
      _configureViewport(tester, const Size(1280, 800));
      final _FakeMobileAuthService authService = _FakeMobileAuthService()
        ..biometricEnabled = true;
      final MobilePrivacyScreenService privacyService =
          MobilePrivacyScreenService(
            capabilities: const RuntimePlatformCapabilities.macOS(),
          );
      final DumpMnemonicBloc bloc = DumpMnemonicBloc(
        walletPathProvider: () => '/tmp/wallet',
        decryptWalletFile: (_, _) async =>
            _FakeWalletFile(_sample24Words.join(' ')),
      );

      try {
        await tester.pumpWidget(
          _buildTestApp(
            DumpMnemonicScreen(
              bloc: bloc,
              privacyScreenService: privacyService,
              mobileAuthService: authService,
              capabilities: const RuntimePlatformCapabilities.macOS(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('dump_mnemonic_biometric_button')),
          findsNothing,
        );
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Continue'), findsOneWidget);
      } finally {
        await _closeBloc(tester, bloc);
      }
    });

    testWidgets(
      'hides biometric bypass on mobile when wallet is already backed up and '
      'requires wallet password for repeat reveal',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final _FakeMobileAuthService authService = _FakeMobileAuthService()
          ..biometricEnabled = true;
        final MobilePrivacyScreenService privacyService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {},
            );
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/backed_up_wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          // Default (no unbacked record -> backed up) must hide biometrics.
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                bloc: bloc,
                privacyScreenService: privacyService,
                mobileAuthService: authService,
                capabilities: const RuntimePlatformCapabilities.ios(),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(
            find.byKey(const Key('dump_mnemonic_biometric_button')),
            findsNothing,
          );
          expect(authService.authCalls, 0);
        } finally {
          await _closeBloc(tester, bloc);
        }
      },
    );

    testWidgets(
      'ignores biometric success when app is inactive on mobile so seed is '
      'never submitted while not resumed',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final Completer<BiometricAuthResult> bioCompleter =
            Completer<BiometricAuthResult>();
        final _FakeMobileAuthService authService = _DelayedBiometricAuthService(
          bioCompleter.future,
        );
        final MobilePrivacyScreenService privacyService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {},
            );
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/unbacked_wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                bloc: bloc,
                privacyScreenService: privacyService,
                mobileAuthService: authService,
                capabilities: const RuntimePlatformCapabilities.ios(),
                allowBiometrics: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          final Finder bioButton = find.byKey(
            const Key('dump_mnemonic_biometric_button'),
          );
          expect(bioButton, findsOneWidget);

          await tester.tap(bioButton);
          await tester.pump();

          // App transitions to inactive (app switcher) before biometric
          // retrieval finishes and does NOT return to resumed.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();

          bioCompleter.complete(
            const BiometricAuthSuccess('BiometricSecret1!'),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(bloc.state, const DumpMnemonicInitial());
          expect(find.text('abandon'), findsNothing);
        } finally {
          await _closeBloc(tester, bloc);
        }
      },
    );

    testWidgets(
      'preserves revealed mnemonic on AppLifecycleState.inactive on desktop '
      'while clearing on desktop hidden/paused and on mobile inactive',
      (WidgetTester tester) async {
        // Desktop (isMobile == false): inactive (focus loss) keeps revealed
        // mnemonic visible, while hidden/paused still wipes it.
        _configureViewport(tester, const Size(1400, 950));
        final MobilePrivacyScreenService desktopPrivacy =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.macOS(),
            );
        final DumpMnemonicBloc desktopBloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                key: const ValueKey<String>('desktop_dump_mnemonic'),
                bloc: desktopBloc,
                privacyScreenService: desktopPrivacy,
                mobileAuthService: _FakeMobileAuthService(),
                capabilities: const RuntimePlatformCapabilities.macOS(),
              ),
            ),
          );
          await tester.pump();

          await tester.enterText(find.byType(TextFormField), 'StrongPass1!');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(desktopBloc.state, isA<DumpMnemonicUnlocked>());
          expect(find.text('abandon'), findsOneWidget);

          // Window focus loss (inactive) on desktop must NOT wipe the seed.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          await tester.pump();

          expect(desktopBloc.state, isA<DumpMnemonicUnlocked>());
          expect(find.text('abandon'), findsOneWidget);

          // Returning to resumed keeps seed visible.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          expect(desktopBloc.state, isA<DumpMnemonicUnlocked>());

          // Hidden / paused on desktop MUST still clear the revealed seed
          // (using valid Flutter lifecycle transitions: resumed -> inactive ->
          // hidden -> paused -> hidden -> inactive -> resumed).
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          expect(desktopBloc.state, isA<DumpMnemonicUnlocked>());

          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          await tester.pump();
          expect(desktopBloc.state, const DumpMnemonicInitial());

          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.pump();

          expect(desktopBloc.state, const DumpMnemonicInitial());
          expect(find.text('abandon'), findsNothing);
        } finally {
          await _closeBloc(tester, desktopBloc);
        }

        // Mobile (isMobile == true): inactive MUST immediately clear the seed.
        _configureViewport(tester, const Size(390, 844));
        final MobilePrivacyScreenService mobilePrivacy =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {},
            );
        final DumpMnemonicBloc mobileBloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                key: const ValueKey<String>('mobile_dump_mnemonic'),
                bloc: mobileBloc,
                privacyScreenService: mobilePrivacy,
                mobileAuthService: _FakeMobileAuthService(),
                capabilities: const RuntimePlatformCapabilities.ios(),
              ),
            ),
          );
          await tester.pump();

          await tester.enterText(find.byType(TextFormField), 'StrongPass1!');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(mobileBloc.state, isA<DumpMnemonicUnlocked>());
          expect(find.text('abandon'), findsOneWidget);

          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          await tester.pump();

          expect(mobileBloc.state, const DumpMnemonicInitial());
          expect(find.text('abandon'), findsNothing);
        } finally {
          await _closeBloc(tester, mobileBloc);
        }
      },
    );

    testWidgets(
      'completes biometric reveal on iOS when Face ID briefly leaves app '
      'inactive before resuming within the grace window',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final Completer<BiometricAuthResult> bioCompleter =
            Completer<BiometricAuthResult>();
        final _FakeMobileAuthService authService = _DelayedBiometricAuthService(
          bioCompleter.future,
        );
        final MobilePrivacyScreenService privacyService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {},
            );
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/unbacked_wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                bloc: bloc,
                privacyScreenService: privacyService,
                mobileAuthService: authService,
                capabilities: const RuntimePlatformCapabilities.ios(),
                allowBiometrics: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          await tester.tap(
            find.byKey(const Key('dump_mnemonic_biometric_button')),
          );
          await tester.pump();

          // Face ID sheet makes app inactive when dismissing, then resolves
          // right before AppLifecycleState.resumed arrives.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();

          bioCompleter.complete(
            const BiometricAuthSuccess('BiometricSecret1!'),
          );
          await tester.pump(const Duration(milliseconds: 100));

          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(bloc.state, isA<DumpMnemonicUnlocked>());
          expect(find.byType(CompactSeedWordsGrid), findsOneWidget);
          expect(find.text('abandon'), findsOneWidget);
        } finally {
          await _closeBloc(tester, bloc);
        }
      },
    );

    testWidgets(
      'fails closed and never renders seed words when mobile capture '
      'protection cannot be enabled',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final MobilePrivacyScreenService failingPrivacyService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
              applySecureCaptureProtection: ({required bool enabled}) async {
                if (enabled) {
                  throw StateError('Capture protection unavailable');
                }
              },
            );
        final DumpMnemonicBloc bloc = DumpMnemonicBloc(
          walletPathProvider: () => '/tmp/wallet',
          decryptWalletFile: (_, _) async =>
              _FakeWalletFile(_sample24Words.join(' ')),
        );

        try {
          await tester.pumpWidget(
            _buildTestApp(
              DumpMnemonicScreen(
                bloc: bloc,
                privacyScreenService: failingPrivacyService,
                mobileAuthService: _FakeMobileAuthService(),
                capabilities: const RuntimePlatformCapabilities.ios(),
              ),
            ),
          );
          await tester.pump();

          await tester.enterText(find.byType(TextFormField), 'StrongPass1!');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(bloc.state, const DumpMnemonicInitial());
          expect(find.byType(CompactSeedWordsGrid), findsNothing);
          expect(find.text('abandon'), findsNothing);
          expect(
            find.text(
              'Unable to enable screen capture protection. Recovery phrase '
              'will not be shown.',
            ),
            findsOneWidget,
          );
        } finally {
          await _closeBloc(tester, bloc);
        }
      },
    );
  });
}
