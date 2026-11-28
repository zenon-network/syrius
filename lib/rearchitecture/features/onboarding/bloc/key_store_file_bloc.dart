import 'dart:async';
import 'dart:convert';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'key_store_file_event.dart';
part 'key_store_file_state.dart';

/// BLoC responsible for creating a keystore wallet file and initializing
/// the decrypted wallet session.
class KeyStoreFileBloc extends Bloc<KeyStoreFileEvent, KeyStoreFileState> {
  /// Creates a [KeyStoreFileBloc].
  KeyStoreFileBloc({
    this._createKeyStoreWalletFile,
    Future<void> Function(String mnemonic, String password, {String? name})?
    createNamedKeyStoreWalletFile,
    Future<void> Function()? clearCachedAddresses,
    Future<void> Function(List<int> cipherKey)? initWalletAfterDecryption,
    WalletFile? Function()? getWalletFile,
  }) : _createNamedKeyStoreWalletFile =
           createNamedKeyStoreWalletFile ??
           WalletUtils.createKeyStoreWalletFile,
       _clearCachedAddresses =
           clearCachedAddresses ?? WalletUtils.clearCachedWalletAddresses,
       _initWalletAfterDecryption =
           initWalletAfterDecryption ?? InitUtils.initWalletAfterDecryption,
       _getWalletFile = getWalletFile ?? _defaultGetWalletFile,
       super(const KeyStoreFileInitial()) {
    on<KeyStoreFileCreateRequested>(
      _onCreateRequested,
      transformer: droppable(),
    );
  }

  final Future<void> Function(String mnemonic, String password)?
  _createKeyStoreWalletFile;
  final Future<void> Function(String mnemonic, String password, {String? name})
  _createNamedKeyStoreWalletFile;
  final Future<void> Function() _clearCachedAddresses;
  final Future<void> Function(List<int> cipherKey) _initWalletAfterDecryption;
  final WalletFile? Function() _getWalletFile;

  Future<void> _onCreateRequested(
    KeyStoreFileCreateRequested event,
    Emitter<KeyStoreFileState> emit,
  ) async {
    emit(const KeyStoreFileLoading());
    try {
      final Future<void> Function(String, String)? legacyCreator =
          _createKeyStoreWalletFile;
      if (legacyCreator != null) {
        await legacyCreator(event.mnemonic, event.password);
      } else {
        final String? trimmedName = event.walletName?.trim();
        await _createNamedKeyStoreWalletFile(
          event.mnemonic,
          event.password,
          name: trimmedName != null && trimmedName.isNotEmpty
              ? trimmedName
              : null,
        );
      }
      await _clearCachedAddresses();
      await _initWalletAfterDecryption(
        Crypto.digest(utf8.encode(event.password)),
      );
      final WalletFile? walletFile = _getWalletFile();
      if (walletFile is! KeyStoreWalletFile) {
        throw StateError('Created wallet file is not a KeyStoreWalletFile');
      }
      emit(KeyStoreFileSuccess(walletFile: walletFile));
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(KeyStoreFileFailure(error));
    }
  }

  static WalletFile? _defaultGetWalletFile() => kWalletFile;
}
