import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/refresh_bloc_mixin.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/constants/api.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/functions/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'infinite_list_event.dart';

part 'infinite_list_state.dart';

// TODO(maznnwell): adapt doc so that it doesn't refer to transactions only
/// A bloc that manages the state of the latest transactions for a specific
/// address.
///
/// Each time the app starts, an [InfiniteListRequested] event should be
/// sent. This checks if there are any new data, if so, the current list is
/// updated. In this scenario we replaced the current data with the new data.
///
/// Too fetch additional data, the [InfiniteListMoreRequested] event can
/// be used. It's sent when the user scrolled to the bottom of the list. In
/// this scenario, the new data is appended to the old data.
///
/// Eventually, if we want to refresh the data completely, we can used the
/// [InfiniteListRefreshRequested] event. This is sent when a new default
/// address was selected and we want to load the latest transactions for that
/// address. In this case, an initial state is emitted, with an empty list,
/// followed by fetching page 0 for the new address.
abstract class InfiniteListBloc<T>
    extends Bloc<InfiniteListEvent, InfiniteListState<T>>
    with RefreshBlocMixin {
  /// Creates a new instance.
  InfiniteListBloc({
    required this.zenon,
    required this.pageSize,
  }) : super(InfiniteListState<T>.initial()) {
    listenToWsRestart(() {
      if (isClosed || _walletResetDormant) {
        return;
      }
      if (_activeFirstPageRequestId > 0) {
        add(InfiniteListRefreshRequested(address: _activeAddress));
        return;
      }
      final String? selectedAddress = kSelectedAddress;
      if (selectedAddress != null) {
        add(
          InfiniteListRefreshRequested(address: Address.parse(selectedAddress)),
        );
      }
    });
    listenToNodeConnected(() {
      if (isClosed ||
          _walletResetDormant ||
          _isLoading.value ||
          _activeFirstPageRequestId == 0 ||
          state.status != InfiniteListStatus.failure) {
        return;
      }
      add(InfiniteListRefreshRequested(address: _activeAddress));
    });
    on<InfiniteListRequested>(
      _onInfiniteListRequested,
      transformer: throttleDroppable(kThrottleDuration),
    );
    on<InfiniteListMoreRequested>(_onInfiniteListMoreRequested);
    on<_InfiniteListWalletResetRequested>(_onWalletResetRequested);
    on<InfiniteListRefreshRequested>(
      _onInfiniteListRefreshRequested,
      transformer: restartable(),
    );
  }

  /// The [Zenon] SDK instance used for ledger interactions.
  final Zenon zenon;

  /// THe number of results to be returned per page.
  final int pageSize;

  final ValueNotifier<bool> _isLoading = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isLoadingMore = ValueNotifier<bool>(false);
  final Map<List<T>, VoidCallback> _pendingPageCommits =
      Map<List<T>, VoidCallback>.identity();
  int _activeMoreRequests = 0;
  bool _isLoadingDisposed = false;
  int _activeFirstPageRequestId = 0;
  Address? _activeAddress;
  bool _walletResetDormant = false;
  int _walletResetGeneration = 0;
  final Set<Completer<void>> _pendingWalletResets = <Completer<void>>{};

  /// Notifies listeners while the latest initial or refresh page-0 fetch is in
  /// flight.
  ValueListenable<bool> get isLoadingListenable => _isLoading;

  /// Notifies listeners while a subsequent page (`InfiniteListMoreRequested`)
  /// fetch is in flight.
  ValueListenable<bool> get isLoadingMoreListenable => _isLoadingMore;

  /// Whether this bloc is waiting for its first explicit post-reset request.
  bool get isWalletResetDormant => _walletResetDormant;

  /// Registers [onCommit] to run only if [page] returned from [paginationFetch]
  /// is accepted by this bloc (i.e. not superseded or discarded).
  @protected
  void registerPageCommit(List<T> page, VoidCallback onCommit) {
    _pendingPageCommits[page] = onCommit;
  }

  /// Retrieves the data in a pagination manner, with the first page being 0
  Future<List<T>> paginationFetch({
    required Address? address,
    required int pageIndex,
    required int pageSize,
  });

  @override
  void add(InfiniteListEvent event) {
    final int generation = _walletResetGeneration;
    final InfiniteListEvent generationEvent = switch (event) {
      InfiniteListRequested() =>
        InfiniteListRequested._withWalletResetGeneration(
          generation,
          address: event.address,
        ),
      InfiniteListMoreRequested() =>
        InfiniteListMoreRequested._withWalletResetGeneration(
          generation,
          address: event.address,
        ),
      InfiniteListRefreshRequested() =>
        InfiniteListRefreshRequested._withWalletResetGeneration(
          generation,
          address: event.address,
        ),
      _InfiniteListWalletResetRequested() => event,
    };
    super.add(generationEvent);
  }

  /// Clears all wallet-specific state and invalidates outstanding responses.
  ///
  /// The returned future completes after the initial state has been emitted.
  /// WebSocket-triggered refreshes stay dormant until the next explicit
  /// first-page request for a wallet.
  Future<void> resetForWalletReset() {
    if (isClosed) return Future<void>.value();
    final Completer<void> completion = Completer<void>();
    _pendingWalletResets.add(completion);
    add(_InfiniteListWalletResetRequested(completion));
    return completion.future;
  }

  void _onWalletResetRequested(
    _InfiniteListWalletResetRequested event,
    Emitter<InfiniteListState<T>> emit,
  ) {
    try {
      _walletResetDormant = true;
      _walletResetGeneration++;
      _activeFirstPageRequestId++;
      _activeAddress = null;
      _pendingPageCommits.clear();
      _activeMoreRequests = 0;
      _isLoading.value = false;
      _isLoadingMore.value = false;
      onWalletReset();
      emit(InfiniteListState<T>.initial());
    } finally {
      _pendingWalletResets.remove(event.completion);
      if (!event.completion.isCompleted) event.completion.complete();
    }
  }

  /// Resets additional pagination state held by a concrete bloc.
  @protected
  void onWalletReset() {}

  Future<void> _onInfiniteListRequested(
    InfiniteListRequested event,
    Emitter<InfiniteListState<T>> emit,
  ) async {
    if (event._walletResetGeneration != _walletResetGeneration) {
      return;
    }
    await _fetchFirstPage(address: event.address, emit: emit);
  }

  Future<void> _fetchFirstPage({
    required Address? address,
    required Emitter<InfiniteListState<T>> emit,
  }) async {
    _walletResetDormant = false;
    _activeMoreRequests = 0;
    _isLoadingMore.value = false;
    final int requestId = ++_activeFirstPageRequestId;
    _activeAddress = address;
    if (!isClosed && !_isLoading.value) {
      _isLoading.value = true;
    }
    try {
      final List<T> newData = await paginationFetch(
        address: address,
        pageIndex: 0,
        pageSize: pageSize,
      );
      final VoidCallback? onCommit = _pendingPageCommits.remove(newData);
      if (emit.isDone || requestId != _activeFirstPageRequestId) {
        return;
      }

      onCommit?.call();
      final bool hasReachedMax = newData.length < pageSize;

      emit(
        state.copyWith(
          data: newData,
          hasReachedMax: hasReachedMax,
          status: InfiniteListStatus.success,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (emit.isDone || requestId != _activeFirstPageRequestId) {
        return;
      }
      addError(error, stackTrace);
      emit(
        state.copyWith(
          status: InfiniteListStatus.failure,
          error: FailureException(),
        ),
      );
    } finally {
      if (!isClosed && requestId == _activeFirstPageRequestId) {
        _isLoading.value = false;
      }
    }
  }

  Future<void> _onInfiniteListMoreRequested(
    InfiniteListMoreRequested event,
    Emitter<InfiniteListState<T>> emit,
  ) async {
    if (event._walletResetGeneration != _walletResetGeneration) {
      return;
    }
    if (_walletResetDormant || state.hasReachedMax) return;
    final int requestId = _activeFirstPageRequestId;
    if (requestId > 0 &&
        event.address != null &&
        _activeAddress != null &&
        event.address != _activeAddress) {
      return;
    }
    final List<T>? snapshotData = state.data;
    final List<T> currentData = snapshotData ?? <T>[];
    final int previousNumOfItems = currentData.length;
    final int pageIndex = previousNumOfItems ~/ pageSize;
    if (!isClosed) {
      _activeMoreRequests += 1;
      if (!_isLoadingMore.value) {
        _isLoadingMore.value = true;
      }
    }
    try {
      final List<T> data = await paginationFetch(
        address: event.address,
        pageIndex: pageIndex,
        pageSize: pageSize,
      );
      final VoidCallback? onCommit = _pendingPageCommits.remove(data);
      if (emit.isDone ||
          requestId != _activeFirstPageRequestId ||
          !identical(state.data, snapshotData)) {
        return;
      }

      onCommit?.call();
      final bool hasReachedMax = data.length < pageSize;

      emit(
        state.copyWith(
          data: <T>[...currentData, ...data],
          hasReachedMax: hasReachedMax,
          status: InfiniteListStatus.success,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (emit.isDone ||
          requestId != _activeFirstPageRequestId ||
          !identical(state.data, snapshotData)) {
        return;
      }
      addError(error, stackTrace);
      emit(
        state.copyWith(
          status: InfiniteListStatus.failure,
          error: FailureException(),
        ),
      );
    } finally {
      if (!isClosed && requestId == _activeFirstPageRequestId) {
        _activeMoreRequests = _activeMoreRequests > 0
            ? _activeMoreRequests - 1
            : 0;
        final bool stillLoading = _activeMoreRequests > 0;
        if (_isLoadingMore.value != stillLoading) {
          _isLoadingMore.value = stillLoading;
        }
      }
    }
  }

  Future<void> _onInfiniteListRefreshRequested(
    InfiniteListRefreshRequested event,
    Emitter<InfiniteListState<T>> emit,
  ) async {
    if (event._walletResetGeneration != _walletResetGeneration) {
      return;
    }
    emit(InfiniteListState<T>.initial());
    await _fetchFirstPage(address: event.address, emit: emit);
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
    if (!_isLoadingDisposed) {
      _isLoadingDisposed = true;
      _isLoading.dispose();
      _isLoadingMore.dispose();
    }
  }
}
