import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/refresh_bloc_mixin.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'fetch_event.dart';

part 'fetch_state.dart';

/// A bloc that fetches a single data object for an address.
///
/// Subclasses provide [getData] to load the feature-specific data. A
/// [FetchRequestData] event triggers the request and emits either
/// [FetchPopulated] with the loaded data or [FetchFailure] with a
/// [SyriusException].
///
/// A request that failed unexpectedly, for example because no node was
/// connected yet, is retried for the same address once a node connects.
abstract class FetchBloc<T extends Object>
    extends Bloc<FetchEvent, FetchState<T>>
    with RefreshBlocMixin {
  /// Creates a new instance.
  FetchBloc({
    required this.zenon,
  }) : super(FetchInitial<T>()) {
    on<FetchRequestData>(_requestData);
    listenToNodeConnected(() {
      final FetchState<T> currentState = state;
      final Address? address = _requestedAddress;
      if (isClosed ||
          _inFlightRequests > 0 ||
          address == null ||
          currentState is! FetchFailure<T> ||
          currentState.exception is! FailureException) {
        return;
      }
      add(FetchRequestData(address: address));
    });
  }

  /// The [Zenon] SDK instance used for ledger interactions.
  final Zenon zenon;

  final ValueNotifier<bool> _isLoading = ValueNotifier<bool>(false);
  bool _isLoadingDisposed = false;
  int _inFlightRequests = 0;
  int _latestRequestId = 0;
  Address? _loadedAddress;
  Address? _requestedAddress;

  /// Notifies listeners while a [FetchRequestData] request is in flight.
  ValueListenable<bool> get isLoadingListenable => _isLoading;

  /// The [Address] that produced the most recent [FetchPopulated] state, or
  /// `null` if the state is unfetched or failed.
  Address? get loadedAddress => _loadedAddress;

  /// Retrieves the data for [address].
  Future<T> getData({required Address address});

  Future<void> _requestData(
    FetchRequestData event,
    Emitter<FetchState<Object>> emit,
  ) async {
    final int requestId = ++_latestRequestId;
    _requestedAddress = event.address;
    _inFlightRequests++;
    if (!isClosed && !_isLoading.value) {
      _isLoading.value = true;
    }
    try {
      final T data = await getData(address: event.address);
      if (!emit.isDone && requestId == _latestRequestId) {
        _loadedAddress = event.address;
        emit(FetchPopulated<T>(data: data));
      }
    } on SyriusException catch (e, stackTrace) {
      if (!emit.isDone && requestId == _latestRequestId) {
        _loadedAddress = null;
        emit(FetchFailure<T>(exception: e));
      }
      addError(e, stackTrace);
    } on Exception catch (e, stackTrace) {
      if (!emit.isDone && requestId == _latestRequestId) {
        _loadedAddress = null;
        emit(FetchFailure<T>(exception: FailureException()));
      }
      addError(e, stackTrace);
    } finally {
      _inFlightRequests--;
      if (!isClosed && _inFlightRequests == 0) {
        _isLoading.value = false;
      }
    }
  }

  @override
  Future<void> close() async {
    await cancelStreamSubscription();
    await super.close();
    if (!_isLoadingDisposed) {
      _isLoadingDisposed = true;
      _isLoading.dispose();
    }
  }
}
