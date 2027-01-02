import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _FakeSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      store.containsKey(key) ? store[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async => store[key] = value;
}

void main() {
  const String walletPath = '/tmp/auto_erase_default_wallet';
  late _FakeSharedPrefsService prefs;
  late WalletBackupStore backupStore;

  setUp(() {
    final SharedPrefsService? previousPrefs = sharedPrefsService;
    final bool? previousEnabled = kAutoEraseWalletEnabled;
    final double? previousLimit = kAutoEraseWalletLimit;
    addTearDown(() {
      sharedPrefsService = previousPrefs;
      kAutoEraseWalletEnabled = previousEnabled;
      kAutoEraseWalletLimit = previousLimit;
    });
    prefs = _FakeSharedPrefsService();
    sharedPrefsService = prefs;
    backupStore = WalletBackupStore(walletPathProvider: () => walletPath);
    InitUtils.setAutoEraseWalletNumAttemptsForTesting();
  });

  int limit() => effectiveAutoEraseLimit(
    walletPath: walletPath,
    backupStore: backupStore,
  );

  group('effectiveAutoEraseLimit', () {
    test('is off by default until the wallet is backed up', () async {
      await backupStore.markCreatedUnbacked();
      expect(limit(), 0);

      await backupStore.markBackedUp();
      expect(limit(), kAutoEraseNumAttemptsDefault);
    });

    test('is on by default for a wallet without a backup record', () {
      expect(limit(), kAutoEraseNumAttemptsDefault);
    });

    test('follows the choice made in settings', () async {
      await backupStore.markCreatedUnbacked();
      await prefs.put(kAutoEraseNumAttemptsKey, 5.0);
      await prefs.put(kAutoEraseEnabledKey, true);
      InitUtils.setAutoEraseWalletNumAttemptsForTesting();
      expect(limit(), 5);

      await backupStore.markBackedUp();
      await prefs.put(kAutoEraseEnabledKey, false);
      InitUtils.setAutoEraseWalletNumAttemptsForTesting();
      expect(limit(), 0);
    });

    test('treats a limit stored by an older release as a choice', () async {
      await backupStore.markCreatedUnbacked();
      await prefs.put(kAutoEraseNumAttemptsKey, 10.0);
      InitUtils.setAutoEraseWalletNumAttemptsForTesting();
      expect(limit(), 10);
    });
  });

  test('WalletUnlockBloc never erases an unbacked wallet by default, and does '
      'once it is backed up', () async {
    await backupStore.markCreatedUnbacked();
    int failedAttempts = 0;
    WalletUnlockBloc buildBloc() {
      final WalletUnlockBloc bloc = WalletUnlockBloc(
        afterUnlockCallback: (_) async {},
        afterInitCallback: () {},
        decryptWallet: (_, _) async => throw IncorrectPasswordException(),
        getWalletPath: () => walletPath,
        getNumFailedAttempts: () => failedAttempts,
        saveNumFailedAttempts: (int count) async => failedAttempts = count,
        sendErrorNotification: (_, _) async {},
        clearBiometricCredential: () async {},
      );
      addTearDown(bloc.close);
      return bloc;
    }

    Future<WalletUnlockState> enterWrongPassword(WalletUnlockBloc bloc) {
      bloc.add(
        WalletUnlockSubmitted(
          password: 'wrong',
          incorrectPasswordTitle: 'Incorrect',
          unlockFailedTitle: 'Failed',
          ledgerErrorTitleBuilder: (String error) => error,
        ),
      );
      return bloc.stream.firstWhere(
        (WalletUnlockState state) =>
            state.status != WalletUnlockStatus.decrypting,
      );
    }

    final WalletUnlockBloc unbacked = buildBloc();
    for (int attempt = 1; attempt <= 5; attempt++) {
      final WalletUnlockState state = await enterWrongPassword(unbacked);
      expect(state.status, WalletUnlockStatus.failure);
      expect(state.autoEraseEnabled, isFalse);
      expect(failedAttempts, attempt);
    }

    failedAttempts = 0;
    await backupStore.markBackedUp();
    final WalletUnlockBloc backedUp = buildBloc();
    expect(backedUp.state.remainingAttempts, 3);
    expect(
      (await enterWrongPassword(backedUp)).status,
      WalletUnlockStatus.failure,
    );
    await enterWrongPassword(backedUp);
    expect(
      (await enterWrongPassword(backedUp)).status,
      WalletUnlockStatus.autoEraseTriggered,
    );
  });
}
