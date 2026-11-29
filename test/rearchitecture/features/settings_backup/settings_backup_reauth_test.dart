import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/export_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/settings_backup/settings_backup.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockStorage extends Mock implements Storage {}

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
  _FakeWalletFile({
    required this.isHardwareWallet,
    this.mnemonic = 'alpha bravo charlie',
  });

  @override
  final bool isHardwareWallet;

  final String mnemonic;
  int accessCount = 0;
  bool closed = false;

  @override
  Future<T> access<T>(Future<T> Function(Wallet) accessSection) async {
    accessCount += 1;
    return await accessSection(_FakeKeyStore(mnemonic));
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  group('SettingsBackupCubit fresh re-authentication gate', () {
    late WalletFile? previousWalletFile;

    setUp(() {
      previousWalletFile = kWalletFile;
      kWalletFile = null;
    });

    tearDown(() {
      kWalletFile = previousWalletFile;
    });

    test(
      'preserves locked_wallet_blocks_sensitive_ops invariant: locked wallet '
      'never calls reauthenticate or loads seed',
      () async {
        bool reauthCalled = false;
        final SettingsBackupCubit cubit = SettingsBackupCubit(
          reauthenticate: () async {
            reauthCalled = true;
            return true;
          },
        );
        addTearDown(cubit.close);

        expect(cubit.state, const SettingsBackupIdle(canBackup: false));
        await cubit.requestBackupSeed();
        expect(reauthCalled, isFalse);
        expect(cubit.state, const SettingsBackupIdle(canBackup: false));
      },
    );

    test('preserves hardware wallet block: hardware wallet never calls '
        'reauthenticate or loads seed', () async {
      bool reauthCalled = false;
      final _FakeWalletFile hwWallet = _FakeWalletFile(isHardwareWallet: true);
      final SettingsBackupCubit cubit = SettingsBackupCubit(
        walletFile: hwWallet,
        reauthenticate: () async {
          reauthCalled = true;
          return true;
        },
      );
      addTearDown(cubit.close);

      expect(cubit.state, const SettingsBackupIdle(canBackup: false));
      await cubit.requestBackupSeed();
      expect(reauthCalled, isFalse);
      expect(hwWallet.accessCount, 0);
    });

    blocTest<SettingsBackupCubit, SettingsBackupState>(
      'blocks seed access when reauthenticate callback returns false',
      build: () => SettingsBackupCubit(
        walletFile: _FakeWalletFile(isHardwareWallet: false),
        reauthenticate: () async => false,
      ),
      act: (SettingsBackupCubit cubit) => cubit.requestBackupSeed(),
      expect: () => const <SettingsBackupState>[],
    );

    blocTest<SettingsBackupCubit, SettingsBackupState>(
      'loads seed when reauthenticate callback returns true',
      build: () => SettingsBackupCubit(
        walletFile: _FakeWalletFile(
          isHardwareWallet: false,
          mnemonic: 'verified seed phrase',
        ),
        reauthenticate: () async => true,
      ),
      act: (SettingsBackupCubit cubit) => cubit.requestBackupSeed(),
      expect: () => const <SettingsBackupState>[
        SettingsBackupLoading(canBackup: true),
        SettingsBackupSeedLoaded(seed: 'verified seed phrase', canBackup: true),
        SettingsBackupIdle(canBackup: true),
      ],
    );

    blocTest<SettingsBackupCubit, SettingsBackupState>(
      'fails closed on mobile when neither reauthenticate nor password is '
      'provided',
      build: () => SettingsBackupCubit(
        walletFile: _FakeWalletFile(isHardwareWallet: false),
        capabilities: const RuntimePlatformCapabilities.ios(),
      ),
      act: (SettingsBackupCubit cubit) => cubit.requestBackupSeed(),
      expect: () => <Object>[
        isA<SettingsBackupFailure>(),
        const SettingsBackupIdle(canBackup: true),
      ],
    );

    test(
      'verifies fresh password against keystore before accessing wallet seed',
      () async {
        final _FakeWalletFile activeWallet = _FakeWalletFile(
          isHardwareWallet: false,
          mnemonic: 'fresh password seed',
        );
        final _FakeWalletFile tempDecrypted = _FakeWalletFile(
          isHardwareWallet: false,
        );
        final SettingsBackupCubit cubit = SettingsBackupCubit(
          walletFile: activeWallet,
          requireReauthentication: true,
          walletPathProvider: () => '/wallets/main',
          decryptWalletFile: (String path, String password) async {
            if (password != 'StrongPass1!') {
              throw IncorrectPasswordException();
            }
            return tempDecrypted;
          },
        );
        addTearDown(cubit.close);

        final List<SettingsBackupState> wrongStates = <SettingsBackupState>[];
        final StreamSubscription<SettingsBackupState> sub = cubit.stream.listen(
          wrongStates.add,
        );
        await cubit.requestBackupSeed(password: 'wrong');
        await Future<void>.delayed(Duration.zero);
        expect(activeWallet.accessCount, 0);
        expect(wrongStates, <Object>[
          isA<SettingsBackupLoading>(),
          isA<SettingsBackupFailure>(),
          const SettingsBackupIdle(canBackup: true),
        ]);

        wrongStates.clear();
        await cubit.requestBackupSeed(password: 'StrongPass1!');
        await Future<void>.delayed(Duration.zero);
        expect(activeWallet.accessCount, 1);
        expect(tempDecrypted.closed, isTrue);
        expect(wrongStates, const <SettingsBackupState>[
          SettingsBackupLoading(canBackup: true),
          SettingsBackupSeedLoaded(
            seed: 'fresh password seed',
            canBackup: true,
          ),
          SettingsBackupIdle(canBackup: true),
        ]);
        await sub.cancel();
      },
    );
  });

  group('SettingsBackupCard re-authentication widget test', () {
    testWidgets(
      'gates Backup wallet action behind reauthenticate callback before '
      'pushing ExportWalletInfoScreen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockStorage mockStorage = _MockStorage();
        when(() => mockStorage.read(any())).thenReturn(null);
        when(
          () => mockStorage.write(any(), any<dynamic>()),
        ).thenAnswer((_) async {});
        when(() => mockStorage.delete(any())).thenAnswer((_) async {});
        when(mockStorage.clear).thenAnswer((_) async {});
        HydratedBloc.storage = mockStorage;

        final SharedPrefsService? previousPrefs = sharedPrefsService;
        sharedPrefsService = _FakeSharedPrefsService();
        addTearDown(() => sharedPrefsService = previousPrefs);

        bool allowReauth = false;
        final _FakeWalletFile walletFile = _FakeWalletFile(
          isHardwareWallet: false,
          mnemonic: 'card seed phrase',
        );
        final SettingsBackupCubit cubit = SettingsBackupCubit(
          walletFile: walletFile,
          requireReauthentication: true,
        );
        addTearDown(cubit.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 600,
                height: 400,
                child: SettingsBackupCard(
                  cubit: cubit,
                  reauthenticate: () async => allowReauth,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Expand "Backup wallet" panel.
        await tester.tap(find.text('Backup wallet').first);
        await tester.pumpAndSettle();

        // Denied re-auth must NOT navigate to ExportWalletInfoScreen.
        await tester.tap(find.text('Backup wallet').last);
        await tester.pumpAndSettle();
        expect(walletFile.accessCount, 0);
        expect(find.byType(ExportWalletInfoScreen), findsNothing);

        // Approved re-auth navigates to ExportWalletInfoScreen.
        allowReauth = true;
        await tester.tap(find.text('Backup wallet').last);
        await tester.pumpAndSettle();
        expect(walletFile.accessCount, 1);
        expect(find.byType(ExportWalletInfoScreen), findsOneWidget);
      },
    );
  });
}
