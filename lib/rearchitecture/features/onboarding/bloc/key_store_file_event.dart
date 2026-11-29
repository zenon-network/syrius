part of 'key_store_file_bloc.dart';

/// Base class for keystore wallet file creation events.
sealed class KeyStoreFileEvent extends Equatable {
  /// Creates a [KeyStoreFileEvent].
  const KeyStoreFileEvent();

  @override
  List<Object?> get props => <Object?>[];
}

/// Requests creating a keystore wallet file and initializing the wallet.
final class KeyStoreFileCreateRequested extends KeyStoreFileEvent {
  /// Creates a [KeyStoreFileCreateRequested] event.
  const KeyStoreFileCreateRequested({
    required this.mnemonic,
    required this.password,
    this.walletName,
    this.markCreatedUnbacked = false,
    this.markBackedUp = false,
  });

  /// BIP-39 mnemonic phrase for the wallet.
  final String mnemonic;

  /// Encryption password for the keystore file.
  final String password;

  /// Optional human-readable file name for the new keystore.
  final String? walletName;

  /// When `true`, persists `isBackedUp: false` immediately after the keystore
  /// file is written and before post-decryption initialization runs so an init
  /// failure cannot leave a never-shown recovery phrase looking backed up.
  final bool markCreatedUnbacked;

  /// When `true`, persists `isBackedUp: true` immediately after the keystore
  /// file is written (for example, when importing an existing wallet). Takes
  /// precedence over [markCreatedUnbacked] if both are set.
  final bool markBackedUp;

  @override
  List<Object?> get props => <Object?>[
    mnemonic,
    password,
    walletName,
    markCreatedUnbacked,
    markBackedUp,
  ];
}
