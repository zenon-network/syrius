import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'dump_mnemonic_event.dart';
part 'dump_mnemonic_state.dart';

/// Decrypts the active software wallet file to display its mnemonic words.
class DumpMnemonicBloc extends Bloc<DumpMnemonicEvent, DumpMnemonicState> {
  /// Creates a [DumpMnemonicBloc].
  DumpMnemonicBloc({
    Future<WalletFile> Function(String walletPath, String password)?
    decryptWalletFile,
    String? Function()? walletPathProvider,
  }) : _decryptWalletFile = decryptWalletFile ?? WalletUtils.decryptWalletFile,
       _walletPathProvider = walletPathProvider ?? _defaultWalletPath,
       super(const DumpMnemonicInitial()) {
    on<DumpMnemonicSubmitted>(_onSubmitted, transformer: droppable());
    on<DumpMnemonicErrorCleared>(_onErrorCleared);
    on<DumpMnemonicCleared>(_onCleared);
  }

  final Future<WalletFile> Function(String walletPath, String password)
  _decryptWalletFile;
  final String? Function() _walletPathProvider;
  int _clearGeneration = 0;

  static String? _defaultWalletPath() => kWalletPath;

  void _onErrorCleared(
    DumpMnemonicErrorCleared event,
    Emitter<DumpMnemonicState> emit,
  ) {
    if (state is DumpMnemonicIncorrectPassword ||
        state is DumpMnemonicFailure) {
      emit(const DumpMnemonicInitial());
    }
  }

  void _onCleared(DumpMnemonicCleared event, Emitter<DumpMnemonicState> emit) {
    _clearGeneration += 1;
    if (state is! DumpMnemonicInitial) {
      emit(const DumpMnemonicInitial());
    }
  }

  FutureOr<void> _onSubmitted(
    DumpMnemonicSubmitted event,
    Emitter<DumpMnemonicState> emit,
  ) async {
    if (state is DumpMnemonicLoading || event.password.isEmpty) {
      return;
    }

    final int generation = _clearGeneration;
    emit(const DumpMnemonicLoading());
    try {
      final WalletFile walletFile = await _decryptWalletFile(
        _walletPathProvider()!,
        event.password,
      );
      final List<String> seedWords;
      try {
        seedWords = await walletFile.access<List<String>>(
          (Wallet wallet) async => (wallet as KeyStore).mnemonic!.split(' '),
        );
      } finally {
        try {
          await walletFile.close();
        } on Object catch (closeError, closeStackTrace) {
          Logger('DumpMnemonicBloc').log(
            Level.WARNING,
            'Failed to close temporary WalletFile',
            closeError,
            closeStackTrace,
          );
        }
      }
      if (_clearGeneration != generation) {
        return;
      }
      emit(DumpMnemonicUnlocked(seedWords: seedWords));
    } on IncorrectPasswordException {
      if (_clearGeneration != generation) {
        return;
      }
      emit(const DumpMnemonicIncorrectPassword());
    } on Object catch (error, stackTrace) {
      if (_clearGeneration != generation) {
        return;
      }
      addError(error, stackTrace);
      emit(DumpMnemonicFailure(errorMessage: error.toString()));
    }
  }
}
