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
    Future<bool> Function(String name)? walletNameExists,
    Future<WalletFileMetadata?> Function(String baseAddress)?
    findExistingWalletByAddress,
    Future<void> Function()? clearCachedAddresses,
    Future<void> Function(List<int> cipherKey)? initWalletAfterDecryption,
    WalletFile? Function()? getWalletFile,
  }) : _createNamedKeyStoreWalletFile =
           createNamedKeyStoreWalletFile ??
           WalletUtils.createKeyStoreWalletFile,
       _walletNameExists =
           walletNameExists ??
           (_createKeyStoreWalletFile == null &&
                   createNamedKeyStoreWalletFile == null
               ? WalletFile.walletNameExistsCaseInsensitive
               : null),
       _findExistingWalletByAddress =
           findExistingWalletByAddress ??
           (_createKeyStoreWalletFile == null &&
                   createNamedKeyStoreWalletFile == null
               ? WalletFile.findExistingWalletWithBaseAddress
               : null),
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
  final Future<bool> Function(String name)? _walletNameExists;
  final Future<WalletFileMetadata?> Function(String baseAddress)?
  _findExistingWalletByAddress;
  final Future<void> Function() _clearCachedAddresses;
  final Future<void> Function(List<int> cipherKey) _initWalletAfterDecryption;
  final WalletFile? Function() _getWalletFile;

  Future<void> _onCreateRequested(
    KeyStoreFileCreateRequested event,
    Emitter<KeyStoreFileState> emit,
  ) async {
    emit(const KeyStoreFileLoading());
    try {
      final String? trimmedName = event.walletName?.trim();
      final String? effectiveName =
          trimmedName != null && trimmedName.isNotEmpty ? trimmedName : null;
      if (effectiveName != null) {
        if (WalletFile.validateWalletNameSyntax(effectiveName) != null) {
          throw WalletException('Wallet name contains invalid characters');
        }
        if (_walletNameExists != null &&
            await _walletNameExists(effectiveName)) {
          throw WalletException('A wallet with that name already exists');
        }
      }
      final Future<WalletFileMetadata?> Function(String)? duplicateFinder =
          _findExistingWalletByAddress;
      if (duplicateFinder != null) {
        final List<String> words = event.mnemonic
            .trim()
            .split(RegExp(r'\s+'))
            .where((String w) => w.isNotEmpty)
            .toList();
        if (Mnemonic.validateMnemonic(words)) {
          final KeyStore keyStore = KeyStore.fromMnemonic(words.join(' '));
          final Address baseAddr = await (await keyStore.getAccount())
              .getAddress();
          final WalletFileMetadata? existing = await duplicateFinder(
            baseAddr.toString(),
          );
          if (existing != null) {
            throw WalletException(
              'This wallet is already on this computer '
              '(${existing.displayName})',
            );
          }
        }
      }

      final Future<void> Function(String, String)? legacyCreator =
          _createKeyStoreWalletFile;
      if (legacyCreator != null) {
        await legacyCreator(event.mnemonic, event.password);
      } else {
        await _createNamedKeyStoreWalletFile(
          event.mnemonic,
          event.password,
          name: effectiveName,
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
