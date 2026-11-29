part of 'wallet_backup_status_cubit.dart';

/// Urgency level for progressive recovery phrase backup nudges.
enum BackupUrgency {
  /// No backup reminder is needed (already backed up or hardware wallet).
  none,

  /// Calm, non-alarming backup recommendation (zero-balance unbacked wallet,
  /// or funded unbacked wallet inside an active temporary snooze window).
  gentle,

  /// High-contrast warning banner at rank -1 (index 0) because an unbacked
  /// software wallet holds non-zero funds or pending incoming transactions
  /// outside any active snooze window.
  criticalFunded,
}

/// Computes the pure [BackupUrgency] for a wallet from its backup state,
/// funding status, hardware-wallet flag, and optional snooze expiration.
BackupUrgency computeBackupUrgency({
  required bool isBackedUp,
  required bool hasNonZeroBalance,
  required bool isHardwareWallet,
  DateTime? snoozedUntil,
  DateTime? now,
}) {
  if (isHardwareWallet || isBackedUp) {
    return BackupUrgency.none;
  }
  if (!hasNonZeroBalance) {
    return BackupUrgency.gentle;
  }
  final DateTime currentTime = now ?? DateTime.now();
  if (snoozedUntil != null && currentTime.isBefore(snoozedUntil)) {
    return BackupUrgency.gentle;
  }
  return BackupUrgency.criticalFunded;
}

/// Returns `true` when any derived address in [balancesByAddress] holds a
/// non-zero ZNN, QSR, or ZTS token balance.
bool hasAnyNonZeroWalletBalance(Map<String, AccountInfo>? balancesByAddress) {
  if (balancesByAddress == null || balancesByAddress.isEmpty) {
    return false;
  }
  for (final AccountInfo info in balancesByAddress.values) {
    if ((info.znn() ?? BigInt.zero) > BigInt.zero ||
        (info.qsr() ?? BigInt.zero) > BigInt.zero) {
      return true;
    }
    final List<BalanceInfoListItem>? items = info.balanceInfoList;
    if (items != null) {
      for (final BalanceInfoListItem item in items) {
        if ((item.balance ?? BigInt.zero) > BigInt.zero) {
          return true;
        }
      }
    }
  }
  return false;
}

/// Returns `true` when [pendingBlocks] contains at least one incoming
/// unreceived transaction.
bool hasAnyPendingIncomingTransactions(List<AccountBlock>? pendingBlocks) {
  return pendingBlocks != null && pendingBlocks.isNotEmpty;
}

/// Immutable state emitted by [WalletBackupStatusCubit].
final class WalletBackupStatusState extends Equatable {
  /// Creates a [WalletBackupStatusState].
  const WalletBackupStatusState({
    required this.isBackedUp,
    required this.hasNonZeroBalance,
    required this.hasPendingIncoming,
    required this.isHardwareWallet,
    required this.urgency,
    this.snoozedUntil,
    this.firstReceivePromptShown = false,
  });

  /// Whether the active wallet is considered backed up (explicitly verified,
  /// exported, imported, or a legacy wallet without an unbacked record).
  final bool isBackedUp;

  /// Whether any derived address currently holds non-zero ZNN, QSR, or ZTS.
  final bool hasNonZeroBalance;

  /// Whether any pending incoming transactions exist for the active address.
  final bool hasPendingIncoming;

  /// Whether the active wallet is backed by a hardware device.
  final bool isHardwareWallet;

  /// Expiration time of the active snooze window, if any.
  final DateTime? snoozedUntil;

  /// Whether the non-blocking first-receive tip has already been shown.
  final bool firstReceivePromptShown;

  /// Derived contextual backup nudge urgency.
  final BackupUrgency urgency;

  /// Whether the wallet has either settled balances or pending incoming funds.
  bool get hasFundsOrPending => hasNonZeroBalance || hasPendingIncoming;

  /// Whether the non-blocking first-receive backup tip should be displayed.
  bool get shouldShowFirstReceiveTip =>
      !isBackedUp && !isHardwareWallet && !firstReceivePromptShown;

  @override
  List<Object?> get props => <Object?>[
    isBackedUp,
    hasNonZeroBalance,
    hasPendingIncoming,
    isHardwareWallet,
    snoozedUntil,
    firstReceivePromptShown,
    urgency,
  ];
}
