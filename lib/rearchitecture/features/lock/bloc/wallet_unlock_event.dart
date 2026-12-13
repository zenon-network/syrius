part of 'wallet_unlock_bloc.dart';

/// Base class for wallet unlock events.
sealed class WalletUnlockEvent extends Equatable {
  /// Creates a [WalletUnlockEvent].
  const WalletUnlockEvent();

  @override
  List<Object?> get props => <Object?>[];
}

/// Submits a password to unlock and optionally initialize the wallet.
final class WalletUnlockSubmitted extends WalletUnlockEvent {
  /// Creates a [WalletUnlockSubmitted] event.
  const WalletUnlockSubmitted({
    required this.password,
    required this.incorrectPasswordTitle,
    required this.unlockFailedTitle,
    required this.ledgerErrorTitleBuilder,
    this.fromBiometrics = false,
    this.walletPath,
  });

  /// Password entered by the user or retrieved via OS biometric unlock.
  final String password;

  /// Localized notification title for an incorrect password.
  final String incorrectPasswordTitle;

  /// Localized notification title for a generic unlock failure.
  final String unlockFailedTitle;

  /// Builds a localized notification title for a Ledger error.
  final String Function(String details) ledgerErrorTitleBuilder;

  /// Whether [password] originated from a stored mobile biometric credential.
  final bool fromBiometrics;

  /// Explicit wallet path the user intended to unlock; if provided and no
  /// longer matching the BLoC's active wallet selection, the submission is
  /// aborted before decrypting or charging failed unlock attempts.
  final String? walletPath;

  @override
  List<Object?> get props => <Object?>[
    password,
    incorrectPasswordTitle,
    unlockFailedTitle,
    fromBiometrics,
    walletPath,
  ];
}

/// Submits the previous wallet password to re-wrap a stale HTLC database key
/// after an older build changed the outer password without re-wrapping it.
final class WalletUnlockRekeySubmitted extends WalletUnlockEvent {
  /// Creates a [WalletUnlockRekeySubmitted] event.
  const WalletUnlockRekeySubmitted({
    required this.currentPassword,
    required this.previousPassword,
    required this.walletPath,
    required this.incorrectPasswordTitle,
    required this.unlockFailedTitle,
    required this.ledgerErrorTitleBuilder,
  });

  /// Verified current wallet password (outer payload key).
  final String currentPassword;

  /// Previous wallet password that still wraps `metadata['htlcDbKey']`.
  final String previousPassword;

  /// Wallet file selected when the rekey prompt was shown.
  final String walletPath;

  /// Localized notification title for an incorrect password.
  final String incorrectPasswordTitle;

  /// Localized notification title for a generic unlock failure.
  final String unlockFailedTitle;

  /// Builds a localized notification title for a Ledger error.
  final String Function(String details) ledgerErrorTitleBuilder;

  @override
  List<Object?> get props => <Object?>[
    currentPassword,
    previousPassword,
    walletPath,
    incorrectPasswordTitle,
    unlockFailedTitle,
  ];
}

/// Dismisses the previous-password prompt without modifying the wallet file.
final class WalletUnlockRekeyDismissed extends WalletUnlockEvent {
  /// Creates a [WalletUnlockRekeyDismissed] event.
  const WalletUnlockRekeyDismissed();
}

/// Clears transient unlock error state and refreshes per-wallet remaining
/// attempts after the user switches to a different wallet on the lock screen.
final class WalletUnlockWalletChanged extends WalletUnlockEvent {
  /// Creates a [WalletUnlockWalletChanged] event.
  const WalletUnlockWalletChanged();
}

/// Switches the active wallet file selected on the lock screen (`#lock-pick`).
final class WalletUnlockWalletSelected extends WalletUnlockEvent {
  /// Creates a [WalletUnlockWalletSelected] event.
  const WalletUnlockWalletSelected({required this.walletPath});

  /// Filesystem path of the newly selected wallet file.
  final String walletPath;

  @override
  List<Object?> get props => <Object?>[walletPath];
}

/// Reconciles any pending post-authentication attempt reset on lock-screen
/// mount and emits [WalletUnlockStatus.autoEraseTriggered] if the active wallet
/// is genuinely exhausted.
final class WalletUnlockMountChecked extends WalletUnlockEvent {
  /// Creates a [WalletUnlockMountChecked] event.
  const WalletUnlockMountChecked();
}
