import 'dart:async';
import 'dart:collection';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:json_rpc_2/json_rpc_2.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/blocs.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/sync_info_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/l10n/app_localizations_resolver.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'auto_receive_tx_state.dart';

const String _kAlreadyReceivedRpcMessage =
    'account-block from-block already received';

/// Cubit worker that queues and receives unreceived account blocks.
class AutoReceiveTxWorker extends Cubit<AutoReceiveTxState> {
  /// Creates an [AutoReceiveTxWorker].
  AutoReceiveTxWorker({
    Zenon Function()? zenonProvider,
    NodeSyncMonitor? Function()? syncMonitorProvider,
    AccountBlockUtils Function()? accountBlockUtilsProvider,
    bool Function()? isAutoReceiveEnabled,
    bool Function()? isHtlcAutoUnlocking,
    void Function()? onRefreshPendingTransactions,
    void Function()? onTransactionReceived,
    String Function(String address)? addressLabelResolver,
    void Function(WalletNotification notification)? onNotification,
    AppLocalizations Function()? l10nProvider,
    @visibleForTesting
    this._refreshDebounce = const Duration(milliseconds: 400),
  }) : _zenonProvider = zenonProvider ?? _defaultZenonProvider,
       _syncMonitorProvider =
           syncMonitorProvider ?? _defaultSyncMonitorProvider,
       _accountBlockUtilsProvider =
           accountBlockUtilsProvider ?? AccountBlockUtils.new,
       _isAutoReceiveEnabled =
           isAutoReceiveEnabled ?? _defaultIsAutoReceiveEnabled,
       _isHtlcAutoUnlocking =
           isHtlcAutoUnlocking ?? _defaultIsHtlcAutoUnlocking,
       _onRefreshPendingTransactions =
           onRefreshPendingTransactions ?? _defaultRefreshPendingTransactions,
       _onTransactionReceived =
           onTransactionReceived ?? _defaultOnTransactionReceived,
       _addressLabelResolver =
           addressLabelResolver ?? ZenonAddressUtils.getLabel,
       _onNotification = onNotification ?? _defaultOnNotification,
       _l10nProvider = l10nProvider ?? resolveAppLocalizations,
       super(const AutoReceiveTxState());

  final Zenon Function() _zenonProvider;
  final NodeSyncMonitor? Function() _syncMonitorProvider;
  final AccountBlockUtils Function() _accountBlockUtilsProvider;
  final bool Function() _isAutoReceiveEnabled;
  final bool Function() _isHtlcAutoUnlocking;
  final void Function() _onRefreshPendingTransactions;
  final void Function() _onTransactionReceived;
  final String Function(String address) _addressLabelResolver;
  final void Function(WalletNotification notification) _onNotification;
  final AppLocalizations Function() _l10nProvider;
  final Duration _refreshDebounce;

  final Queue<Hash> _pool = Queue<Hash>();
  bool _running = false;
  int _poolGeneration = 0;
  bool _hasDroppedHashesWhileUnsynced = false;
  Timer? _refreshDebounceTimer;
  bool _hasPendingRefresh = false;
  int? _pendingRefreshSessionGeneration;

  /// Read-only view of pending block hashes queued for auto-receive.
  UnmodifiableListView<Hash> get pool => UnmodifiableListView<Hash>(_pool);

  /// Whether [addHash] dropped at least one unreceived block hash in the
  /// current session because the node reported an unsynced state.
  bool get hasDroppedHashesWhileUnsynced => _hasDroppedHashesWhileUnsynced;

  /// Clears the dropped-hash flag once a post-sync recovery sweep is scheduled.
  void clearDroppedHashesWhileUnsynced() {
    _hasDroppedHashesWhileUnsynced = false;
  }

  /// Enqueues [hash] directly into the pool for tests without querying node
  /// sync status, emitting the updated [AutoReceiveTxState].
  @visibleForTesting
  void enqueueForTesting(Hash hash) {
    if (!_pool.contains(hash)) {
      _pool.add(hash);
      _emitStatus();
    }
  }

  /// Whether a receive operation is currently in flight.
  bool get running => _running;

  /// Clears all pending hashes from the auto-receive queue and invalidates any
  /// in-flight async pool-population operations started before this clear.
  void clearPool() {
    _poolGeneration += 1;
    if (_hasPendingRefresh &&
        _pendingRefreshSessionGeneration !=
            InitUtils.walletSessionGeneration) {
      _cancelTransactionReceivedRefresh();
    }
    _hasDroppedHashesWhileUnsynced = false;
    _pool.clear();
    _safeEmit(
      AutoReceiveTxState(
        isRunning: _running,
        notificationSequence: state.notificationSequence,
      ),
    );
  }

  /// Manually receives a single account block by [currentHash].
  Future<AccountBlockTemplate?> autoReceiveTransactionHash(
    Hash currentHash,
  ) async {
    if (_running) {
      return null;
    }

    final int sessionGeneration = InitUtils.walletSessionGeneration;
    _running = true;
    _emitStatus();
    try {
      final AccountBlock? block = await _zenonProvider().ledger
          .getAccountBlockByHash(currentHash);
      if (block == null) {
        throw StateError('Account block not found for hash $currentHash');
      }
      if (isClosed || sessionGeneration != InitUtils.walletSessionGeneration) {
        return null;
      }
      final Address toAddress = block.toAddress;
      final AccountBlockTemplate transactionParams =
          AccountBlockTemplate.receive(currentHash);
      final AccountBlockTemplate response = await _accountBlockUtilsProvider()
          .createAccountBlock(
            transactionParams,
            'receive transaction',
            address: toAddress,
            waitForRequiredPlasma: true,
          );
      if (!isClosed &&
          sessionGeneration == InitUtils.walletSessionGeneration) {
        _onSuccess(response, toAddress.toString());
      }
      return response;
    } on RpcException catch (e, stackTrace) {
      if (!isClosed && sessionGeneration == InitUtils.walletSessionGeneration) {
        _sendErrorNotification(e);
      }
      Logger(
        'AutoReceiveTxWorker',
      ).log(Level.WARNING, 'autoReceiveTransactionHash', e, stackTrace);
      return null;
    } finally {
      _running = false;
      _emitStatus();
    }
  }

  /// Drains queued unreceived hashes while auto-receive is enabled and no
  /// higher-priority HTLC auto-unlock transaction is running.
  Future<void> autoReceive() async {
    if (!_isAutoReceiveEnabled()) {
      clearPool();
      return;
    }

    if (_running || _pool.isEmpty || _isHtlcAutoUnlocking()) {
      return;
    }

    final int sessionGeneration = InitUtils.walletSessionGeneration;
    _running = true;
    _emitStatus();
    try {
      while (_pool.isNotEmpty &&
          !isClosed &&
          sessionGeneration == InitUtils.walletSessionGeneration) {
        if (!_isAutoReceiveEnabled()) {
          clearPool();
          break;
        }
        // Give HTLC auto-unlock priority to send transactions.
        if (_isHtlcAutoUnlocking()) {
          break;
        }

        final int generation = _poolGeneration;
        final Hash currentHash = _pool.first;
        try {
          final AccountBlock? block = await _zenonProvider().ledger
              .getAccountBlockByHash(currentHash);
          if (isClosed ||
              generation != _poolGeneration ||
              sessionGeneration != InitUtils.walletSessionGeneration) {
            break;
          }
          if (block == null) {
            throw StateError('Account block not found for hash $currentHash');
          }
          final Address toAddress = block.toAddress;
          final AccountBlockTemplate transactionParams =
              AccountBlockTemplate.receive(currentHash);
          final AccountBlockTemplate response =
              await _accountBlockUtilsProvider().createAccountBlock(
                transactionParams,
                'receive transaction',
                address: toAddress,
                waitForRequiredPlasma: true,
              );
          // The receive is already on-chain. Remove its unchanged pool head
          // even if a lock/reset invalidated this session while sending; this
          // prevents a later drain from misreporting it as failed. A cleared or
          // replaced pool is never touched.
          if (generation == _poolGeneration &&
              _pool.isNotEmpty &&
              _pool.first == currentHash) {
            _pool.removeFirst();
          }
          if (isClosed ||
              sessionGeneration != InitUtils.walletSessionGeneration) {
            break;
          }
          if (generation != _poolGeneration) {
            // This receive block already succeeded on-chain before clearPool()
            // ran; refresh UI balances/txs even as we stop draining the old
            // queue.
            _scheduleTransactionReceivedRefresh(sessionGeneration);
            break;
          }
          _sendSuccessNotification(response, toAddress.toString());
          _scheduleTransactionReceivedRefresh(sessionGeneration);
        } on RpcException catch (e, stackTrace) {
          // Keep the diagnostic even when the old session's notification must
          // be suppressed; a later retry should not erase the original reason.
          Logger(
            'AutoReceiveTxWorker',
          ).log(Level.WARNING, 'autoReceive', e, stackTrace);
          if (isClosed ||
              generation != _poolGeneration ||
              sessionGeneration != InitUtils.walletSessionGeneration) {
            break;
          }
          _sendErrorNotification(e);
          if (e.message == _kAlreadyReceivedRpcMessage) {
            if (_pool.isNotEmpty && _pool.first == currentHash) {
              _pool.removeFirst();
            }
            continue;
          }
          break;
        } on Object catch (e, stackTrace) {
          Logger(
            'AutoReceiveTxWorker',
          ).log(Level.WARNING, 'autoReceive', e, stackTrace);
          if (isClosed ||
              generation != _poolGeneration ||
              sessionGeneration != InitUtils.walletSessionGeneration) {
            break;
          }
          if (e is LocalizedSyriusException &&
              e.code == SyriusErrorCode.addressNotInWalletList) {
            if (_pool.isNotEmpty && _pool.first == currentHash) {
              _pool.removeFirst();
            }
            _emitStatus();
            continue;
          }
          _sendErrorNotification(e);
          break;
        }
      }
    } finally {
      _running = false;
      // Flush a same-wallet trailing refresh immediately on loop exit without
      // gating on `_poolGeneration`; an old wallet session must not flush or
      // cancel a newer session's pending refresh.
      _flushTransactionReceivedRefresh(sessionGeneration);
      _emitStatus();
    }
  }

  void _scheduleTransactionReceivedRefresh(int sessionGeneration) {
    if (isClosed ||
        sessionGeneration != InitUtils.walletSessionGeneration) {
      return;
    }
    _hasPendingRefresh = true;
    _pendingRefreshSessionGeneration = sessionGeneration;
    _refreshDebounceTimer?.cancel();
    if (_refreshDebounce <= Duration.zero) {
      _flushTransactionReceivedRefresh(sessionGeneration);
      return;
    }
    _refreshDebounceTimer = Timer(
      _refreshDebounce,
      () => _flushTransactionReceivedRefresh(sessionGeneration),
    );
  }

  void _flushTransactionReceivedRefresh(int sessionGeneration) {
    if (_pendingRefreshSessionGeneration != sessionGeneration) {
      return;
    }
    final bool shouldFlush =
        _hasPendingRefresh &&
        !isClosed &&
        sessionGeneration == InitUtils.walletSessionGeneration;
    _cancelTransactionReceivedRefresh();
    if (shouldFlush) {
      _onTransactionReceived();
    }
  }

  void _cancelTransactionReceivedRefresh() {
    _refreshDebounceTimer?.cancel();
    _refreshDebounceTimer = null;
    _hasPendingRefresh = false;
    _pendingRefreshSessionGeneration = null;
  }

  /// Enqueues [hash] when the connected node is synced and the hash is not
  /// already queued, discarding stale completions if [clearPool] ran while
  /// awaiting node sync status.
  Future<void> addHash(Hash hash) async {
    final int generation = _poolGeneration;
    try {
      final Zenon activeZenon = _zenonProvider();
      final NodeSyncMonitor? syncMonitor = _syncMonitorProvider();
      final SyncInfo syncInfo =
          syncMonitor != null && identical(syncMonitor.zenon, activeZenon)
          ? await syncMonitor.fetch()
          : await activeZenon.stats.syncInfo();
      if (isClosed || generation != _poolGeneration) {
        return;
      }
      if (!_pool.contains(hash)) {
        if (syncInfo.isSynced) {
          _onRefreshPendingTransactions();
          _pool.add(hash);
          _emitStatus();
        } else {
          _hasDroppedHashesWhileUnsynced = true;
        }
      }
    } on Object catch (e, stackTrace) {
      Logger(
        'AutoReceiveTxWorker',
      ).log(Level.WARNING, 'addHash', e, stackTrace);
    }
  }

  @override
  Future<void> close() async {
    _cancelTransactionReceivedRefresh();
    await super.close();
  }

  void _emitStatus() {
    _safeEmit(
      AutoReceiveTxState(
        isRunning: _running,
        pendingCount: _pool.length,
        notificationSequence: state.notificationSequence,
      ),
    );
  }

  void _emitNotification(WalletNotification notification) {
    if (isClosed) {
      return;
    }
    try {
      _onNotification(notification);
    } on Object catch (e, stackTrace) {
      Logger(
        'AutoReceiveTxWorker',
      ).log(Level.WARNING, '_emitNotification', e, stackTrace);
    }
    emit(
      AutoReceiveTxState(
        isRunning: _running,
        pendingCount: _pool.length,
        lastNotification: notification,
        notificationSequence: state.notificationSequence + 1,
      ),
    );
  }

  void _safeEmit(AutoReceiveTxState nextState) {
    if (!isClosed) {
      emit(nextState);
    }
  }

  void _sendErrorNotification(Object error) {
    final AppLocalizations l10n = _l10nProvider();
    final String errorText = error is SyriusException
        ? error.localizedMessage(l10n)
        : error.toString();
    _emitNotification(
      WalletNotification(
        title: l10n.receiveTransactionFailed,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        details: l10n.failedToReceiveTransaction(errorText),
        type: NotificationType.error,
      ),
    );
  }

  void _onSuccess(AccountBlockTemplate block, String toAddress) {
    _onTransactionReceived();
    _sendSuccessNotification(block, toAddress);
  }

  void _sendSuccessNotification(AccountBlockTemplate block, String toAddress) {
    final AppLocalizations l10n = _l10nProvider();
    _emitNotification(
      WalletNotification(
        title: l10n.transactionReceivedOnAddress(
          _addressLabelResolver(toAddress),
        ),
        timestamp: DateTime.now().millisecondsSinceEpoch,
        details: l10n.transactionHashWithValue(block.hash.toString()),
        type: NotificationType.paymentReceived,
      ),
    );
  }

  static Zenon _defaultZenonProvider() => zenon!;

  static NodeSyncMonitor? _defaultSyncMonitorProvider() =>
      sl.isRegistered<NodeSyncMonitor>() ? sl<NodeSyncMonitor>() : null;

  static bool _defaultIsAutoReceiveEnabled() =>
      sharedPrefsService!.get(
            kAutoReceiveKey,
            defaultValue: kAutoReceiveDefaultValue,
          )
          as bool;

  static bool _defaultIsHtlcAutoUnlocking() =>
      sl<HtlcSwapAutoUnlockService>().isUnlocking;

  static void _defaultRefreshPendingTransactions() {
    final String? selectedAddress = kSelectedAddress;
    if (selectedAddress == null) {
      return;
    }
    sl.get<PendingTransactionsBloc>().add(
      InfiniteListRefreshRequested(address: Address.parse(selectedAddress)),
    );
  }

  static void _defaultOnTransactionReceived() {
    sl.get<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );

    final String? selectedAddress = kSelectedAddress;
    if (selectedAddress == null) {
      return;
    }
    final Address address = Address.parse(selectedAddress);
    sl.get<LatestTransactionsBloc>().add(
      InfiniteListRefreshRequested(address: address),
    );
    sl.get<PendingTransactionsBloc>().add(
      InfiniteListRefreshRequested(address: address),
    );
  }

  static void _defaultOnNotification(WalletNotification notification) {
    if (sl.isRegistered<NotificationsBloc>()) {
      unawaited(sl<NotificationsBloc>().addNotification(notification));
    }
  }
}
