import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

const List<String> _sample12Words = <String>[
  'alpha',
  'bravo',
  'charlie',
  'delta',
  'echo',
  'foxtrot',
  'golf',
  'hotel',
  'india',
  'juliet',
  'kilo',
  'lima',
];

Widget _buildTestApp(
  Widget child, {
  ValueNotifier<List<String>>? exportedSeeds,
  double textScale = 1.0,
}) {
  final Widget app = MaterialApp(
    theme: AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: textScale == 1.0
        ? null
        : (BuildContext context, Widget? navigator) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: navigator ?? const SizedBox.shrink(),
          ),
    home: child,
  );
  if (exportedSeeds != null) {
    return ChangeNotifierProvider<ValueNotifier<List<String>>>.value(
      value: exportedSeeds,
      child: app,
    );
  }
  return app;
}

void _configureViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  group('NewWalletConfirmSeedScreen', () {
    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
    });

    test('uses Random.secure() and never hardcodes Random(42) or Random()', () {
      final String source = File(
        'lib/rearchitecture/features/onboarding/view/new_wallet/'
        'new_wallet_confirm_seed_screen.dart',
      ).readAsStringSync();

      expect(source, contains('Random.secure()'));
      expect(source, isNot(contains('Random(42)')));
      expect(RegExp(r'Random\(\s*\)').hasMatch(source), isFalse);
    });

    testWidgets(
      'generates non-deterministic indexes/choices with Random.secure()',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        final Set<String> observedWordSets = <String>{};

        for (int attempt = 0; attempt < 8; attempt++) {
          await tester.pumpWidget(
            _buildTestApp(
              NewWalletConfirmSeedScreen(
                _sample12Words,
                key: ValueKey<int>(attempt),
              ),
            ),
          );
          await tester.pump();

          final List<String> headers = <String>[];
          for (int i = 1; i <= _sample12Words.length; i++) {
            if (find.text('Word $i').evaluate().isNotEmpty) {
              headers.add('Word $i');
            }
          }
          expect(headers, hasLength(3));
          observedWordSets.add(headers.join(','));
        }

        // Across 8 independent runs of choosing 3 from 12 (220 combos),
        // Random.secure() produces multiple distinct combinations.
        expect(observedWordSets.length, greaterThan(1));
      },
    );

    testWidgets(
      'places primary CTA above Back button on compact mobile viewports and '
      'invokes onVerified with haptic feedback',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.ios(),
        );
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

        int verifiedCalls = 0;
        await tester.pumpWidget(
          _buildTestApp(
            NewWalletConfirmSeedScreen(
              _sample12Words,
              randomIndexes: const <int>[0, 3, 7],
              onVerified: () => verifiedCalls += 1,
            ),
          ),
        );
        await tester.pump();

        // Onboarding 4-step stepper is omitted when reused via onVerified.
        expect(find.byType(SyriusHorizontalStepper), findsNothing);

        final Finder verifyButton = find.widgetWithText(
          OnboardingButton,
          'Verify',
        );
        final Finder backButton = find.widgetWithText(
          SyriusGhostButton,
          'Back',
        );
        await tester.ensureVisible(verifyButton);
        await tester.ensureVisible(backButton);
        expect(
          tester.getRect(verifyButton).bottom,
          lessThanOrEqualTo(tester.getRect(backButton).top),
        );

        // Wrong / incomplete verify triggers error haptic & does not verify.
        await tester.ensureVisible(verifyButton);
        await tester.tap(verifyButton);
        await tester.pump();
        expect(verifiedCalls, 0);
        expect(find.text('Mnemonic is not valid'), findsOneWidget);
        expect(haptics, contains('HapticFeedbackType.heavyImpact'));

        // Supply correct words for indexes 0, 3, 7.
        final List<DragTarget<String>> targets = tester
            .widgetList<DragTarget<String>>(find.byType(DragTarget<String>))
            .toList();
        expect(targets, hasLength(3));
        targets[0].onAcceptWithDetails!(
          DragTargetDetails<String>(data: 'alpha', offset: Offset.zero),
        );
        targets[1].onAcceptWithDetails!(
          DragTargetDetails<String>(data: 'delta', offset: Offset.zero),
        );
        targets[2].onAcceptWithDetails!(
          DragTargetDetails<String>(data: 'hotel', offset: Offset.zero),
        );
        await tester.pump();

        await tester.ensureVisible(verifyButton);
        await tester.tap(verifyButton);
        await tester.pump();

        expect(verifiedCalls, 1);
        expect(find.byType(NewWalletPasswordScreen), findsNothing);
        expect(haptics, contains('HapticFeedbackType.mediumImpact'));
      },
    );

    testWidgets(
      'invokes onVerified at most once even if Continue is tapped after '
      'verification',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(390, 844));
        int verifiedCalls = 0;

        await tester.pumpWidget(
          _buildTestApp(
            NewWalletConfirmSeedScreen(
              _sample12Words,
              randomIndexes: const <int>[0, 3, 7],
              onVerified: () => verifiedCalls += 1,
            ),
          ),
        );
        await tester.pump();

        for (final MapEntry<int, String> entry in const <int, String>{
          0: 'alpha',
          3: 'delta',
          7: 'hotel',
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
        await tester.pump();

        expect(verifiedCalls, 1);

        final Finder continueButton = find.byKey(
          const Key('confirm_seed_continue_button'),
        );
        expect(continueButton, findsOneWidget);
        expect(
          tester.widget<OnboardingButton>(continueButton).onPressed,
          isNull,
        );

        await tester.tap(continueButton, warnIfMissed: false);
        await tester.pump();

        expect(verifiedCalls, 1);
      },
    );

    testWidgets(
      'fits 375x667 compact viewport with zero overflow and primary CTA above '
      'Back',
      (WidgetTester tester) async {
        _configureViewport(tester, const Size(375, 667));
        await tester.pumpWidget(
          _buildTestApp(
            const NewWalletConfirmSeedScreen(
              _sample12Words,
              randomIndexes: <int>[0, 1, 2],
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        final Finder verifyButton = find.widgetWithText(
          OnboardingButton,
          'Verify',
        );
        final Finder backButton = find.widgetWithText(
          SyriusGhostButton,
          'Back',
        );
        await tester.ensureVisible(backButton);
        expect(
          tester.getRect(verifyButton).bottom,
          lessThanOrEqualTo(tester.getRect(backButton).top),
        );
      },
    );

    testWidgets(
      'invokes custom onBack callback on both compact and desktop viewports '
      'without popping the enclosing route',
      (WidgetTester tester) async {
        for (final Size size in const <Size>[Size(390, 844), Size(1400, 950)]) {
          _configureViewport(tester, size);
          int backCalls = 0;

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey<Size>(size),
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Builder(
                builder: (BuildContext context) {
                  return ElevatedButton(
                    key: Key('open_confirm_${size.width.toInt()}'),
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => NewWalletConfirmSeedScreen(
                            _sample12Words,
                            randomIndexes: const <int>[0, 1, 2],
                            onVerified: () {},
                            onBack: () => backCalls += 1,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  );
                },
              ),
            ),
          );

          await tester.tap(
            find.byKey(Key('open_confirm_${size.width.toInt()}')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(NewWalletConfirmSeedScreen), findsOneWidget);

          final Finder backButton = find.byKey(
            const Key('confirm_seed_back_button'),
          );
          await tester.ensureVisible(backButton);
          await tester.tap(backButton);
          await tester.pumpAndSettle();

          expect(backCalls, 1);
          expect(find.byType(NewWalletConfirmSeedScreen), findsOneWidget);
        }
      },
    );
  });

  group('NewWalletSeedChoiceScreen action button ordering', () {
    testWidgets(
      'places Continue above Go back on compact mobile viewports (390x844 & '
      '375x667)',
      (WidgetTester tester) async {
        for (final Size size in const <Size>[Size(390, 844), Size(375, 667)]) {
          _configureViewport(tester, size);
          final ValueNotifier<List<String>> exportedSeeds =
              ValueNotifier<List<String>>(<String>[]);
          addTearDown(exportedSeeds.dispose);

          await tester.pumpWidget(
            _buildTestApp(
              NewWalletSeedChoiceScreen(
                key: ValueKey<Size>(size),
                clearAddressesBox: () async {},
              ),
              exportedSeeds: exportedSeeds,
            ),
          );
          await tester.pump();

          final Finder continueFinder = find.widgetWithText(
            OnboardingButton,
            'Continue',
          );
          final Finder goBackFinder = find.widgetWithText(
            OnboardingButton,
            'Go back',
          );
          await tester.ensureVisible(goBackFinder);
          await tester.pump();

          expect(
            tester.getRect(continueFinder).bottom,
            lessThanOrEqualTo(tester.getRect(goBackFinder).top),
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('preserves side-by-side Go back then Continue row on desktop', (
      WidgetTester tester,
    ) async {
      _configureViewport(tester, const Size(1400, 950));
      final ValueNotifier<List<String>> exportedSeeds =
          ValueNotifier<List<String>>(<String>[]);
      addTearDown(exportedSeeds.dispose);

      await tester.pumpWidget(
        _buildTestApp(
          NewWalletSeedChoiceScreen(clearAddressesBox: () async {}),
          exportedSeeds: exportedSeeds,
          textScale: 0.6,
        ),
      );
      await tester.pump();

      final Finder continueFinder = find.widgetWithText(
        OnboardingButton,
        'Continue',
      );
      final Finder goBackFinder = find.widgetWithText(
        OnboardingButton,
        'Go back',
      );
      final Rect goBackRect = tester.getRect(goBackFinder);
      final Rect continueRect = tester.getRect(continueFinder);

      expect(goBackRect.right, lessThanOrEqualTo(continueRect.left));
      expect((goBackRect.top - continueRect.top).abs(), lessThan(2.0));
    });
  });
}
