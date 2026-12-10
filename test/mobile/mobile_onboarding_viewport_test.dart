import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:layout/layout.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _ViewportSpec {
  const _ViewportSpec({
    required this.name,
    required this.size,
    required this.topPadding,
    required this.bottomPadding,
  });

  final String name;
  final Size size;
  final double topPadding;
  final double bottomPadding;
}

const List<_ViewportSpec> _phoneViewports = <_ViewportSpec>[
  _ViewportSpec(
    name: 'iPhone 17 (393x852, notch+home)',
    size: Size(393, 852),
    topPadding: 59,
    bottomPadding: 34,
  ),
  _ViewportSpec(
    name: 'iPhone SE (375x667, compact)',
    size: Size(375, 667),
    topPadding: 20,
    bottomPadding: 0,
  ),
];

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

class _MockKeyStoreWalletFile extends Mock implements KeyStoreWalletFile {}

class _MockLedgerWalletFile extends Mock implements LedgerWalletFile {}

class _MockWalletFile extends Mock implements WalletFile {}

class _FakeWalletDefinition extends Fake implements WalletDefinition {
  _FakeWalletDefinition({required this.walletId, required this.walletName});

  @override
  final String walletId;

  @override
  final String walletName;
}

class _FakeKeyStore extends Fake implements KeyStore {
  _FakeKeyStore(this.mnemonic);

  @override
  final String? mnemonic;
}

class _FakeDumpWalletFile extends Fake implements WalletFile {
  _FakeDumpWalletFile(this.mnemonic);

  final String mnemonic;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) {
    return accessSection(_FakeKeyStore(mnemonic));
  }

  @override
  Future<void> close() async {}
}

void _configureViewport(
  WidgetTester tester,
  _ViewportSpec spec, {
  double keyboardInset = 0,
}) {
  tester.view.physicalSize = spec.size;
  tester.view.devicePixelRatio = 1;
  final FakeViewPadding safePadding = FakeViewPadding(
    top: spec.topPadding,
    bottom: spec.bottomPadding,
  );
  tester.view.padding = keyboardInset > 0
      ? FakeViewPadding(top: spec.topPadding)
      : safePadding;
  tester.view.viewPadding = safePadding;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboardInset);
  addTearDown(tester.view.reset);
}

Widget _buildPhoneApp(
  Widget home, {
  ValueNotifier<List<String>>? exportedSeeds,
}) {
  Widget app = Layout(
    child: MaterialApp(
      theme: AppTheme.darkTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
  );
  if (exportedSeeds != null) {
    app = ChangeNotifierProvider<ValueNotifier<List<String>>>.value(
      value: exportedSeeds,
      child: app,
    );
  }
  return app;
}

Future<void> _expectNoFlutterErrors(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  final List<FlutterErrorDetails> capturedErrors = <FlutterErrorDetails>[];
  final void Function(FlutterErrorDetails)? previousHandler =
      FlutterError.onError;
  FlutterError.onError = capturedErrors.add;
  try {
    await body();
  } finally {
    FlutterError.onError = previousHandler;
  }
  expect(
    capturedErrors,
    isEmpty,
    reason: capturedErrors
        .map((FlutterErrorDetails e) => e.exceptionAsString())
        .join('\n---\n'),
  );
  expect(tester.takeException(), isNull);
}

final RegExp _syriusWordmarkPattern = RegExp(
  r'^S\s*Y\s*R\s*I\s*U\s*S$',
  caseSensitive: false,
);

Finder _anySyriusWordmark() {
  return find.byWidgetPredicate(
    (Widget widget) =>
        widget is Text &&
        widget.data != null &&
        _syriusWordmarkPattern.hasMatch(widget.data!.trim()),
  );
}

void _expectSingleSafeWordmark(WidgetTester tester, _ViewportSpec spec) {
  final Finder wordmarkFinder = _anySyriusWordmark();
  expect(
    wordmarkFinder,
    findsOneWidget,
    reason: 'Expected exactly one SYRIUS wordmark (including spaced variants)',
  );
  final Rect rect = tester.getRect(wordmarkFinder);
  expect(
    rect.top,
    greaterThanOrEqualTo(spec.topPadding),
    reason: 'Wordmark must clear the status bar / Dynamic Island',
  );
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(spec.size.width));
}

Future<void> _expectScrollableHittable(
  WidgetTester tester,
  Finder finder,
  _ViewportSpec spec,
) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pump();
  final Rect rect = tester.getRect(finder);
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(spec.size.width));
  expect(rect.top, greaterThanOrEqualTo(spec.topPadding));
  expect(rect.bottom, lessThanOrEqualTo(spec.size.height - spec.bottomPadding));
}

Finder _onboardingButton(String text) {
  return find.byWidgetPredicate(
    (Widget widget) =>
        (widget is SyriusGradientButton && widget.label == text) ||
        (widget is SyriusPillButton && widget.label == text) ||
        (widget is OnboardingButton && widget.text == text),
  );
}

Future<void> _closeBloc(
  WidgetTester tester,
  StateStreamableSource<dynamic> bloc,
) async {
  if (bloc is BlocBase<dynamic>) {
    bool done = false;
    unawaited(bloc.close().whenComplete(() => done = true));
    for (int i = 0; i < 10 && !done; i++) {
      await tester.pump();
    }
  }
}

void main() {
  for (final _ViewportSpec spec in _phoneViewports) {
    group('Mobile onboarding & auth viewports — ${spec.name}', () {
      testWidgets(
        'AccessWalletScreen has single safe wordmark & hittable CTAs',
        (WidgetTester tester) async {
          _configureViewport(tester, spec);
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(_buildPhoneApp(const AccessWalletScreen()));
            await tester.pump();

            _expectSingleSafeWordmark(tester, spec);
            await _expectScrollableHittable(
              tester,
              find.text('Create wallet'),
              spec,
            );
            await _expectScrollableHittable(
              tester,
              find.text('Import wallet'),
              spec,
            );
          });
        },
      );

      testWidgets('NewWalletSeedChoiceScreen fits 24 & 12 words with CTAs', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        final ValueNotifier<List<String>> exportedSeeds =
            ValueNotifier<List<String>>(<String>[]);
        addTearDown(exportedSeeds.dispose);

        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(
            _buildPhoneApp(
              NewWalletSeedChoiceScreen(clearAddressesBox: () async {}),
              exportedSeeds: exportedSeeds,
            ),
          );
          await tester.pump();

          expect(find.byType(CompactStepProgressBar), findsOneWidget);
          expect(find.byType(CompactSeedWordsGrid), findsOneWidget);
          expect(
            tester.getTopLeft(find.byType(CompactStepProgressBar)).dy,
            greaterThanOrEqualTo(spec.topPadding),
          );

          // Toggle to 12 words via segmented control.
          final Finder seed12Option = find.text('12 words');
          await tester.ensureVisible(seed12Option);
          await tester.tap(seed12Option);
          await tester.pump();
          expect(find.text('This is your 12 words seed'), findsOneWidget);

          await _expectScrollableHittable(
            tester,
            find.text('Export Seed'),
            spec,
          );

          // Check both backup confirmations and verify Continue activates.
          final Finder checkboxes = find.byType(Checkbox);
          expect(checkboxes, findsNWidgets(2));
          await tester.ensureVisible(checkboxes.at(0));
          await tester.tap(checkboxes.at(0));
          await tester.pump();
          await tester.ensureVisible(checkboxes.at(1));
          await tester.tap(checkboxes.at(1));
          await tester.pump();

          final Finder continueFinder = _onboardingButton('Continue');
          await _expectScrollableHittable(tester, continueFinder, spec);
          expect(
            tester.widget<SyriusGradientButton>(continueFinder).onPressed,
            isNotNull,
          );
        });
      });

      testWidgets(
        'NewWalletConfirmSeedScreen has single safe wordmark & no overflow',
        (WidgetTester tester) async {
          _configureViewport(tester, spec);
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                NewWalletConfirmSeedScreen(
                  _sample24Words.take(12).toList(),
                  randomIndexes: const <int>[0, 1],
                ),
              ),
            );
            await tester.pump();

            _expectSingleSafeWordmark(tester, spec);
            final Rect wordmarkRect = tester.getRect(_anySyriusWordmark());
            final Rect cardRect = tester.getRect(find.byType(SyriusCard).first);
            expect(cardRect.top, greaterThanOrEqualTo(wordmarkRect.bottom));

            final Finder continueButton = _onboardingButton('Continue');
            await _expectScrollableHittable(tester, continueButton, spec);
            expect(
              tester.widget<SyriusGradientButton>(continueButton).onPressed,
              isNull,
            );
          });
        },
      );

      testWidgets('NewWalletPasswordScreen fits with zero overflow', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(
            _buildPhoneApp(
              NewWalletPasswordScreen(_sample24Words.take(12).toList()),
            ),
          );
          await tester.pump();

          expect(find.byType(CompactStepProgressBar), findsOneWidget);
          expect(
            tester.getTopLeft(find.byType(CompactStepProgressBar)).dy,
            greaterThanOrEqualTo(spec.topPadding),
          );
          await _expectScrollableHittable(
            tester,
            _onboardingButton('Confirm password'),
            spec,
          );
        });
      });

      testWidgets('ImportWalletPasswordScreen fits with zero overflow', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(
            _buildPhoneApp(
              ImportWalletPasswordScreen(_sample24Words.join(' ')),
            ),
          );
          await tester.pump();

          expect(find.byType(CompactStepProgressBar), findsOneWidget);
          await _expectScrollableHittable(
            tester,
            _onboardingButton('Confirm password'),
            spec,
          );
        });
      });

      testWidgets('HardwareWalletPasswordScreen fits with zero overflow', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(
            _buildPhoneApp(
              HardwareWalletPasswordScreen(
                _FakeWalletDefinition(walletId: 'id-1', walletName: 'Nano X'),
              ),
            ),
          );
          await tester.pump();

          expect(find.byType(CompactStepProgressBar), findsOneWidget);
          await _expectScrollableHittable(
            tester,
            _onboardingButton('Confirm password'),
            spec,
          );
        });
      });

      testWidgets(
        'CreateKeyStoreScreen fits loading and node-management steps',
        (WidgetTester tester) async {
          _configureViewport(tester, spec);
          final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
          final KeyStoreFileBloc bloc = KeyStoreFileBloc(
            createKeyStoreWalletFile: (_, _) async {},
            initWalletAfterDecryption: (_) async {},
            getWalletFile: () => walletFile,
          );

          try {
            await _expectNoFlutterErrors(tester, () async {
              await tester.pumpWidget(
                _buildPhoneApp(
                  CreateKeyStoreScreen(
                    _sample24Words.join(' '),
                    'StrongPass1!',
                    keyStoreFileBloc: bloc,
                    nodeManagementBuilder: (VoidCallback onConfirmed) => Center(
                      child: ElevatedButton(
                        onPressed: onConfirmed,
                        child: const Text('confirm-node'),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pump();

              expect(find.byType(SyriusLoadingWidget), findsOneWidget);

              bloc.add(
                KeyStoreFileCreateRequested(
                  mnemonic: _sample24Words.join(' '),
                  password: 'StrongPass1!',
                ),
              );
              await tester.pump();
              await tester.pump();

              expect(find.byType(CompactStepProgressBar), findsOneWidget);
              expect(
                tester.getTopLeft(find.byType(CompactStepProgressBar)).dy,
                greaterThanOrEqualTo(spec.topPadding),
              );
              expect(find.text('confirm-node'), findsOneWidget);
            });
          } finally {
            await _closeBloc(tester, bloc);
          }
        },
      );

      testWidgets('CreateLedgerWalletScreen fits node-management & error', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        final _MockLedgerWalletFile ledgerFile = _MockLedgerWalletFile();
        final LedgerWalletFileBloc successBloc = LedgerWalletFileBloc(
          createLedgerWalletFile: (_, _, {String? walletName}) async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => ledgerFile,
        );
        final LedgerWalletFileBloc errorBloc = LedgerWalletFileBloc(
          createLedgerWalletFile: (_, _, {String? walletName}) =>
              Future<void>.error(Exception('ledger init failed')),
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => null,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                CreateLedgerWalletScreen(
                  _FakeWalletDefinition(walletId: 'id', walletName: 'Nano X'),
                  'StrongPass1!',
                  ledgerWalletFileBloc: successBloc,
                  nodeManagementBuilder: (VoidCallback onConfirmed) => Center(
                    child: ElevatedButton(
                      onPressed: onConfirmed,
                      child: const Text('confirm-ledger-node'),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(find.byType(SyriusLoadingWidget), findsOneWidget);

            successBloc.add(
              const LedgerWalletFileCreateRequested(
                walletId: 'id',
                password: 'StrongPass1!',
                walletName: 'Nano X',
              ),
            );
            await tester.pump();
            await tester.pump();

            expect(find.byType(CompactStepProgressBar), findsOneWidget);
            expect(
              tester.getTopLeft(find.byType(CompactStepProgressBar)).dy,
              greaterThanOrEqualTo(spec.topPadding),
            );
            expect(find.text('confirm-ledger-node'), findsOneWidget);

            await tester.pumpWidget(
              _buildPhoneApp(
                CreateLedgerWalletScreen(
                  _FakeWalletDefinition(walletId: 'id', walletName: 'Nano X'),
                  'StrongPass1!',
                  ledgerWalletFileBloc: errorBloc,
                ),
              ),
            );
            errorBloc.add(
              const LedgerWalletFileCreateRequested(
                walletId: 'id',
                password: 'StrongPass1!',
                walletName: 'Nano X',
              ),
            );
            await tester.pump();
            await tester.pump();
            expect(find.byType(SyriusErrorWidget), findsOneWidget);
          });
        } finally {
          await _closeBloc(tester, successBloc);
          await _closeBloc(tester, errorBloc);
        }
      });

      testWidgets(
        'ImportWalletSeedChoiceScreen has single safe wordmark & no overflow',
        (WidgetTester tester) async {
          _configureViewport(tester, spec);
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                ImportWalletSeedChoiceScreen(clearAddressesBox: () async {}),
              ),
            );
            await tester.pump();

            _expectSingleSafeWordmark(tester, spec);
            final Rect wordmarkRect = tester.getRect(_anySyriusWordmark());
            final Rect cardRect = tester.getRect(find.byType(SyriusCard).first);
            expect(cardRect.top, greaterThanOrEqualTo(wordmarkRect.bottom));

            await _expectScrollableHittable(
              tester,
              find.byKey(const Key('import_seed_text_field')),
              spec,
            );
            await _expectScrollableHittable(
              tester,
              _onboardingButton('Continue'),
              spec,
            );
          });
        },
      );

      testWidgets('ImportWalletDecryptScreen fits with zero overflow', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
          decryptWalletFile: (_, _) =>
              Future<WalletFile>.error(IncorrectPasswordException()),
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                ImportWalletDecryptScreen(
                  '/tmp/wallet.json',
                  decryptBloc: bloc,
                ),
              ),
            );
            await tester.pump();

            expect(find.byType(CompactStepProgressBar), findsOneWidget);
            expect(
              tester.getTopLeft(find.byType(CompactStepProgressBar)).dy,
              greaterThanOrEqualTo(spec.topPadding),
            );

            await tester.enterText(find.byType(TextFormField), 'bad-pass');
            await tester.pump();
            final Finder continueFinder = find.text('Continue');
            await _expectScrollableHittable(tester, continueFinder, spec);
            await tester.tap(continueFinder);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));

            expect(find.text('Incorrect password'), findsOneWidget);
          });
        } finally {
          await _closeBloc(tester, bloc);
        }
      });

      testWidgets('WalletSuccessScreen has single safe wordmark & CTA', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        await _expectNoFlutterErrors(tester, () async {
          await tester.pumpWidget(_buildPhoneApp(const WalletSuccessScreen()));
          await tester.pump();

          _expectSingleSafeWordmark(tester, spec);
          final Rect wordmarkRect = tester.getRect(_anySyriusWordmark());
          final Rect cardRect = tester.getRect(
            find.byType(SyriusGlassCard).first,
          );
          expect(cardRect.top, greaterThanOrEqualTo(wordmarkRect.bottom));

          await _expectScrollableHittable(
            tester,
            _onboardingButton('Open wallet'),
            spec,
          );
        });
      });

      testWidgets(
        'ExportWalletInfoScreen clears notch, avoids narrow box, & scrolls',
        (WidgetTester tester) async {
          _configureViewport(tester, spec);
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(ExportWalletInfoScreen(_sample24Words.join(' '))),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));

            final Finder progressFinder = find.byType(CompactStepProgressBar);
            expect(progressFinder, findsOneWidget);
            expect(
              tester.getTopLeft(progressFinder).dy,
              greaterThanOrEqualTo(spec.topPadding),
              reason: 'Progress bar must clear the iOS status bar',
            );

            // Explanation copy must use full readable width (not 50% width).
            final Rect titleRect = tester.getRect(
              find.text('Export Seed Vault'),
            );
            expect(titleRect.top, greaterThanOrEqualTo(spec.topPadding));
            final Rect explanationRect = tester.getRect(
              find.byWidgetPredicate(
                (Widget w) =>
                    w is Text &&
                    (w.data?.length ?? 0) > 80 &&
                    (w.textAlign == null || w.textAlign == TextAlign.start),
              ),
            );
            expect(
              explanationRect.width,
              greaterThanOrEqualTo(260),
              reason: 'Explanation text must not be squeezed into a narrow box',
            );

            final Finder checkboxFinder = find.byType(Checkbox);
            await _expectScrollableHittable(tester, checkboxFinder, spec);
            await tester.tap(checkboxFinder);
            await tester.pump();

            final Finder continueFinder = _onboardingButton('Continue');
            await _expectScrollableHittable(tester, continueFinder, spec);
            expect(
              tester.widget<SyriusGradientButton>(continueFinder).onPressed,
              isNotNull,
            );
          });
        },
      );

      testWidgets('ExportWalletPasswordScreen clears notch & enables Export', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        final ValueNotifier<List<String>> exportedSeeds =
            ValueNotifier<List<String>>(<String>[]);
        addTearDown(exportedSeeds.dispose);

        final ExportWalletBloc bloc = ExportWalletBloc(
          pickSavePath: ({required String suggestedName}) async =>
              '/tmp/$suggestedName',
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {},
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                ExportWalletPasswordScreen(
                  _sample24Words.join(' '),
                  bloc: bloc,
                ),
                exportedSeeds: exportedSeeds,
              ),
            );
            await tester.pump();

            expect(find.byType(CompactStepProgressBar), findsOneWidget);
            expect(
              tester.getTopLeft(find.byType(CompactStepProgressBar)).dy,
              greaterThanOrEqualTo(spec.topPadding),
            );

            final Finder fields = find.byType(TextFormField);
            await tester.enterText(fields.at(0), 'StrongPass1!');
            await tester.enterText(fields.at(1), 'StrongPass1!');
            await tester.pump();

            final Finder exportFinder = _onboardingButton('Export');
            await _expectScrollableHittable(tester, exportFinder, spec);
            expect(
              tester.widget<SyriusGradientButton>(exportFinder).onPressed,
              isNotNull,
            );
          });
        } finally {
          await _closeBloc(tester, bloc);
        }
      });

      testWidgets(
        'DumpMnemonicScreen fits locked and 24-word unlocked states',
        (WidgetTester tester) async {
          _configureViewport(tester, spec);
          final DumpMnemonicBloc bloc = DumpMnemonicBloc(
            walletPathProvider: () => '/tmp/wallet',
            decryptWalletFile: (_, _) async =>
                _FakeDumpWalletFile(_sample24Words.join(' ')),
          );

          try {
            await _expectNoFlutterErrors(tester, () async {
              await tester.pumpWidget(
                _buildPhoneApp(DumpMnemonicScreen(bloc: bloc)),
              );
              await tester.pump();

              await tester.enterText(
                find.byType(TextFormField),
                'StrongPass1!',
              );
              await tester.pump();

              final Finder continueFinder = find.text('Continue');
              await _expectScrollableHittable(tester, continueFinder, spec);
              await tester.tap(continueFinder);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 50));

              expect(find.byType(CompactSeedWordsGrid), findsOneWidget);
              expect(find.text('abandon'), findsOneWidget);
              expect(find.text('actual'), findsOneWidget);
              await _expectScrollableHittable(
                tester,
                _onboardingButton('Lock'),
                spec,
              );
            });
          } finally {
            await _closeBloc(tester, bloc);
          }
        },
      );

      testWidgets(
        'LockTabChild has single safe wordmark, hittable unlock & long node OK',
        (WidgetTester tester) async {
          _configureViewport(tester, spec);
          final String? previousNode = kCurrentNode;
          kCurrentNode =
              'wss://very-long-community-zenon-node-hostname.example.org:35998';
          addTearDown(() => kCurrentNode = previousNode);

          final _MockWalletFile walletFile = _MockWalletFile();
          final WalletUnlockBloc bloc = WalletUnlockBloc(
            afterUnlockCallback: (_) async {},
            afterInitCallback: () {},
            decryptWallet: (_, _) async => walletFile,
            initWalletAfterDecryption: (_) async {},
            getWalletPath: () => '/tmp/very_long_wallet_keystore_filename.json',
            setWalletFile: (_) {},
            isWalletInitCompleted: () => false,
            getNumFailedAttempts: () => 0,
            saveNumFailedAttempts: (_) async {},
            getAutoEraseWalletLimit: () => 3,
            onFetchBalances: () {},
            sendErrorNotification: (_, _) async {},
          );

          try {
            await _expectNoFlutterErrors(tester, () async {
              await tester.pumpWidget(
                _buildPhoneApp(
                  Scaffold(
                    body: LockTabChild((_) async {}, () {}, unlockBloc: bloc),
                  ),
                ),
              );
              await tester.pump();

              _expectSingleSafeWordmark(tester, spec);
              expect(find.text('S Y R I U S'), findsNothing);
              final Rect cardRect = tester.getRect(
                find.byType(SyriusCard).first,
              );
              expect(cardRect.top, greaterThanOrEqualTo(spec.topPadding));

              await _expectScrollableHittable(
                tester,
                find.byKey(const Key('wallet_password_field')),
                spec,
              );
              await _expectScrollableHittable(
                tester,
                find.byKey(const Key('wallet_unlock_button')),
                spec,
              );
            });
          } finally {
            await _closeBloc(tester, bloc);
          }
        },
      );

      testWidgets('SplashScreen clears notch and home indicator', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        final Completer<void> initCompleter = Completer<void>();
        final SplashBloc bloc = SplashBloc(
          getWalletPath: () => null,
          getSelectedNode: () => null,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                SplashScreen(
                  splashBloc: bloc,
                  initApp: (_) => initCompleter.future,
                ),
              ),
            );
            await tester.pump();

            _expectSingleSafeWordmark(tester, spec);
            expect(find.byType(SyriusSplashAnimation), findsOneWidget);
            expect(find.textContaining('skip'), findsNothing);
            final Rect safeAreaChildRect = tester.getRect(
              find.descendant(
                of: find.byType(SafeArea),
                matching: find.byType(Stack),
              ),
            );
            expect(
              safeAreaChildRect.top,
              greaterThanOrEqualTo(spec.topPadding),
              reason: 'Splash SafeArea must clear the top notch',
            );
            expect(
              safeAreaChildRect.bottom,
              lessThanOrEqualTo(spec.size.height - spec.bottomPadding),
              reason: 'Splash SafeArea must clear the bottom home indicator',
            );
          });
        } finally {
          await _closeBloc(tester, bloc);
        }
      });

      testWidgets('DevelopmentInitializationScreen error clears SafeArea', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        final SplashBloc bloc = SplashBloc(
          getWalletPath: () => null,
          getSelectedNode: () => null,
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                Scaffold(
                  body: DevelopmentInitializationScreen(
                    splashBloc: bloc,
                    initApp: (_) =>
                        Future<void>.error(Exception('dev init failed')),
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump();

            final Finder errorFinder = find.textContaining('dev init failed');
            expect(errorFinder, findsOneWidget);
            expect(
              tester.getTopLeft(errorFinder).dy,
              greaterThanOrEqualTo(spec.topPadding),
            );
          });
        } finally {
          await _closeBloc(tester, bloc);
        }
      });

      testWidgets('HardwareWalletDeviceChoiceScreen fits on compact viewport', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec);
        final HardwareWalletDeviceBloc bloc = HardwareWalletDeviceBloc(
          walletManagers: const <WalletManager>[],
          sendNotification: (_) async {},
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                HardwareWalletDeviceChoiceScreen(
                  deviceBloc: bloc,
                  showNotificationBanner: false,
                ),
              ),
            );
            await tester.pump();

            expect(find.byType(CompactStepProgressBar), findsOneWidget);
            await _expectScrollableHittable(
              tester,
              find.text('Scan devices'),
              spec,
            );
          });
        } finally {
          await _closeBloc(tester, bloc);
        }
      });

      testWidgets('Password screens do not overflow when keyboard is open', (
        WidgetTester tester,
      ) async {
        _configureViewport(tester, spec, keyboardInset: 300);
        final ValueNotifier<List<String>> exportedSeeds =
            ValueNotifier<List<String>>(<String>[]);
        addTearDown(exportedSeeds.dispose);

        final ExportWalletBloc exportBloc = ExportWalletBloc(
          pickSavePath: ({required String suggestedName}) async => null,
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {},
        );
        final _MockWalletFile walletFile = _MockWalletFile();
        final WalletUnlockBloc unlockBloc = WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          decryptWallet: (_, _) async => walletFile,
          initWalletAfterDecryption: (_) async {},
          getWalletPath: () => '/tmp/wallet',
          setWalletFile: (_) {},
          isWalletInitCompleted: () => false,
          getNumFailedAttempts: () => 0,
          saveNumFailedAttempts: (_) async {},
          getAutoEraseWalletLimit: () => 3,
          onFetchBalances: () {},
          sendErrorNotification: (_, _) async {},
        );

        try {
          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                ExportWalletPasswordScreen(
                  _sample24Words.join(' '),
                  bloc: exportBloc,
                ),
                exportedSeeds: exportedSeeds,
              ),
            );
            await tester.pump();

            await tester.pumpWidget(
              _buildPhoneApp(
                NewWalletPasswordScreen(_sample24Words.take(12).toList()),
              ),
            );
            await tester.pump();

            await tester.pumpWidget(
              _buildPhoneApp(
                Scaffold(
                  body: LockTabChild(
                    (_) async {},
                    () {},
                    unlockBloc: unlockBloc,
                  ),
                ),
              ),
            );
            await tester.pump();
          });
        } finally {
          await _closeBloc(tester, exportBloc);
          await _closeBloc(tester, unlockBloc);
        }
      });
    });
  }

  group('CompactSeedWordsGrid never truncates 8-character BIP-39 words', () {
    const List<String> eightCharBip39Words = <String>[
      'abstract',
      'accident',
      'acoustic',
      'addition',
      'daughter',
      'december',
      'decrease',
      'discover',
      'document',
      'electric',
      'elephant',
      'elevator',
      'envelope',
      'evidence',
      'exchange',
      'exercise',
      'festival',
      'hospital',
      'kangaroo',
      'language',
      'mushroom',
      'question',
      'remember',
      'umbrella',
    ];

    for (final double textScale in const <double>[1, 1.3]) {
      testWidgets(
        'renders all 24 8-character BIP-39 words completely without ellipsis '
        'or overflow at 375x667 (${textScale}x text scale)',
        (WidgetTester tester) async {
          const _ViewportSpec compactSpec = _ViewportSpec(
            name: 'iPhone SE (375x667, compact)',
            size: Size(375, 667),
            topPadding: 20,
            bottomPadding: 0,
          );
          _configureViewport(tester, compactSpec);

          await _expectNoFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildPhoneApp(
                MediaQuery(
                  data: MediaQueryData(
                    size: compactSpec.size,
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: const Scaffold(
                    body: SafeArea(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.all(16),
                        child: CompactSeedWordsGrid(
                          seedWords: eightCharBip39Words,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            for (final String word in eightCharBip39Words) {
              final Finder wordFinder = find.text(word);
              expect(wordFinder, findsOneWidget);

              final Text textWidget = tester.widget<Text>(wordFinder);
              expect(
                textWidget.overflow,
                isNot(TextOverflow.ellipsis),
                reason: 'Recovery word "$word" must never ellipsize',
              );
              expect(textWidget.maxLines, 1);
              expect(textWidget.softWrap, isFalse);

              final RenderParagraph paragraph = tester
                  .renderObject<RenderParagraph>(wordFinder);
              expect(
                paragraph.didExceedMaxLines,
                isFalse,
                reason: 'Recovery word "$word" exceeded 1 line / clipped',
              );

              final Finder fittedBoxFinder = find.ancestor(
                of: wordFinder,
                matching: find.byType(FittedBox),
              );
              expect(fittedBoxFinder, findsOneWidget);

              final Rect boxRect = tester.getRect(fittedBoxFinder);
              expect(boxRect.left, greaterThanOrEqualTo(0));
              expect(boxRect.right, lessThanOrEqualTo(compactSpec.size.width));
            }
          });
        },
      );
    }
  });
}
