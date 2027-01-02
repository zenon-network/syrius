import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';

/// Returns how many failed unlock attempts erase the wallet at [walletPath]
/// (or the active wallet), or `0` when auto-erase is off for it.
///
/// A choice made in settings always applies. Until the user makes one,
/// auto-erase is on only for backed-up wallets: erasing a wallet that was never
/// backed up would lose its funds for good.
int effectiveAutoEraseLimit({
  String? walletPath,
  WalletBackupStore? backupStore,
}) {
  final bool isEnabled =
      kAutoEraseWalletEnabled ??
      (backupStore ?? WalletBackupStore()).isBackedUpSync(
        walletPath: walletPath,
      );
  return isEnabled
      ? (kAutoEraseWalletLimit ?? kAutoEraseNumAttemptsDefault).toInt()
      : 0;
}
