import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/onboarding_password_view.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockKeyStoreWalletFile extends Mock implements KeyStoreWalletFile {}

class _MockLedgerWalletFile extends Mock implements LedgerWalletFile {}

class _MockWalletManager extends Mock implements WalletManager {}

class _MockLedgerWallet extends Mock implements LedgerWallet {}

class _MockLedgerWalletAccount extends Mock implements LedgerWalletAccount {}

class _FakeWalletDefinition extends Fake implements WalletDefinition {
  _FakeWalletDefinition({required this.walletId, required this.walletName});

  @override
  final String walletId;

  @override
  final String walletName;
}

Widget _buildDesktopApp(Widget home, {ThemeData? theme}) {
  return MaterialApp(
    theme: theme ?? AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );
}

void _configureDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 950);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pumpUntilDecryptFailure(
  WidgetTester tester,
  DecryptWalletFileBloc bloc,
) async {
  for (int i = 0; i < 100 && bloc.state is! DecryptWalletFileFailure; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxAttempts = 240,
}) async {
  for (int i = 0; i < maxAttempts; i += 1) {
    if (finder.evaluate().isNotEmpty) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      _FakeWalletDefinition(walletId: 'fallback', walletName: 'Fallback'),
    );
  });

  group('AccessWalletScreen', () {
    testWidgets('renders Screen 43 Welcome header, three options, and footer', (
      WidgetTester tester,
    ) async {
      _configureDesktopViewport(tester);

      await tester.pumpWidget(_buildDesktopApp(const AccessWalletScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Welcome'), findsOneWidget);
      expect(
        find.text('One wallet, every address you will need.'),
        findsOneWidget,
      );
      expect(find.text('Create wallet'), findsOneWidget);
      expect(find.text('Import wallet'), findsOneWidget);
      expect(find.text('Hardware wallet'), findsOneWidget);
      expect(
        find.text('Node and chain can be changed later in Settings.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('welcome_back_button')), findsNothing);
    });

    testWidgets('shows Back button when pushed from Lock or Settings', (
      WidgetTester tester,
    ) async {
      _configureDesktopViewport(tester);

      await tester.pumpWidget(
        _buildDesktopApp(
          Builder(
            builder: (BuildContext context) => ElevatedButton(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(
                      name: AccessWalletScreen.route,
                    ),
                    builder: (_) => const AccessWalletScreen(),
                  ),
                );
              },
              child: const Text('Add a wallet'),
            ),
          ),
          theme: AppTheme.lightTheme,
        ),
      );

      await tester.tap(find.text('Add a wallet'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('welcome_back_button')), findsOneWidget);
      await tester.tap(find.byKey(const Key('welcome_back_button')));
      await tester.pumpAndSettle();

      expect(find.text('Add a wallet'), findsOneWidget);
    });

    testWidgets('backing out of ImportWalletSeedChoiceScreen and '
        'NewWalletSeedChoiceScreen preserves existing kAddressesBox entries', (
      WidgetTester tester,
    ) async {
      _configureDesktopViewport(tester);

      final Directory tempDir = Directory.systemTemp.createTempSync(
        'onboarding_preserve_addresses_',
      );
      Hive.init(tempDir.path);

      const List<String> wallet1Addresses = <String>[
        'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0',
      ];
      final Box<dynamic> addressesBox = (await tester.runAsync(() async {
        final Box<dynamic> box = await Hive.openBox<dynamic>(kAddressesBox);
        await box.addAll(wallet1Addresses);
        return box;
      }))!;

      final ValueNotifier<List<String>> exportedSeeds =
          ValueNotifier<List<String>>(<String>[]);
      addTearDown(exportedSeeds.dispose);

      try {
        await tester.pumpWidget(
          ChangeNotifierProvider<ValueNotifier<List<String>>>.value(
            value: exportedSeeds,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (BuildContext context, Widget? child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(0.6)),
                child: child ?? const SizedBox.shrink(),
              ),
              initialRoute: AccessWalletScreen.route,
              routes: <String, WidgetBuilder>{
                AccessWalletScreen.route: (_) => const AccessWalletScreen(),
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter ImportWalletSeedChoiceScreen and tap Back.
        await tester.tap(find.text('Import wallet'));
        await tester.pumpAndSettle();
        expect(find.byType(ImportWalletSeedChoiceScreen), findsOneWidget);
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();

        expect(find.byType(AccessWalletScreen), findsOneWidget);
        expect(addressesBox.values.toList(), wallet1Addresses);

        // Enter NewWalletSeedChoiceScreen and tap Back.
        await tester.tap(find.text('Create wallet'));
        await tester.pumpAndSettle();
        expect(find.byType(NewWalletSeedChoiceScreen), findsOneWidget);
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();

        expect(find.byType(AccessWalletScreen), findsOneWidget);
        expect(addressesBox.values.toList(), wallet1Addresses);
      } finally {
        await tester.runAsync(() async {
          await Hive.close();
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
      }
    });
  });

  group('NewWalletSeedChoiceScreen', () {
    testWidgets(
      'toggles 12/24 words, renders readable SeedGrid, and enables Continue '
      'only when both backup checkboxes are checked',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        await tester.pumpWidget(
          _buildDesktopApp(
            const NewWalletSeedChoiceScreen(),
            theme: AppTheme.lightTheme,
          ),
        );

        expect(find.text('This is your 12 words seed'), findsOneWidget);
        expect(find.byType(SeedGrid), findsOneWidget);

        SyriusGradientButton continueBtn() =>
            tester.widget<SyriusGradientButton>(
              find.byKey(const Key('new_wallet_seed_continue_button')),
            );

        expect(continueBtn().onPressed, isNull);

        await tester.tap(find.text('24 words'));
        await tester.pump();
        expect(find.text('This is your 24 words seed'), findsOneWidget);

        final Finder checkboxes = find.byType(Checkbox);
        await tester.tap(checkboxes.at(0));
        await tester.pump();
        expect(continueBtn().onPressed, isNull);

        await tester.tap(checkboxes.at(1));
        await tester.pump();
        expect(continueBtn().onPressed, isNotNull);
      },
    );
  });

  group('ImportWalletSeedChoiceScreen & ImportWalletDecryptScreen', () {
    testWidgets(
      'accepts dropped extensionless keystore file, supports clearing, and '
      'navigates to decrypt',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        await tester.pumpWidget(
          _buildDesktopApp(const ImportWalletSeedChoiceScreen()),
        );

        expect(find.text('Import your wallet'), findsOneWidget);

        SyriusGradientButton continueBtn() =>
            tester.widget<SyriusGradientButton>(
              find.byKey(const Key('import_wallet_continue_button')),
            );

        expect(continueBtn().onPressed, isNull);

        // Drop an extensionless keystore file (Issue #136 / PR #154).
        final DropTarget dropTarget = tester.widget<DropTarget>(
          find.byType(DropTarget),
        );
        dropTarget.onDragDone!(
          DropDoneDetails(
            files: <DropItem>[DropItemFile('/home/user/znn_keystore')],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await tester.pump();

        expect(find.text('/home/user/znn_keystore'), findsOneWidget);
        expect(continueBtn().onPressed, isNotNull);

        // Clearing the file returns Continue to disabled.
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pump();
        expect(continueBtn().onPressed, isNull);

        // Re-drop and continue to decrypt.
        dropTarget.onDragDone!(
          DropDoneDetails(
            files: <DropItem>[DropItemFile('/home/user/znn_keystore')],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('import_wallet_continue_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ImportWalletDecryptScreen), findsOneWidget);
        expect(find.text('Unlock your Seed Vault'), findsOneWidget);
        expect(find.text('znn_keystore'), findsOneWidget);
      },
    );

    testWidgets(
      'auto-switches to 24 words when pasting a 24-word mnemonic and validates '
      'inline before navigating to password step',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final String mnemonic24 = Mnemonic.generateMnemonic(256);

        await tester.pumpWidget(
          _buildDesktopApp(const ImportWalletSeedChoiceScreen()),
        );

        await tester.enterText(
          find.byKey(const Key('import_seed_text_field')),
          mnemonic24.toUpperCase(),
        );
        await tester.pump();

        expect(find.text('24 of 24'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('import_wallet_continue_button')),
        );
        await _pumpUntilFound(tester, find.byType(ImportWalletPasswordScreen));
        await tester.pumpAndSettle();

        expect(find.byType(ImportWalletPasswordScreen), findsOneWidget);
      },
    );

    testWidgets(
      'shows inline mnemonic error and pops cleanly via Back in light theme',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        await tester.pumpWidget(
          _buildDesktopApp(
            const AccessWalletScreen(),
            theme: AppTheme.lightTheme,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Import wallet'));
        await tester.pumpAndSettle();

        expect(find.byType(ImportWalletSeedChoiceScreen), findsOneWidget);
        expect(
          find.text(
            'Any file name. It is accepted if it decrypts as a Syrius keyfile.',
          ),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('import_seed_text_field')),
          'alpha bravo charlie delta echo foxtrot golf hotel india juliet '
          'kilo lima',
        );
        await tester.pump();
        expect(find.text('12 of 12'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('import_wallet_continue_button')),
        );
        await tester.pump();
        expect(find.text('Mnemonic is not valid'), findsOneWidget);

        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
        expect(find.byType(AccessWalletScreen), findsOneWidget);
      },
    );

    testWidgets(
      'shows localized Incorrect password error on IncorrectPasswordException',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
          decryptWalletFile: (_, _) =>
              Future<WalletFile>.error(IncorrectPasswordException()),
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen('/tmp/wallet', decryptBloc: bloc),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'bad-pass');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(find.text('Incorrect password'), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'shows localized oversized file error when file exceeds keystore size '
      'limit',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'onboarding_oversized_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final File oversized = File('${tempDir.path}/huge.json')
          ..writeAsStringSync('x' * (WalletFile.maxWalletFileSizeBytes + 1));

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc();

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen(oversized.path, decryptBloc: bloc),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'pass');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await _pumpUntilDecryptFailure(tester, bloc);

          expect(
            find.text('Wallet file is too large to be a valid keystore file'),
            findsOneWidget,
          );
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'shows localized missing file error when wallet file does not exist',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'onboarding_missing_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final String missingPath = '${tempDir.path}/does_not_exist.json';

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc();

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen(missingPath, decryptBloc: bloc),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'pass');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await _pumpUntilDecryptFailure(tester, bloc);

          expect(find.text('Wallet file does not exist'), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'shows localized keystore format error when file is missing required '
      'keystore fields',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'onboarding_invalid_keystore_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final File invalidKeystore = File('${tempDir.path}/empty.json')
          ..writeAsStringSync('{}');

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc();

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen(
                invalidKeystore.path,
                decryptBloc: bloc,
              ),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'pass');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await _pumpUntilDecryptFailure(tester, bloc);

          expect(find.text('Not a valid keystore file'), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'shows non-regular file WalletException when a directory is provided',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final Directory tempDir = Directory.systemTemp.createTempSync(
          'onboarding_dir_drop_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc();

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen(tempDir.path, decryptBloc: bloc),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'pass');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await _pumpUntilDecryptFailure(tester, bloc);

          expect(
            find.text('Selected wallet path is not a regular file'),
            findsOneWidget,
          );
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'shows unsupported wallet file type error and closes decrypted Ledger '
      'file',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final _MockLedgerWalletFile ledgerFile = _MockLedgerWalletFile();
        when(ledgerFile.close).thenAnswer((_) async {});
        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
          decryptWalletFile: (_, _) async => ledgerFile,
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen('/tmp/ledger-file', decryptBloc: bloc),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'pass');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(find.text('Unsupported wallet file type'), findsOneWidget);
          verify(ledgerFile.close).called(1);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets('shows localized unsupported wallet file type error on '
        'WalletFileReadException(unsupportedWalletType)', (
      WidgetTester tester,
    ) async {
      _configureDesktopViewport(tester);

      final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
        decryptWalletFile: (_, _) => Future<WalletFile>.error(
          WalletFileReadException(
            WalletFileReadFailureReason.unsupportedWalletType,
            'Wallet type (unknown) is not supported',
          ),
        ),
      );

      try {
        await tester.pumpWidget(
          _buildDesktopApp(
            ImportWalletDecryptScreen('/tmp/unsupported', decryptBloc: bloc),
          ),
        );

        await tester.enterText(find.byType(TextFormField), 'pass');
        await tester.pump();
        await tester.tap(find.text('Continue'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('Unsupported wallet file type'), findsOneWidget);
      } finally {
        await bloc.close();
      }
    });

    testWidgets(
      'shows clean error and closes file when decrypted keystore has no '
      'mnemonic',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final _MockKeyStoreWalletFile keyStoreFile = _MockKeyStoreWalletFile();
        when(
          () => keyStoreFile.access<String?>(any()),
        ).thenAnswer((_) async => null);
        when(keyStoreFile.close).thenAnswer((_) async {});

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
          decryptWalletFile: (_, _) async => keyStoreFile,
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen('/tmp/entropy-only', decryptBloc: bloc),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'GoodPass1!');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(
            find.text('This keystore file does not contain a recovery phrase.'),
            findsOneWidget,
          );
          verify(keyStoreFile.close).called(1);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets('navigates to ImportWalletPasswordScreen and closes temporary '
        'KeyStoreWalletFile on success', (WidgetTester tester) async {
      _configureDesktopViewport(tester);

      final _MockKeyStoreWalletFile keyStoreFile = _MockKeyStoreWalletFile();
      final KeyStore keyStore = KeyStore.fromMnemonic(
        Mnemonic.generateMnemonic(128),
      );
      when(() => keyStoreFile.access<String?>(any())).thenAnswer((
        Invocation invocation,
      ) async {
        final Future<String?> Function(Wallet) callback =
            invocation.positionalArguments.first
                as Future<String?> Function(Wallet);
        return await callback(keyStore);
      });
      when(keyStoreFile.close).thenAnswer((_) async {});

      final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
        decryptWalletFile: (_, _) async => keyStoreFile,
      );

      try {
        await tester.pumpWidget(
          _buildDesktopApp(
            ImportWalletDecryptScreen('/tmp/wallet', decryptBloc: bloc),
          ),
        );

        await tester.enterText(find.byType(TextFormField), 'GoodPass1!');
        await tester.pump();
        await tester.tap(find.text('Continue'));
        await _pumpUntilFound(tester, find.byType(ImportWalletPasswordScreen));
        await tester.pumpAndSettle();

        expect(find.byType(ImportWalletPasswordScreen), findsOneWidget);
        expect(find.text('Create a wallet password'), findsOneWidget);
        verify(keyStoreFile.close).called(1);
      } finally {
        await bloc.close();
      }
    });

    testWidgets(
      'closes temporary KeyStoreWalletFile when access throws an error',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final _MockKeyStoreWalletFile keyStoreFile = _MockKeyStoreWalletFile();
        when(
          () => keyStoreFile.access<String?>(any()),
        ).thenThrow(StateError('corrupt seed'));
        when(keyStoreFile.close).thenAnswer((_) async {});

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
          decryptWalletFile: (_, _) async => keyStoreFile,
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen('/tmp/wallet', decryptBloc: bloc),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'GoodPass1!');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(find.textContaining('corrupt seed'), findsOneWidget);
          verify(keyStoreFile.close).called(1);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'ImportWalletSeedChoiceScreen rejects duplicate baseAddress inline '
      'before password step (Minor h)',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final String mnemonic = Mnemonic.generateMnemonic(128);

        await tester.pumpWidget(
          _buildDesktopApp(
            ImportWalletSeedChoiceScreen(
              findExistingWalletByAddress: (String addr) async =>
                  WalletFileMetadata(
                    walletPath: '/wallets/Main',
                    displayName: 'Main',
                    walletType: keyStoreWalletType,
                    baseAddress: addr,
                  ),
            ),
          ),
        );

        await tester.enterText(
          find.byKey(const Key('import_seed_text_field')),
          mnemonic,
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('import_wallet_continue_button')),
        );
        await _pumpUntilFound(
          tester,
          find.text('This wallet is already on this computer (Main).'),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ImportWalletPasswordScreen), findsNothing);
        expect(
          find.text('This wallet is already on this computer (Main).'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'ImportWalletDecryptScreen rejects duplicate baseAddress after decrypt '
      'and closes temporary keystore file (Minor h)',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final _MockKeyStoreWalletFile keyStoreFile = _MockKeyStoreWalletFile();
        final KeyStore keyStore = KeyStore.fromMnemonic(
          Mnemonic.generateMnemonic(128),
        );
        when(() => keyStoreFile.access<String?>(any())).thenAnswer((
          Invocation invocation,
        ) async {
          final Future<String?> Function(Wallet) callback =
              invocation.positionalArguments.first
                  as Future<String?> Function(Wallet);
          return await callback(keyStore);
        });
        when(keyStoreFile.close).thenAnswer((_) async {});

        final DecryptWalletFileBloc bloc = DecryptWalletFileBloc(
          decryptWalletFile: (_, _) async => keyStoreFile,
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              ImportWalletDecryptScreen(
                '/tmp/wallet',
                decryptBloc: bloc,
                findExistingWalletByAddress: (String addr) async =>
                    WalletFileMetadata(
                      walletPath: '/wallets/Vault',
                      displayName: 'Vault',
                      walletType: keyStoreWalletType,
                      baseAddress: addr,
                    ),
              ),
            ),
          );

          await tester.enterText(find.byType(TextFormField), 'GoodPass1!');
          await tester.pump();
          await tester.tap(find.text('Continue'));
          await _pumpUntilFound(
            tester,
            find.text('This wallet is already on this computer (Vault).'),
          );

          expect(find.byType(ImportWalletPasswordScreen), findsNothing);
          expect(
            find.text('This wallet is already on this computer (Vault).'),
            findsOneWidget,
          );
          verify(keyStoreFile.close).called(1);
        } finally {
          await bloc.close();
        }
      },
    );
  });

  group('Onboarding password screens', () {
    testWidgets(
      'NewWalletPasswordScreen enables Confirm password only for strong '
      'matching passwords and offers optional wallet name',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        await tester.pumpWidget(
          _buildDesktopApp(
            NewWalletPasswordScreen(Mnemonic.generateMnemonic(128).split(' ')),
          ),
        );

        expect(
          find.byKey(const Key('onboarding_wallet_name_field')),
          findsOneWidget,
        );

        SyriusGradientButton confirmButton() =>
            tester.widget<SyriusGradientButton>(
              find.byKey(const Key('onboarding_password_confirm_button')),
            );

        expect(confirmButton().onPressed, isNull);

        final Finder fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'weak');
        await tester.enterText(fields.at(1), 'weak');
        await tester.pump();
        expect(confirmButton().onPressed, isNull);

        await tester.enterText(fields.at(0), 'StrongPass1!');
        await tester.enterText(fields.at(1), 'Different1!');
        await tester.pump();
        expect(confirmButton().onPressed, isNull);

        await tester.enterText(fields.at(1), 'StrongPass1!');
        await tester.pump();
        expect(confirmButton().onPressed, isNotNull);
      },
    );

    testWidgets(
      'OnboardingPasswordView gives Confirm password all the space next to '
      'Go back on a phone',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _buildDesktopApp(
            OnboardingPasswordView(
              currentLevel: 2,
              numLevels: 3,
              onConfirmed: (_) {},
            ),
          ),
        );

        final Rect goBack = tester.getRect(
          find.widgetWithText(SyriusPillButton, 'Go back'),
        );
        final Rect confirm = tester.getRect(
          find.byKey(const Key('onboarding_password_confirm_button')),
        );
        expect(confirm.left - goBack.right, 8);
      },
    );

    testWidgets(
      'OnboardingPasswordView rejects case-insensitive duplicate and invalid '
      'wallet names (C1)',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        await tester.pumpWidget(
          _buildDesktopApp(
            OnboardingPasswordView(
              currentLevel: 2,
              numLevels: 4,
              showWalletNameField: true,
              existingWalletNames: const <String>['Main'],
              onConfirmed: (_) {},
            ),
          ),
        );

        final Finder fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'StrongPass1!');
        await tester.enterText(fields.at(1), 'StrongPass1!');
        await tester.pump();

        SyriusGradientButton confirmButton() =>
            tester.widget<SyriusGradientButton>(
              find.byKey(const Key('onboarding_password_confirm_button')),
            );

        expect(confirmButton().onPressed, isNotNull);

        await tester.enterText(
          find.byKey(const Key('onboarding_wallet_name_field')),
          'main',
        );
        await tester.pump();
        expect(
          find.text('A wallet with that name already exists'),
          findsOneWidget,
        );
        expect(confirmButton().onPressed, isNull);

        await tester.enterText(
          find.byKey(const Key('onboarding_wallet_name_field')),
          '.secret',
        );
        await tester.pump();
        expect(
          find.text('Wallet name contains invalid characters'),
          findsOneWidget,
        );
        expect(confirmButton().onPressed, isNull);

        await tester.enterText(
          find.byKey(const Key('onboarding_wallet_name_field')),
          'wallet.tmp.bak',
        );
        await tester.pump();
        expect(
          find.text('Wallet name contains invalid characters'),
          findsOneWidget,
        );
        expect(confirmButton().onPressed, isNull);

        await tester.enterText(
          find.byKey(const Key('onboarding_wallet_name_field')),
          'Treasury',
        );
        await tester.pump();
        expect(confirmButton().onPressed, isNotNull);
      },
    );
  });

  group('NewWalletConfirmSeedScreen', () {
    testWidgets(
      'validates each position immediately and enables Continue only once all '
      'words match',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final List<String> words = <String>[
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

        await tester.pumpWidget(
          _buildDesktopApp(
            NewWalletConfirmSeedScreen(words, randomIndexes: const <int>[0, 1]),
          ),
        );

        expect(find.text('Confirm your seed'), findsOneWidget);
        expect(find.text('0 of 2 done.'), findsOneWidget);

        SyriusGradientButton continueBtn() =>
            tester.widget<SyriusGradientButton>(
              find.byKey(const Key('seed_quiz_continue_button')),
            );

        expect(continueBtn().onPressed, isNull);

        // Wrong answer keeps Continue disabled and shows error.
        final List<DragTarget<String>> targets = tester
            .widgetList<DragTarget<String>>(find.byType(DragTarget<String>))
            .toList();
        targets[0].onAcceptWithDetails!(
          DragTargetDetails<String>(data: 'charlie', offset: Offset.zero),
        );
        await tester.pump();
        expect(continueBtn().onPressed, isNull);
        expect(
          find.text('That word does not match. Try again.'),
          findsOneWidget,
        );

        // Correct answers verify immediately and enable Continue.
        targets[0].onAcceptWithDetails!(
          DragTargetDetails<String>(data: 'alpha', offset: Offset.zero),
        );
        await tester.pump();
        expect(find.text('1 of 2 done.'), findsOneWidget);
        expect(continueBtn().onPressed, isNull);

        targets[1].onAcceptWithDetails!(
          DragTargetDetails<String>(data: 'bravo', offset: Offset.zero),
        );
        await tester.pump();
        expect(find.text('2 of 2 done.'), findsOneWidget);
        expect(continueBtn().onPressed, isNotNull);

        await tester.tap(find.byKey(const Key('seed_quiz_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(NewWalletPasswordScreen), findsOneWidget);
      },
    );
  });

  group('CreateKeyStoreScreen & CreateLedgerWalletScreen', () {
    testWidgets(
      'CreateKeyStoreScreen transitions from loading to injected node builder '
      'to WalletSuccessScreen',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        final KeyStoreFileBloc bloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => walletFile,
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              CreateKeyStoreScreen(
                'seed',
                'StrongPass1!',
                keyStoreFileBloc: bloc,
                nodeManagementBuilder: (VoidCallback onConfirmed) =>
                    ElevatedButton(
                      onPressed: onConfirmed,
                      child: const Text('confirm-node'),
                    ),
              ),
            ),
          );

          expect(find.byType(SyriusLoadingWidget), findsOneWidget);

          bloc.add(
            const KeyStoreFileCreateRequested(
              mnemonic: 'seed',
              password: 'StrongPass1!',
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(find.text('confirm-node'), findsOneWidget);

          await tester.tap(find.text('confirm-node'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(find.byType(WalletSuccessScreen), findsOneWidget);
          expect(find.text('Your wallet is ready'), findsOneWidget);
          expect(find.text('Open wallet'), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'CreateKeyStoreScreen proceeds directly to WalletSuccessScreen when no '
      'nodeManagementBuilder is injected',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);
        final String? prevNode = kCurrentNode;
        final String? prevSelectedAddress = kSelectedAddress;
        addTearDown(() {
          kCurrentNode = prevNode;
          kSelectedAddress = prevSelectedAddress;
        });
        kSelectedAddress = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';

        final _MockKeyStoreWalletFile walletFile = _MockKeyStoreWalletFile();
        final KeyStoreFileBloc bloc = KeyStoreFileBloc(
          createKeyStoreWalletFile: (_, _) async {},
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => walletFile,
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              CreateKeyStoreScreen(
                'seed',
                'StrongPass1!',
                keyStoreFileBloc: bloc,
                steps: const <String>['Seed or file', 'Password', 'Ready'],
              ),
            ),
          );

          bloc.add(
            const KeyStoreFileCreateRequested(
              mnemonic: 'seed',
              password: 'StrongPass1!',
            ),
          );
          await tester.pump();
          await tester.pumpAndSettle();

          expect(find.byType(WalletSuccessScreen), findsOneWidget);
          expect(find.byType(SyriusGlassCard), findsOneWidget);
          expect(find.text('Seed or file'), findsOneWidget);
          expect(find.text('Your wallet is ready'), findsOneWidget);
          expect(
            find.text('z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq'),
            findsOneWidget,
          );
          expect(find.text('Open wallet'), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );

    testWidgets(
      'CreateLedgerWalletScreen renders error widget with Retry and Go back '
      'when creation fails',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final LedgerWalletFileBloc bloc = LedgerWalletFileBloc(
          createLedgerWalletFile: (_, _, {String? walletName}) =>
              Future<void>.error(Exception('ledger init failed')),
          clearCachedAddresses: () async {},
          initWalletAfterDecryption: (_) async {},
          getWalletFile: () => null,
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              CreateLedgerWalletScreen(
                _FakeWalletDefinition(walletId: 'id', walletName: 'Nano X'),
                'StrongPass1!',
                ledgerWalletFileBloc: bloc,
              ),
            ),
          );

          bloc.add(
            const LedgerWalletFileCreateRequested(
              walletId: 'id',
              password: 'StrongPass1!',
              walletName: 'Nano X',
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(find.byType(SyriusErrorWidget), findsOneWidget);
          expect(find.textContaining('ledger init failed'), findsOneWidget);
          expect(find.text('Retry'), findsOneWidget);
          expect(find.text('Go back'), findsOneWidget);
        } finally {
          await bloc.close();
        }
      },
    );
  });

  group('HardwareWalletDeviceChoiceScreen', () {
    testWidgets(
      'scans devices, selects a device, and enables Continue once resolved',
      (WidgetTester tester) async {
        _configureDesktopViewport(tester);

        final _MockWalletManager manager = _MockWalletManager();
        final _MockLedgerWallet wallet = _MockLedgerWallet();
        final _MockLedgerWalletAccount account = _MockLedgerWalletAccount();
        final _FakeWalletDefinition device = _FakeWalletDefinition(
          walletId: 'usb-0',
          walletName: 'Nano X',
        );

        final Address testAddress = Address.parse(
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        );

        when(
          manager.getWalletDefinitions,
        ).thenAnswer((_) async => <WalletDefinition>[device]);
        when(() => manager.supportsWallet(any())).thenAnswer((_) async => true);
        when(() => manager.getWallet(any())).thenAnswer((_) async => wallet);
        when(wallet.getAccount).thenAnswer((_) async => account);
        when(
          () => account.getAddress(true),
        ).thenAnswer((_) async => testAddress);
        when(wallet.disconnect).thenAnswer((_) async {});

        final HardwareWalletDeviceBloc bloc = HardwareWalletDeviceBloc(
          walletManagers: <WalletManager>[manager],
          sendNotification: (_) async {},
        );

        try {
          await tester.pumpWidget(
            _buildDesktopApp(
              HardwareWalletDeviceChoiceScreen(
                deviceBloc: bloc,
                showNotificationBanner: false,
              ),
              theme: AppTheme.lightTheme,
            ),
          );

          expect(find.text('Choose your device'), findsOneWidget);
          expect(find.text('Device'), findsOneWidget);
          expect(
            find.text(
              'Connect your device over USB and scan to verify address 1.',
            ),
            findsOneWidget,
          );

          await tester.tap(find.text('Scan devices'));
          await tester.pumpAndSettle();

          expect(find.text('Nano X'), findsOneWidget);
          expect(find.text('Select to connect the device'), findsOneWidget);

          await tester.tap(find.text('Nano X'));
          await tester.pumpAndSettle();

          expect(find.text(testAddress.toString()), findsOneWidget);

          final SyriusGradientButton continueButton = tester
              .widget<SyriusGradientButton>(
                find.byKey(const Key('hardware_device_continue_button')),
              );
          expect(continueButton.onPressed, isNotNull);
        } finally {
          await tester.runAsync(bloc.close);
        }
      },
    );
  });
}
