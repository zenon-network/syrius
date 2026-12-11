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
    listenToWsRestart(
      () {
        if (!isClosed) {
          add(
            MultipleBalanceFetch(
              addresses: kDefaultAddressList.map((String? e) => e!).toList(),
            ),
          );
        }
      },
    );
  }

  /// The Zenon SDK instance for ledger interactions.
  final Zenon zenon;

  /// Handles the [MultipleBalanceFetch] event to fetch balances for all
  /// addresses.
  Future<void> _onFetchBalances(
    MultipleBalanceFetch event,
    Emitter<MultipleBalanceState> emit,
  ) async {
    emit(state.copyWith(status: MultipleBalanceStatus.loading));

    try {
      final Map<String, AccountInfo> addressBalanceMap =
          <String, AccountInfo>{};
      final List<AccountInfo> accountInfoList = await Future.wait(
        event.addresses.map(
          _getBalancePerAddress,
        ),
      );
      if (emit.isDone) {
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
      if (emit.isDone) {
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

  /// Retrieves the account information for a specific [address].
  Future<AccountInfo> _getBalancePerAddress(String address) {
    return zenon.ledger.getAccountInfoByAddress(
      Address.parse(address),
    );
  }

  @override
  Future<void> close() async {
    await cancelStreamSubscription();
    await super.close();
  }
}
