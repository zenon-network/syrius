import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swap/model/p2p_swap.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/p2p_swap_repository.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/utils/swap_storage_error_sanitizer.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

part 'delete_p2p_swap_event.dart';

/// Base state for [DeleteP2pSwapBloc].
typedef DeleteP2pSwapState = ActionState<DeleteP2pSwapBloc>;

/// Initial state before deleting a P2P swap.
typedef DeleteP2pSwapInitial = ActionInitial<DeleteP2pSwapBloc>;

/// Loading state while deleting a P2P swap.
typedef DeleteP2pSwapLoading = ActionLoading<DeleteP2pSwapBloc>;

/// Success state emitted when a P2P swap is deleted.
typedef DeleteP2pSwapDone = ActionDone<DeleteP2pSwapBloc>;

/// Failure state emitted when deleting a P2P swap fails.
typedef DeleteP2pSwapFailure = ActionFailure<DeleteP2pSwapBloc>;

/// Deletes a persisted P2P swap.
class DeleteP2pSwapBloc extends Bloc<DeleteP2pSwapEvent, DeleteP2pSwapState> {
  /// Creates a [DeleteP2pSwapBloc].
  DeleteP2pSwapBloc({required this._swapRepository})
    : super(const DeleteP2pSwapInitial()) {
    on<DeleteP2pSwapRequested>(_onDeleteP2pSwapRequested);
  }

  final P2pSwapRepository<HtlcSwap> _swapRepository;

  Future<void> _onDeleteP2pSwapRequested(
    DeleteP2pSwapRequested event,
    Emitter<DeleteP2pSwapState> emit,
  ) => runAction<DeleteP2pSwapBloc>(
    emit: emit,
    onError: addError,
    catchAllObjects: true,
    sanitizeUnexpectedError: sanitizeSwapErrorForLogging,
    action: () => _swapRepository.deleteSwap(event.swapId),
  );
}
