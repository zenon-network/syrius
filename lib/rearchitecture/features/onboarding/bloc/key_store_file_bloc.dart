import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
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
    Future<void> Function(
      String mnemonic,
      String password, {
      String? name,
      bool mobileDeferredBackup,
    })?
    createKeyStoreWalletFileWithMetadata,
    Future<bool> Function(String name)? walletNameExists,
    Future<WalletFileMetadata?> Function(String baseAddress)?
    findExistingWalletByAddress,
    Future<void> Function()? clearCachedAddresses,
    this._initWalletAfterDecryption,
    this._initWalletAfterDecryptionWithLegacyKey,
    WalletFile? Function()? getWalletFile,
    String? Function()? getWalletPath,
    this._backupStore,
    this._onWalletCreated,
  }) : _createNamedKeyStoreWalletFile = createNamedKeyStoreWalletFile,
       _createKeyStoreWalletFileWithMetadata =
           createKeyStoreWalletFileWithMetadata ??
           WalletUtils.createKeyStoreWalletFile,
       _walletNameExists =
           walletNameExists ??
           (_createKeyStoreWalletFile == null &&
                   createNamedKeyStoreWalletFile == null &&
                   createKeyStoreWalletFileWithMetadata == null
               ? WalletFile.walletNameExistsCaseInsensitive
               : null),
       _findExistingWalletByAddress =
           findExistingWalletByAddress ??
           (_createKeyStoreWalletFile == null &&
                   createNamedKeyStoreWalletFile == null &&
                   createKeyStoreWalletFileWithMetadata == null
               ? WalletFile.findExistingWalletWithBaseAddress
               : null),
       _clearCachedAddresses =
           clearCachedAddresses ?? WalletUtils.clearCachedWalletAddresses,
       _getWalletFile = getWalletFile ?? _defaultGetWalletFile,
       _getWalletPath = getWalletPath ?? _defaultGetWalletPath,
       super(const KeyStoreFileInitial()) {
    on<KeyStoreFileCreateRequested>(
      _onCreateRequested,
      transformer: droppable(),
    );
  }

  final Future<void> Function(String mnemonic, String password)?
  _createKeyStoreWalletFile;
  final Future<void> Function(String mnemonic, String password, {String? name})?
  _createNamedKeyStoreWalletFile;
  final Future<void> Function(
    String mnemonic,
    String password, {
    String? name,
    bool mobileDeferredBackup,
  })
  _createKeyStoreWalletFileWithMetadata;
  final Future<bool> Function(String name)? _walletNameExists;
  final Future<WalletFileMetadata?> Function(String baseAddress)?
  _findExistingWalletByAddress;
  final Future<void> Function() _clearCachedAddresses;
  final Future<void> Function(List<int> cipherKey)? _initWalletAfterDecryption;
  final Future<void> Function(
    List<int> cipherKey, {
    List<int>? legacyHiveEncryptionKey,
  })?
  _initWalletAfterDecryptionWithLegacyKey;
  final WalletFile? Function() _getWalletFile;
  final String? Function() _getWalletPath;
  final WalletBackupStore? _backupStore;
  final Future<void> Function(KeyStoreWalletFile walletFile)? _onWalletCreated;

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
          final String joinedMnemonic = words.join(' ');
          final String baseAddr = await _deriveBaseAddressInIsolate(
            joinedMnemonic,
          );
          final WalletFileMetadata? existing = await duplicateFinder(baseAddr);
          if (existing != null) {
            throw WalletException(
              'This wallet is already on this computer '
              '(${existing.displayName})',
            );
          }
        }
      }

      final bool mobileDeferredBackup =
          event.markCreatedUnbacked && !event.markBackedUp;
      final Future<void> Function(String, String)? legacyCreator =
          _createKeyStoreWalletFile;
      final Future<void> Function(String, String, {String? name})?
      namedCreator = _createNamedKeyStoreWalletFile;
      if (legacyCreator != null) {
        await legacyCreator(event.mnemonic, event.password);
      } else if (namedCreator != null) {
        await namedCreator(event.mnemonic, event.password, name: effectiveName);
      } else {
        await _createKeyStoreWalletFileWithMetadata(
          event.mnemonic,
          event.password,
          name: effectiveName,
          mobileDeferredBackup: mobileDeferredBackup,
        );
      }
      await _persistInitialBackupStatus(event);
      await _clearCachedAddresses();
      final WalletFile? createdWalletFile = _getWalletFile();
      final List<int> legacyPasswordKey = Crypto.digest(
        utf8.encode(event.password),
      );
      final List<int> dbCipherKey =
          createdWalletFile?.htlcDbKey ?? legacyPasswordKey;
      final Future<void> Function(
        List<int> cipherKey, {
        List<int>? legacyHiveEncryptionKey,
      })?
      customInitWithLegacyKey = _initWalletAfterDecryptionWithLegacyKey;
      final Future<void> Function(List<int> cipherKey)? customInit =
          _initWalletAfterDecryption;
      if (customInitWithLegacyKey != null) {
        await customInitWithLegacyKey(
          dbCipherKey,
          legacyHiveEncryptionKey: legacyPasswordKey,
        );
      } else if (customInit != null) {
        await customInit(dbCipherKey);
      } else {
        await InitUtils.initWalletAfterDecryption(
          dbCipherKey,
          walletPassword: event.password,
          legacyHiveEncryptionKey: legacyPasswordKey,
        );
      }
      final WalletFile? walletFile = _getWalletFile();
      if (walletFile is! KeyStoreWalletFile) {
        throw StateError('Created wallet file is not a KeyStoreWalletFile');
      }
      final Future<void> Function(KeyStoreWalletFile walletFile)?
      onWalletCreated = _onWalletCreated;
      if (onWalletCreated != null) {
        try {
          await onWalletCreated(walletFile);
        } on Object catch (error, stackTrace) {
          Logger('KeyStoreFileBloc').log(
            Level.WARNING,
            'onWalletCreated callback failed',
            error,
            stackTrace,
          );
        }
      }
      emit(KeyStoreFileSuccess(walletFile: walletFile));
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(KeyStoreFileFailure(error));
    }
  }

  Future<void> _persistInitialBackupStatus(
    KeyStoreFileCreateRequested event,
  ) async {
    if (!event.markBackedUp && !event.markCreatedUnbacked) {
      return;
    }
    final String? walletPath = _resolveCreatedWalletPath();
    if (walletPath == null || walletPath.isEmpty) {
      return;
    }
    try {
      final WalletBackupStore store = _backupStore ?? WalletBackupStore();
      if (event.markBackedUp) {
        await store.markBackedUp(walletPath: walletPath);
      } else if (event.markCreatedUnbacked) {
        await store.markCreatedUnbacked(walletPath: walletPath);
      }
    } on Object catch (error, stackTrace) {
      Logger('KeyStoreFileBloc').log(
        Level.WARNING,
        'Failed to persist initial wallet backup status',
        error,
        stackTrace,
      );
    }
  }

  String? _resolveCreatedWalletPath() {
    final WalletFile? walletFile = _getWalletFile();
    if (walletFile != null) {
      try {
        final String candidate = walletFile.walletPath.trim();
        if (candidate.isNotEmpty) {
          return candidate;
        }
      } on Object {
        // Fall back to walletPathProvider when mocked WalletFile does not stub
        // walletPath.
      }
    }
    final String? fallback = _getWalletPath()?.trim();
    return (fallback != null && fallback.isNotEmpty) ? fallback : null;
  }

  static WalletFile? _defaultGetWalletFile() => kWalletFile;

  static String? _defaultGetWalletPath() => kWalletPath;

  static Future<String> _deriveBaseAddressInIsolate(String mnemonic) {
    return Isolate.run<String>(() => _deriveBaseAddressFromMnemonic(mnemonic));
  }

  static Future<String> _deriveBaseAddressFromMnemonic(String mnemonic) async {
    final KeyStore keyStore = KeyStore.fromMnemonic(mnemonic);
    return (await (await keyStore.getAccount()).getAddress()).toString();
  }
}
