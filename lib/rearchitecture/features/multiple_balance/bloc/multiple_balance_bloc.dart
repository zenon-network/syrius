import 'dart:async';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/refresh_bloc_mixin.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'multiple_balance_event.dart';

part 'multiple_balance_state.dart';

/// A bloc responsible for managing transfer balances for a list of addresses.
class MultipleBalanceBloc
    extends Bloc<MultipleBalanceEvent, MultipleBalanceState>
    with RefreshBlocMixin {
  /// Creates a new instance of [MultipleBalanceBloc].
  MultipleBalanceBloc({required this.zenon})
    : super(const MultipleBalanceState()) {
    on<MultipleBalanceFetch>(_onFetchBalances, transformer: restartable());
    on<_MultipleBalanceWalletResetRequested>(_onWalletResetRequested);
    listenToWsRestart(
      () {
        if (!isClosed && !_walletResetDormant) {
          add(
            MultipleBalanceFetch(
              addresses: kDefaultAddressList.map((String? e) => e!).toList(),
            ),
          );
        }
      },
    );
    listenToNodeConnected(() {
      if (!isClosed &&
          !_walletResetDormant &&
          state.status == MultipleBalanceStatus.failure) {
        add(
          MultipleBalanceFetch(
            addresses: kDefaultAddressList.whereType<String>().toList(),
          ),
        );
      }
    });
  }

  /// The Zenon SDK instance for ledger interactions.
  final Zenon zenon;

  int _walletResetGeneration = 0;
  bool _walletResetDormant = false;
  final Set<Completer<void>> _pendingWalletResets = <Completer<void>>{};

  /// Handles the [MultipleBalanceFetch] event to fetch balances for all
  /// addresses.
  Future<void> _onFetchBalances(
    MultipleBalanceFetch event,
    Emitter<MultipleBalanceState> emit,
  ) async {
    final int? resetGeneration = event._walletResetGeneration;
    if (resetGeneration != _walletResetGeneration) return;
    if (event.addresses.isNotEmpty) {
      _walletResetDormant = false;
    }
    emit(state.copyWith(status: MultipleBalanceStatus.loading));

    try {
      final Map<String, AccountInfo> addressBalanceMap =
          <String, AccountInfo>{};
      final List<AccountInfo> accountInfoList = await Future.wait(
        event.addresses.map(
          _getBalancePerAddress,
        ),
      );
      if (emit.isDone || resetGeneration != _walletResetGeneration) {
        return;
      }

      for (final AccountInfo accountInfo in accountInfoList) {
        addressBalanceMap[accountInfo.address!] = accountInfo;
      }

      emit(
        state.copyWith(
          status: MultipleBalanceStatus.success,
          data: addressBalanceMap,
        ),
      );
    } on Exception catch (error, stackTrace) {
      if (emit.isDone || resetGeneration != _walletResetGeneration) {
        return;
      }
      addError(error, stackTrace);
      emit(
        state.copyWith(
          status: MultipleBalanceStatus.failure,
          error: FailureException(),
        ),
      );
    }
  }

  @override
  void add(MultipleBalanceEvent event) {
    if (event is MultipleBalanceFetch) {
      super.add(
        MultipleBalanceFetch._withWalletResetGeneration(
          addresses: event.addresses,
          walletResetGeneration: _walletResetGeneration,
        ),
      );
      return;
    }
    super.add(event);
  }

  /// Clears wallet-specific balances and invalidates outstanding responses.
  ///
  /// The returned future completes after the initial state has been emitted.
  /// WebSocket-triggered refreshes stay dormant until the next explicit
  /// non-empty fetch; an addressless cache-clear does not authorize reconnects.
  Future<void> resetForWalletReset() {
    if (isClosed) return Future<void>.value();
    final Completer<void> completion = Completer<void>();
    _pendingWalletResets.add(completion);
    add(_MultipleBalanceWalletResetRequested(completion));
    return completion.future;
  }

  void _onWalletResetRequested(
    _MultipleBalanceWalletResetRequested event,
    Emitter<MultipleBalanceState> emit,
  ) {
    try {
      _walletResetDormant = true;
      _walletResetGeneration++;
      emit(const MultipleBalanceState());
    } finally {
      _pendingWalletResets.remove(event.completion);
      if (!event.completion.isCompleted) event.completion.complete();
    }
  }

  /// Retrieves the account information for a specific [address].
  Future<AccountInfo> _getBalancePerAddress(String address) {
    return zenon.ledger.getAccountInfoByAddress(
      Address.parse(address),
    );
  }

  @override
  Future<void> close() async {
    try {
      await cancelStreamSubscription();
      await super.close();
    } finally {
      for (final Completer<void> completion in _pendingWalletResets) {
        if (!completion.isCompleted) completion.complete();
      }
      _pendingWalletResets.clear();
    }
  }
}
