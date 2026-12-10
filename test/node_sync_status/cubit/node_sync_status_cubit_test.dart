import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/rearchitecture.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/failure_exception.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart'
    show Tabs;
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class MockZenon extends Mock implements Zenon {}

class MockWsClient extends Mock implements WsClient {}

class MockNodeSyncMonitor extends Mock implements NodeSyncMonitor {}

void main() {
  initHydratedStorage();

  group('NodeSyncStatusCubit', () {
    late MockZenon mockZenon;
    late MockWsClient mockWsClient;
    late MockNodeSyncMonitor mockSyncMonitor;
    late NodeSyncStatusCubit nodeSyncStatusCubit;
    late FailureException exception;
    late SyncInfo syncInfo;
    late Pair<SyncState, SyncInfo> syncPair;

    setUp(() async {
      mockZenon = MockZenon();
      mockWsClient = MockWsClient();
      mockSyncMonitor = MockNodeSyncMonitor();
      exception = FailureException();
      nodeSyncStatusCubit = NodeSyncStatusCubit(
        syncMonitor: mockSyncMonitor,
        zenon: mockZenon,
      );

      syncInfo = SyncInfo.fromJson(<String, dynamic>{
        'state': 2,
        'currentHeight': 100,
        'targetHeight': 120,
      });

      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(() => mockWsClient.isClosed()).thenReturn(false);
      when(() => mockWsClient.status()).thenReturn(WebsocketStatus.running);

      when(() => mockSyncMonitor.fetch()).thenAnswer((_) async => syncInfo);

      syncPair = Pair<SyncState, SyncInfo>(SyncState.syncDone, syncInfo);
    });

    test('initial status is correct', () {
      expect(nodeSyncStatusCubit.state.status, TimerStatus.initial);
    });

    group('fromJson/toJson', () {
      test('can (de)serialize initial state', () {
        const NodeSyncStatusState initialState = NodeSyncStatusState();

        final Map<String, dynamic>? serialized = nodeSyncStatusCubit.toJson(
          initialState,
        );
        final NodeSyncStatusState? deserialized = nodeSyncStatusCubit.fromJson(
          serialized!,
        );
        expect(deserialized, equals(initialState));
      });

      test('can (de)serialize loading state', () {
        const NodeSyncStatusState loadingState = NodeSyncStatusState(
          status: TimerStatus.loading,
        );

        final Map<String, dynamic>? serialized = nodeSyncStatusCubit.toJson(
          loadingState,
        );
        final NodeSyncStatusState? deserialized = nodeSyncStatusCubit.fromJson(
          serialized!,
        );
        expect(deserialized, equals(loadingState));
      });

      test('can (de)serialize success state', () {
        final NodeSyncStatusState successState = NodeSyncStatusState(
          status: TimerStatus.success,
          data: syncPair,
        );

        final Map<String, dynamic>? serialized = nodeSyncStatusCubit.toJson(
          successState,
        );
        final NodeSyncStatusState? deserialized = nodeSyncStatusCubit.fromJson(
          serialized!,
        );

        expect(deserialized, isA<NodeSyncStatusState>());
        expect(deserialized!.status, equals(TimerStatus.success));
        expect(deserialized.data, isA<Pair<SyncState, SyncInfo>>());
        expect(deserialized.data!.first, equals(SyncState.syncDone));
        expect(deserialized.data!.second, isA<SyncInfo>());
      });

      test('can (de)serialize failure state', () {
        final NodeSyncStatusState failureState = NodeSyncStatusState(
          status: TimerStatus.failure,
          error: exception,
        );

        final Map<String, dynamic>? serialized = nodeSyncStatusCubit.toJson(
          failureState,
        );
        final NodeSyncStatusState? deserialized = nodeSyncStatusCubit.fromJson(
          serialized!,
        );
        expect(deserialized, equals(failureState));
      });
    });

    group('fetch', () {
      blocTest<NodeSyncStatusCubit, NodeSyncStatusState>(
        'emits [loading, success] when websocket is running and '
        'fetch returns syncInfo',
        build: () => nodeSyncStatusCubit,
        act: (NodeSyncStatusCubit cubit) => cubit.fetchDataPeriodically(),
        expect: () => <NodeSyncStatusState>[
          // Expected state changes
          const NodeSyncStatusState(status: TimerStatus.loading),
          NodeSyncStatusState(status: TimerStatus.success, data: syncPair),
        ],
      );

      blocTest<NodeSyncStatusCubit, NodeSyncStatusState>(
        'emits [loading, failure] when fetch throws an error',
        setUp: () {
          when(() => mockSyncMonitor.fetch()).thenThrow(exception);
        },
        build: () => nodeSyncStatusCubit,
        act: (NodeSyncStatusCubit cubit) => cubit.fetchDataPeriodically(),
        expect: () => <NodeSyncStatusState>[
          const NodeSyncStatusState(status: TimerStatus.loading),
          NodeSyncStatusState(status: TimerStatus.failure, error: exception),
        ],
      );

      test('resetForNodeSwitch clears cached syncInfo, resets hysteresis, and '
          'fetches fresh state for the new node', () async {
        final SyncInfo oldNodeSync = SyncInfo.fromJson(<String, dynamic>{
          'state': SyncState.syncDone.index,
          'currentHeight': 13205424,
          'targetHeight': 13205424,
        });
        final SyncInfo newNodeSync = SyncInfo.fromJson(<String, dynamic>{
          'state': SyncState.syncing.index,
          'currentHeight': 50000,
          'targetHeight': 50001,
        });
        int calls = 0;
        when(() => mockSyncMonitor.fetch()).thenAnswer((_) async {
          calls += 1;
          return calls == 1 ? oldNodeSync : newNodeSync;
        });

        addTearDown(nodeSyncStatusCubit.close);
        final List<NodeSyncStatusState> emitted = <NodeSyncStatusState>[];
        final StreamSubscription<NodeSyncStatusState> sub = nodeSyncStatusCubit
            .stream
            .listen(emitted.add);
        addTearDown(sub.cancel);

        await nodeSyncStatusCubit.fetchDataPeriodically();
        await Future<void>.delayed(Duration.zero);
        expect(nodeSyncStatusCubit.state.data?.first, SyncState.syncDone);
        expect(nodeSyncStatusCubit.state.data?.second.currentHeight, 13205424);

        emitted.clear();
        await nodeSyncStatusCubit.resetForNodeSwitch();
        await Future<void>.delayed(Duration.zero);

        // First emitted state clears stale cached SyncInfo immediately.
        expect(emitted.first.status, TimerStatus.loading);
        expect(emitted.first.data, isNull);
        // Second emitted state reflects the new node without retaining old
        // SyncState.syncDone hysteresis.
        expect(nodeSyncStatusCubit.state.status, TimerStatus.success);
        expect(nodeSyncStatusCubit.state.data?.first, SyncState.unknown);
        expect(nodeSyncStatusCubit.state.data?.second.currentHeight, 50000);
      });

      test(
        'resetForNodeSwitch discards stale in-flight fetch from previous node',
        () async {
          final Completer<SyncInfo> staleCompleter = Completer<SyncInfo>();
          final SyncInfo freshSync = SyncInfo.fromJson(<String, dynamic>{
            'state': SyncState.syncDone.index,
            'currentHeight': 42000,
            'targetHeight': 42000,
          });
          int calls = 0;
          when(() => mockSyncMonitor.fetch()).thenAnswer((_) {
            calls += 1;
            if (calls == 1) {
              return staleCompleter.future;
            }
            return Future<SyncInfo>.value(freshSync);
          });

          addTearDown(nodeSyncStatusCubit.close);

          final Future<void> staleFetch = nodeSyncStatusCubit
              .fetchDataPeriodically();
          await Future<void>.delayed(Duration.zero);

          await nodeSyncStatusCubit.resetForNodeSwitch();
          expect(nodeSyncStatusCubit.state.data?.second.currentHeight, 42000);

          // Late response from old node must not overwrite fresh node height.
          staleCompleter.complete(
            SyncInfo.fromJson(<String, dynamic>{
              'state': SyncState.syncing.index,
              'currentHeight': 13205424,
              'targetHeight': 13205500,
            }),
          );
          await staleFetch;
          await Future<void>.delayed(Duration.zero);

          expect(nodeSyncStatusCubit.state.data?.second.currentHeight, 42000);
          expect(nodeSyncStatusCubit.state.data?.first, SyncState.syncDone);
        },
      );

      test('backs off poll interval when steady syncDone and skips scheduled '
          'polling while locked', () async {
        final Tabs? previousPage = kCurrentPage;
        addTearDown(() {
          kCurrentPage = previousPage;
        });
        addTearDown(nodeSyncStatusCubit.close);

        kCurrentPage = Tabs.dashboard;
        // Before reaching syncDone, uses default 10s interval.
        expect(
          nodeSyncStatusCubit.nextRefreshInterval,
          nodeSyncStatusCubit.refreshInterval,
        );
        expect(nodeSyncStatusCubit.shouldSkipScheduledRefresh, isFalse);

        // After reaching syncDone, backs off to 30s steady interval.
        await nodeSyncStatusCubit.fetchDataPeriodically();
        expect(
          nodeSyncStatusCubit.nextRefreshInterval,
          NodeSyncStatusCubit.kSteadySyncedRefreshInterval,
        );

        // While locked on Lock screen, scheduled ticks are skipped (0 RPCs).
        kCurrentPage = Tabs.lock;
        expect(nodeSyncStatusCubit.shouldSkipScheduledRefresh, isTrue);
      });
    });
  });
}
