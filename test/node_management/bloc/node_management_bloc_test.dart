import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/auto_receive_tx.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/node_management/node_management.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/embedded_node_genesis_helper.dart';
import '../../helpers/fake_wakelock.dart';

class MockNodeManagementRepository extends Mock
    implements NodeManagementRepository {}

class MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockHtlcSwapSyncService extends Mock implements HtlcSwapSyncService {}

class FakeWalletNotification extends Fake implements WalletNotification {}

class _RecordingBlocObserver extends BlocObserver {
  final List<Object> errors = <Object>[];

  @override
  void onError(BlocBase<dynamic> bloc, Object error, StackTrace stackTrace) {
    errors.add(error);
    super.onError(bloc, error, stackTrace);
  }
}

class _InMemorySharedPrefsService extends Fake implements SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};
  Future<void> Function(String key, dynamic value)? onPut;

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      store.containsKey(key) ? store[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    if (onPut != null) {
      await onPut!(key, value);
    }
    store[key] = value;
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeWalletNotification());
    registerFallbackValue(const EmbeddedNodeChainConfig());
  });

  group('NodeManagementBloc', () {
    const String customNode = 'wss://custom.node:35998';
    const String editedNode = 'wss://edited.node:35998';

    late MockNodeManagementRepository repository;
    late List<String> nodes;
    late String currentNode;
    late int clientChainId;
    late bool autoReceive;
    late int? previousGlobalNodeChainId;
    String? connectedNodeOverride;
    bool disconnectedOverride = false;

    setUp(() {
      previousGlobalNodeChainId = kNodeChainId;
      kNodeChainId = 1;
      NodeUtils.resetWebSocketCallbackStateForTesting();
      repository = MockNodeManagementRepository();
      nodes = <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl];
      currentNode = kEmbeddedNode;
      clientChainId = 1;
      autoReceive = true;
      connectedNodeOverride = null;
      disconnectedOverride = false;

      when(() => repository.shuffleCommunityNodes()).thenReturn(null);
      when(
        () => repository.getAvailableNodes(),
      ).thenAnswer((_) => List<String>.of(nodes));
      when(
        () => repository.getCurrentNode(fallback: any(named: 'fallback')),
      ).thenAnswer((_) => currentNode);
      when(
        () => repository.getClientChainId(),
      ).thenAnswer((_) => clientChainId);
      when(() => repository.getNodeChainId()).thenAnswer((_) async => 1);
      when(() => repository.getFrontierChainId()).thenAnswer((_) async => 1);
      when(() => repository.getAutoReceive()).thenAnswer((_) => autoReceive);
      when(() => repository.isWebSocketConnected()).thenReturn(true);
      when(() => repository.isConnectedToNode(any())).thenAnswer((
        Invocation inv,
      ) {
        if (disconnectedOverride) {
          return false;
        }
        final String node = inv.positionalArguments.first as String;
        return (connectedNodeOverride ?? currentNode) == node;
      });
      when(
        () => repository.connectToNode(
          any(),
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
          allowChainMismatchReuse: any(named: 'allowChainMismatchReuse'),
          approvedMismatchChainId: any(named: 'approvedMismatchChainId'),
        ),
      ).thenAnswer((Invocation inv) async {
        disconnectedOverride = false;
        connectedNodeOverride = inv.positionalArguments.first as String;
        return true;
      });
      when(() => repository.disconnectFromNode()).thenAnswer((_) {
        disconnectedOverride = true;
        connectedNodeOverride = null;
      });
      when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {});
      when(
        () => repository.waitForPendingEmbeddedStop(),
      ).thenAnswer((_) async => true);
      when(
        () => repository.probeNodeChainId(any()),
      ).thenAnswer((_) async => const NodeChainProbeResult.unsupported());
      when(
        () => repository.saveSelectedNode(
          any(),
          verifiedChainId: any(named: 'verifiedChainId'),
        ),
      ).thenAnswer((Invocation invocation) async {
        currentNode = invocation.positionalArguments.first as String;
      });
      when(
        () => repository.resetLastCheckedHtlcBlockHeight(
          chainId: any(named: 'chainId'),
          wipeGeneration: any(named: 'wipeGeneration'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.stopHtlcSwapSync()).thenAnswer((_) async => false);
      when(() => repository.startHtlcSwapSync()).thenReturn(null);
      when(() => repository.getHtlcWipeGeneration(any())).thenReturn(0);
      when(
        () => repository.incrementHtlcWipeGeneration(
          chainId: any(named: 'chainId'),
        ),
      ).thenAnswer((_) async => 1);
      when(
        () => repository.isHtlcCheckpointResetPending(
          chainId: any(named: 'chainId'),
        ),
      ).thenAnswer((_) async => false);
      when(
        () => repository.approveEmbeddedExternalConfig(
          expectedFingerprint: any(named: 'expectedFingerprint'),
        ),
      ).thenAnswer((_) async => true);
      when(() => repository.addCustomNode(any())).thenAnswer((
        Invocation invocation,
      ) async {
        nodes.add(invocation.positionalArguments.first as String);
      });
      when(
        () => repository.updateCustomNode(
          oldNode: any(named: 'oldNode'),
          newNode: any(named: 'newNode'),
        ),
      ).thenAnswer((Invocation invocation) async {
        final String oldNode = invocation.namedArguments[#oldNode] as String;
        final String newNode = invocation.namedArguments[#newNode] as String;
        final int idx = nodes.indexOf(oldNode);
        if (idx != -1) {
          nodes[idx] = newNode;
        }
      });
      when(() => repository.deleteCustomNode(any())).thenAnswer((
        Invocation invocation,
      ) async {
        nodes.remove(invocation.positionalArguments.first as String);
      });
      when(() => repository.saveClientChainId(any())).thenAnswer((
        Invocation invocation,
      ) async {
        clientChainId = invocation.positionalArguments.first as int;
      });
      when(
        () => repository.notifyClientChainIdChanged(any()),
      ).thenAnswer((_) async {});
      when(
        () => repository.saveAutoReceive(enabled: any(named: 'enabled')),
      ).thenAnswer((Invocation invocation) async {
        autoReceive = invocation.namedArguments[#enabled] as bool;
      });
      when(() => repository.triggerAutoReceive()).thenAnswer((_) async {});
      when(() => repository.clearAutoReceivePool()).thenReturn(null);
      when(() => repository.addNotification(any())).thenAnswer((_) async {});
      when(() => repository.reportError(any(), any())).thenAnswer((_) async {});
    });

    tearDown(() {
      kNodeChainId = previousGlobalNodeChainId;
    });

    NodeManagementBloc buildBloc({
      bool checkChainIdMismatch = true,
      bool resetHtlcBlockHeightOnChange = true,
    }) => NodeManagementBloc(
      repository: repository,
      checkChainIdMismatch: checkChainIdMismatch,
      resetHtlcBlockHeightOnChange: resetHtlcBlockHeightOnChange,
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'confirms node switch, resets HTLC block height, saves, and notifies',
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verify(
          () => repository.connectToNode(kLocalhostDefaultNodeUrl),
        ).called(1);
        verify(
          () => repository.resetLastCheckedHtlcBlockHeight(chainId: 1),
        ).called(1);
        verify(
          () => repository.saveSelectedNode(
            kLocalhostDefaultNodeUrl,
            verifiedChainId: 1,
          ),
        ).called(1);
        verify(() => repository.addNotification(any())).called(1);
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.selectedNode,
          'selectedNode',
          kLocalhostDefaultNodeUrl,
        ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'isConfirmingNode',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.confirmedNode,
              'confirmedNode',
              kLocalhostDefaultNodeUrl,
            )
            .having(
              (NodeManagementState s) => s.nodeConfirmedNonce,
              'nonce',
              1,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'emits chain ID mismatch prompt and rolls back when user cancels',
      setUp: () {
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls++;
          return frontierCalls == 1 ? 2 : 1;
        });
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) async {
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
          ),
        );
      },
      verify: (_) {
        verify(
          () => repository.connectToNode(kLocalhostDefaultNodeUrl),
        ).called(1);
        verify(() => repository.disconnectFromNode()).called(1);
        verify(() => repository.connectToNode(kEmbeddedNode)).called(1);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verifyNever(
          () => repository.resetLastCheckedHtlcBlockHeight(
            chainId: any(named: 'chainId'),
          ),
        );
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.selectedNode,
          'selectedNode',
          kLocalhostDefaultNodeUrl,
        ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'isConfirmingNode',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode cleared on prompt',
              false,
            )
            .having(
              (NodeManagementState s) => s.pendingChainIdMismatch?.nodeChainId,
              'mismatch nodeChainId',
              2,
            ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'isConfirmingNode during rollback',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode',
              false,
            )
            .having(
              (NodeManagementState s) => s.selectedNode,
              'reverted selectedNode',
              kEmbeddedNode,
            )
            .having(
              (NodeManagementState s) => s.pendingChainIdMismatch,
              'cleared prompt',
              isNull,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'passes verified frontier chain ID explicitly to HTLC checkpoint reset',
      setUp: () {
        kNodeChainId = 1;
        clientChainId = 2;
        when(() => repository.getNodeChainId()).thenAnswer((_) async => 1);
        when(() => repository.getFrontierChainId()).thenAnswer((_) async => 2);
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verify(
          () => repository.resetLastCheckedHtlcBlockHeight(chainId: 2),
        ).called(1);
        verifyNever(() => repository.getNodeChainId());
        expect(kNodeChainId, 2);
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'restores previous live connection when frontier lookup fails pre-commit',
      setUp: () {
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls++;
          if (frontierCalls == 1) {
            throw StateError('frontier failed');
          }
          return 1;
        });
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verifyInOrder(<Object? Function()>[
          () => repository.connectToNode(kLocalhostDefaultNodeUrl),
          () => repository.disconnectFromNode(),
          () => repository.connectToNode(kEmbeddedNode),
        ]);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.selectedNode,
          'selectedNode',
          kLocalhostDefaultNodeUrl,
        ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'isConfirmingNode',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode',
              false,
            )
            .having(
              (NodeManagementState s) => s.selectedNode,
              'selectedNode',
              kEmbeddedNode,
            )
            .having(
              (NodeManagementState s) => s.isDisconnected,
              'isDisconnected',
              false,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'emits disconnected state when pre-commit rollback reconnect also fails',
      setUp: () {
        when(
          () => repository.resetLastCheckedHtlcBlockHeight(
            chainId: any(named: 'chainId'),
          ),
        ).thenThrow(StateError('db error'));
        when(
          () => repository.connectToNode(kEmbeddedNode),
        ).thenAnswer((_) async => false);
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verify(() => repository.disconnectFromNode()).called(2);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>(),
        isA<NodeManagementState>(),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isDisconnected,
              'isDisconnected',
              true,
            )
            .having(
              (NodeManagementState s) => s.selectedNode,
              'selectedNode',
              kEmbeddedNode,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'does not roll back committed node switch when notification throws',
      setUp: () {
        when(
          () => repository.addNotification(any()),
        ).thenThrow(StateError('notification failed'));
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verify(
          () => repository.saveSelectedNode(
            kLocalhostDefaultNodeUrl,
            verifiedChainId: 1,
          ),
        ).called(1);
        verifyNever(() => repository.connectToNode(kEmbeddedNode));
        verify(
          () => repository.reportError(any(), 'Connection failed'),
        ).called(1);
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>(),
        isA<NodeManagementState>(),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.confirmedNode,
              'confirmedNode',
              kLocalhostDefaultNodeUrl,
            )
            .having(
              (NodeManagementState s) => s.isDisconnected,
              'isDisconnected',
              false,
            )
            .having(
              (NodeManagementState s) => s.nodeConfirmedNonce,
              'nonce',
              1,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'preserves mismatch prompt with retry path when cancel reconnect fails',
      setUp: () {
        int previousConnectAttempts = 0;
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls++;
          return frontierCalls == 1 ? 2 : 1;
        });
        when(() => repository.connectToNode(kEmbeddedNode)).thenAnswer((
          _,
        ) async {
          previousConnectAttempts++;
          return previousConnectAttempts > 1;
        });
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) async {
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
            connectionUnavailableMessage: 'Previous offline',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
            connectionUnavailableMessage: 'Previous offline',
          ),
        );
      },
      verify: (_) {
        verify(() => repository.connectToNode(kEmbeddedNode)).called(2);
        verify(() => repository.getFrontierChainId()).called(2);
        verify(
          () => repository.reportError(any(), 'Connection failed'),
        ).called(1);
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>(),
        isA<NodeManagementState>(),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode cleared on prompt',
              false,
            )
            .having(
              (NodeManagementState s) =>
                  s.pendingChainIdMismatch?.reconnectFailed,
              'initial prompt',
              false,
            ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'first cancel reconnect attempt',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) =>
                  s.pendingChainIdMismatch?.reconnectFailed,
              'retained prompt with reconnectFailed',
              true,
            )
            .having(
              (NodeManagementState s) => s.isDisconnected,
              'isDisconnected',
              true,
            ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'retrying reconnect',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.pendingChainIdMismatch,
              'cleared after successful retry',
              isNull,
            )
            .having(
              (NodeManagementState s) => s.isDisconnected,
              'restored connection',
              false,
            )
            .having(
              (NodeManagementState s) => s.selectedNode,
              'restored selectedNode',
              kEmbeddedNode,
            ),
      ],
    );

    test(
      'drops concurrent mismatch recovery action while reconnect dial runs',
      () async {
        final Completer<bool> secondReconnectCompleter = Completer<bool>();
        int previousConnectAttempts = 0;
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls++;
          return frontierCalls == 1 ? 2 : 1;
        });
        when(() => repository.connectToNode(kEmbeddedNode)).thenAnswer((_) {
          previousConnectAttempts++;
          if (previousConnectAttempts == 1) {
            return Future<bool>.value(false);
          }
          return secondReconnectCompleter.future;
        });

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Trigger initial mismatch, then fail the first cancel-reconnect.
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.pendingChainIdMismatch?.node,
              'pending mismatch',
              kLocalhostDefaultNodeUrl,
            ),
          ),
        );

        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) =>
                  s.pendingChainIdMismatch?.reconnectFailed,
              'reconnectFailed',
              true,
            ),
          ),
        );

        // Start retry reconnect, then concurrently dispatch proceed: true.
        bloc
          ..add(
            const NodeManagementChainIdMismatchResolved(
              proceed: false,
              connectionFailedTitle: 'Connection failed',
            ),
          )
          ..add(
            const NodeManagementChainIdMismatchResolved(
              proceed: true,
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await Future<void>.delayed(Duration.zero);

        secondReconnectCompleter.complete(true);
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.pendingChainIdMismatch,
                  'cleared mismatch',
                  isNull,
                )
                .having(
                  (NodeManagementState s) => s.confirmedNode,
                  'confirmedNode remains previous',
                  kEmbeddedNode,
                ),
          ),
        );

        // Candidate node was only dialed once initially, never re-dialed or
        // committed by the dropped concurrent proceed event.
        verify(
          () => repository.connectToNode(kLocalhostDefaultNodeUrl),
        ).called(1);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
      },
    );

    test('releases node-switch guard once terminal state is published before '
        'post-commit notification completes', () async {
      final Completer<void> firstNotification = Completer<void>();
      int notificationCalls = 0;
      when(() => repository.addNotification(any())).thenAnswer((_) {
        notificationCalls++;
        return notificationCalls == 1
            ? firstNotification.future
            : Future<void>.value();
      });

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc
        ..add(const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>()
              .having(
                (NodeManagementState s) => s.confirmedNode,
                'first confirmed',
                kLocalhostDefaultNodeUrl,
              )
              .having(
                (NodeManagementState s) => s.isConfirmingNode,
                'not confirming',
                false,
              ),
        ),
      );

      // Confirm another node while first notification is still pending.
      bloc
        ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>().having(
            (NodeManagementState s) => s.confirmedNode,
            'second confirmed',
            kEmbeddedNode,
          ),
        ),
      );

      firstNotification.complete();
      await Future<void>.delayed(Duration.zero);
      verify(
        () => repository.saveSelectedNode(kEmbeddedNode, verifiedChainId: 1),
      ).called(1);
    });

    test(
      'prompts again if retry proceed observes a different mismatched chain ID',
      () async {
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls++;
          return frontierCalls == 1 ? 2 : 3;
        });
        when(
          () => repository.connectToNode(kEmbeddedNode),
        ).thenAnswer((_) async => false);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.pendingChainIdMismatch?.nodeChainId,
              'initial chain 2',
              2,
            ),
          ),
        );

        // Cancel reconnect fails -> banner retained for chain 2.
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) =>
                  s.pendingChainIdMismatch?.reconnectFailed,
              'reconnectFailed',
              true,
            ),
          ),
        );

        // User clicks Proceed anyway -> node now reports chain 3 -> must prompt
        // again rather than finalizing silently.
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: true,
            connectionFailedTitle: 'Connection failed',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) =>
                      s.pendingChainIdMismatch?.nodeChainId,
                  'new prompt chain 3',
                  3,
                )
                .having(
                  (NodeManagementState s) =>
                      s.pendingChainIdMismatch?.reconnectFailed,
                  'fresh prompt',
                  false,
                ),
          ),
        );

        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
      },
    );

    test(
      'blocks client chain-ID changes while a node switch operation is active',
      () async {
        final Completer<void> saveCompleter = Completer<void>();
        when(
          () => repository.saveSelectedNode(
            kLocalhostDefaultNodeUrl,
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        ).thenAnswer((_) async {
          await saveCompleter.future;
          currentNode = kLocalhostDefaultNodeUrl;
        });

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await Future<void>.delayed(Duration.zero);

        // Attempt to change clientChainId while node switch is awaiting commit.
        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 9,
            successTitle: 'Chain changed',
            successDetails: '1 -> 9',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        saveCompleter.complete();
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.confirmedNode,
                  'confirmedNode',
                  kLocalhostDefaultNodeUrl,
                )
                .having(
                  (NodeManagementState s) => s.clientChainId,
                  'clientChainId unchanged',
                  1,
                ),
          ),
        );

        verifyNever(() => repository.saveClientChainId(any()));
      },
    );

    test(
      're-reads live frontier chain ID on Proceed even without reconnecting',
      () async {
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls++;
          return frontierCalls == 1 ? 2 : 4;
        });

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.pendingChainIdMismatch?.nodeChainId,
              'initial mismatch 2',
              2,
            ),
          ),
        );

        // While dialog is open, endpoint changes to chain 4.
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: true,
            connectionFailedTitle: 'Connection failed',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) =>
                      s.pendingChainIdMismatch?.nodeChainId,
                  're-prompted with live chain 4',
                  4,
                )
                .having(
                  (NodeManagementState s) =>
                      s.pendingChainIdMismatch?.reconnectFailed,
                  'fresh prompt',
                  false,
                ),
          ),
        );

        verify(() => repository.getFrontierChainId()).called(2);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
      },
    );

    test('never rolls back committed switch when both addNotification and '
        'reportError throw post-commit', () async {
      when(
        () => repository.addNotification(any()),
      ).thenThrow(StateError('notification failed'));
      when(
        () => repository.reportError(any(), any()),
      ).thenThrow(StateError('report failed'));

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc
        ..add(const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>()
              .having(
                (NodeManagementState s) => s.confirmedNode,
                'committed node',
                kLocalhostDefaultNodeUrl,
              )
              .having(
                (NodeManagementState s) => s.isDisconnected,
                'still connected',
                false,
              ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      verifyNever(() => repository.disconnectFromNode());
      verifyNever(() => repository.connectToNode(kEmbeddedNode));
    });

    test('restores previous connection on frontier failure even if reportError '
        'throws', () async {
      int frontierCalls = 0;
      when(() => repository.getFrontierChainId()).thenAnswer((_) async {
        frontierCalls++;
        if (frontierCalls == 1) {
          throw StateError('frontier failed');
        }
        return 1;
      });
      when(
        () => repository.reportError(any(), any()),
      ).thenThrow(StateError('report failed'));

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc
        ..add(const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>()
              .having(
                (NodeManagementState s) => s.isConfirmingNode,
                'isConfirmingNode',
                false,
              )
              .having(
                (NodeManagementState s) => s.selectedNode,
                'restored selectedNode',
                kEmbeddedNode,
              )
              .having(
                (NodeManagementState s) => s.isDisconnected,
                'isDisconnected',
                false,
              ),
        ),
      );

      verify(() => repository.connectToNode(kEmbeddedNode)).called(1);
    });

    test(
      'releases operation token after failed chain-ID save before reportError '
      'completes',
      () async {
        final Completer<void> reportCompleter = Completer<void>();
        when(
          () => repository.saveClientChainId(9),
        ).thenThrow(StateError('write failed'));
        when(
          () => repository.reportError(any(), 'Chain error'),
        ).thenAnswer((_) => reportCompleter.future);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 9,
            successTitle: 'Chain changed',
            successDetails: '1 -> 9',
            errorTitle: 'Chain error',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.isConfirmingChainId,
              'isConfirmingChainId cleared',
              false,
            ),
          ),
        );

        // Immediately start a node switch while reportError is still pending.
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.confirmedNode,
              'confirmedNode',
              kLocalhostDefaultNodeUrl,
            ),
          ),
        );

        reportCompleter.complete();
        await Future<void>.delayed(Duration.zero);
        verify(
          () => repository.saveSelectedNode(
            kLocalhostDefaultNodeUrl,
            verifiedChainId: 1,
          ),
        ).called(1);
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'adds, edits, and deletes a custom node',
      build: buildBloc,
      act: (NodeManagementBloc bloc) async {
        bloc.add(
          const NodeManagementAddNodeRequested(
            node: customNode,
            duplicateDetails: 'dup',
            duplicateTitle: 'dup',
            successTitle: 'added',
            successDetails: 'added',
            errorTitle: 'err',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementEditNodeRequested(
            oldNode: customNode,
            newNode: editedNode,
            emptyErrorMessage: 'empty',
            tooLongErrorMessage: 'long',
            duplicateErrorMessage: 'dup',
            errorTitle: 'err',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementDeleteNodeRequested(
            node: editedNode,
            errorTitle: 'del err',
          ),
        );
      },
      verify: (_) {
        verify(() => repository.addCustomNode(customNode)).called(1);
        verify(
          () => repository.updateCustomNode(
            oldNode: customNode,
            newNode: editedNode,
          ),
        ).called(1);
        verify(() => repository.deleteCustomNode(editedNode)).called(1);
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'updates client chain identifier and notifies',
      build: buildBloc,
      act: (NodeManagementBloc bloc) => bloc.add(
        const NodeManagementChainIdChanged(
          newChainId: 3,
          successTitle: 'Chain changed',
          successDetails: '1 -> 3',
          errorTitle: 'Chain error',
        ),
      ),
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingChainId,
          'isConfirmingChainId',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.clientChainId,
              'clientChainId',
              3,
            )
            .having(
              (NodeManagementState s) => s.chainIdChangedNonce,
              'nonce',
              1,
            ),
      ],
      verify: (_) {
        verify(() => repository.saveClientChainId(3)).called(1);
        verify(() => repository.notifyClientChainIdChanged(3)).called(1);
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'commits client chain ID to UI even if WalletConnect notification fails',
      setUp: () {
        when(
          () => repository.notifyClientChainIdChanged(any()),
        ).thenThrow(StateError('wc failed'));
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) => bloc.add(
        const NodeManagementChainIdChanged(
          newChainId: 4,
          successTitle: 'Chain changed',
          successDetails: '1 -> 4',
          errorTitle: 'Chain error',
        ),
      ),
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingChainId,
          'isConfirmingChainId',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.clientChainId,
              'clientChainId',
              4,
            )
            .having(
              (NodeManagementState s) => s.chainIdChangedNonce,
              'nonce',
              1,
            ),
      ],
      verify: (_) {
        verify(() => repository.reportError(any(), 'Chain error')).called(1);
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'toggles auto-receive preference',
      build: () => buildBloc(
        checkChainIdMismatch: false,
        resetHtlcBlockHeightOnChange: false,
      ),
      act: (NodeManagementBloc bloc) => bloc.add(
        const NodeManagementAutoReceiveToggled(
          enabled: false,
          notificationTitle: 'Disabled',
          notificationDetails: 'Disabled',
          errorTitle: 'Error',
        ),
      ),
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.autoReceive,
          'autoReceive',
          false,
        ),
      ],
      verify: (_) {
        verify(() => repository.saveAutoReceive(enabled: false)).called(1);
        verify(() => repository.clearAutoReceivePool()).called(1);
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'probes remote node without mutating live connection on chain ID '
      'mismatch and cancels cleanly without reconnecting',
      setUp: () {
        nodes = <String>[kEmbeddedNode, customNode];
        when(
          () => repository.probeNodeChainId(customNode),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) async {
        bloc
          ..add(const NodeManagementNodeSelected(node: customNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
          ),
        );
      },
      verify: (_) {
        verify(() => repository.probeNodeChainId(customNode)).called(1);
        verifyNever(() => repository.connectToNode(any()));
        verifyNever(() => repository.disconnectFromNode());
        verifyNever(() => repository.stopEmbeddedNode());
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        expect(kNodeChainId, 1);
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.selectedNode,
          'selectedNode',
          customNode,
        ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'isConfirmingNode',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode cleared',
              false,
            )
            .having(
              (NodeManagementState s) => s.pendingChainIdMismatch?.nodeChainId,
              'probed chain ID',
              73404,
            )
            .having(
              (NodeManagementState s) =>
                  s.pendingChainIdMismatch?.connectedToTarget,
              'live socket untouched',
              false,
            ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode',
              false,
            )
            .having(
              (NodeManagementState s) => s.selectedNode,
              'reverted selectedNode',
              kEmbeddedNode,
            )
            .having(
              (NodeManagementState s) => s.pendingChainIdMismatch,
              'cleared prompt',
              isNull,
            )
            .having(
              (NodeManagementState s) => s.isDisconnected,
              'still connected',
              false,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'connects and commits remote node after user proceeds on probed chain '
      'ID mismatch and stops embedded node post-commit',
      setUp: () {
        nodes = <String>[kEmbeddedNode, customNode];
        when(
          () => repository.probeNodeChainId(customNode),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));
        when(
          () => repository.getFrontierChainId(),
        ).thenAnswer((_) async => 73404);
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) async {
        bloc
          ..add(const NodeManagementNodeSelected(node: customNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: true,
            connectionFailedTitle: 'Connection failed',
          ),
        );
      },
      verify: (_) {
        verify(() => repository.probeNodeChainId(customNode)).called(1);
        verify(() => repository.connectToNode(customNode)).called(1);
        verify(() => repository.getFrontierChainId()).called(1);
        verify(
          () => repository.saveSelectedNode(customNode, verifiedChainId: 73404),
        ).called(1);
        verify(() => repository.stopEmbeddedNode()).called(1);
        expect(kNodeChainId, 73404);
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.selectedNode,
          'selectedNode',
          customNode,
        ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'isConfirmingNode',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode cleared',
              false,
            )
            .having(
              (NodeManagementState s) => s.pendingChainIdMismatch?.nodeChainId,
              'probed chain ID',
              73404,
            ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'confirming on proceed',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.confirmedNode,
              'confirmedNode',
              customNode,
            )
            .having(
              (NodeManagementState s) => s.connectedNodeChainId,
              'connectedNodeChainId',
              73404,
            )
            .having(
              (NodeManagementState s) => s.nodeConfirmedNonce,
              'nonce',
              1,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'fails unreachable remote probe without mutating active connection',
      setUp: () {
        nodes = <String>[kEmbeddedNode, customNode];
        when(
          () => repository.probeNodeChainId(customNode),
        ).thenAnswer((_) async => const NodeChainProbeResult.unreachable());
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(const NodeManagementNodeSelected(node: customNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verify(() => repository.probeNodeChainId(customNode)).called(1);
        verifyNever(() => repository.connectToNode(any()));
        verifyNever(() => repository.disconnectFromNode());
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verify(
          () => repository.reportError(any(), 'Connection failed'),
        ).called(1);
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.selectedNode,
          'selectedNode',
          customNode,
        ),
        isA<NodeManagementState>().having(
          (NodeManagementState s) => s.isConfirmingNode,
          'isConfirmingNode',
          true,
        ),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.isConfirmingNode,
              'isConfirmingNode',
              false,
            )
            .having(
              (NodeManagementState s) => s.selectedNode,
              'reverted selectedNode',
              kEmbeddedNode,
            )
            .having(
              (NodeManagementState s) => s.isDisconnected,
              'still connected',
              false,
            ),
      ],
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'stops tentatively started embedded node when cancelling chain ID '
      'mismatch from a remote node',
      setUp: () {
        nodes = <String>[kEmbeddedNode, customNode];
        currentNode = customNode;
        clientChainId = 73404;
        kNodeChainId = 73404;
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls += 1;
          return frontierCalls == 1 ? 1 : 73404;
        });
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) async {
        bloc
          ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
          ),
        );
      },
      verify: (_) {
        verifyInOrder(<Object? Function()>[
          () => repository.connectToNode(kEmbeddedNode),
          () => repository.disconnectFromNode(),
          () => repository.stopEmbeddedNode(),
          () => repository.connectToNode(customNode),
        ]);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        expect(kNodeChainId, 73404);
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'stops tentatively started embedded node on pre-commit failure when '
      'switching from a remote node',
      setUp: () {
        nodes = <String>[kEmbeddedNode, customNode];
        currentNode = customNode;
        int frontierCalls = 0;
        when(() => repository.getFrontierChainId()).thenAnswer((_) async {
          frontierCalls += 1;
          if (frontierCalls == 1) {
            throw StateError('frontier rpc error');
          }
          return 1;
        });
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verifyInOrder(<Object? Function()>[
          () => repository.connectToNode(kEmbeddedNode),
          () => repository.disconnectFromNode(),
          () => repository.stopEmbeddedNode(),
          () => repository.connectToNode(customNode),
        ]);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
      },
    );

    blocTest<NodeManagementBloc, NodeManagementState>(
      'never rolls back committed remote switch if post-commit '
      'stopEmbeddedNode throws',
      setUp: () {
        nodes = <String>[kEmbeddedNode, customNode];
        when(
          () => repository.stopEmbeddedNode(),
        ).thenThrow(StateError('stop failed'));
      },
      build: buildBloc,
      act: (NodeManagementBloc bloc) {
        bloc
          ..add(const NodeManagementNodeSelected(node: customNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
      },
      verify: (_) {
        verify(
          () => repository.saveSelectedNode(customNode, verifiedChainId: 1),
        ).called(1);
        verify(() => repository.stopEmbeddedNode()).called(1);
        verifyNever(() => repository.connectToNode(kEmbeddedNode));
      },
      expect: () => <Matcher>[
        isA<NodeManagementState>(),
        isA<NodeManagementState>(),
        isA<NodeManagementState>()
            .having(
              (NodeManagementState s) => s.confirmedNode,
              'confirmedNode',
              customNode,
            )
            .having(
              (NodeManagementState s) => s.nodeConfirmedNonce,
              'nonce',
              1,
            ),
      ],
    );

    test(
      'NodeManagementChainIdLoaded preserves existing verified chain ID when '
      'getNodeChainId returns null or throws, and still accepts live chain 1',
      () async {
        kNodeChainId = 73404;
        when(() => repository.getNodeChainId()).thenAnswer((_) async => null);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(const NodeManagementChainIdLoaded());
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.connectedNodeChainId, 73404);
        expect(kNodeChainId, 73404);

        when(
          () => repository.getNodeChainId(),
        ).thenThrow(StateError('rpc error'));
        bloc.add(const NodeManagementChainIdLoaded());
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.connectedNodeChainId, 73404);
        expect(kNodeChainId, 73404);

        // Live chain ID 1 returned cleanly IS accepted and published.
        when(() => repository.getNodeChainId()).thenAnswer((_) async => 1);
        bloc.add(const NodeManagementChainIdLoaded());
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.connectedNodeChainId,
              'live chain 1 accepted',
              1,
            ),
          ),
        );
        expect(kNodeChainId, 1);
      },
    );

    test('discards stale NodeManagementChainIdLoaded result if a node switch '
        'commits while the RPC is in flight', () async {
      nodes = <String>[kEmbeddedNode, customNode];
      clientChainId = 73404;
      kNodeChainId = 1;
      final Completer<int?> staleLoad = Completer<int?>();
      when(
        () => repository.getNodeChainId(),
      ).thenAnswer((_) => staleLoad.future);
      when(
        () => repository.probeNodeChainId(customNode),
      ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));
      when(
        () => repository.getFrontierChainId(),
      ).thenAnswer((_) async => 73404);

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      // Start slow initial chain-ID load on kEmbeddedNode.
      bloc.add(const NodeManagementChainIdLoaded());
      await Future<void>.delayed(Duration.zero);

      // Switch to customNode on chain 73404 while stale load is pending.
      bloc
        ..add(const NodeManagementNodeSelected(node: customNode))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>()
              .having(
                (NodeManagementState s) => s.confirmedNode,
                'switched node',
                customNode,
              )
              .having(
                (NodeManagementState s) => s.connectedNodeChainId,
                'new chain 73404',
                73404,
              ),
        ),
      );

      // Stale load from old node finally returns 1 -> must be discarded!
      staleLoad.complete(1);
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.connectedNodeChainId, 73404);
      expect(kNodeChainId, 73404);
    });

    test(
      're-dials target node on Proceed if live socket is no longer connected '
      'to prompt.node while the mismatch dialog was open',
      () async {
        when(() => repository.getFrontierChainId()).thenAnswer((_) async => 2);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) =>
                  s.pendingChainIdMismatch?.connectedToTarget,
              'connected-first mismatch prompt',
              true,
            ),
          ),
        );

        // Simulate socket dropping and reconnecting to previousNode while the
        // dialog was open.
        connectedNodeOverride = kEmbeddedNode;

        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: true,
            connectionFailedTitle: 'Connection failed',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.confirmedNode,
              'committed target after redial',
              kLocalhostDefaultNodeUrl,
            ),
          ),
        );

        // Target node had to be dialed twice: initial confirm + Proceed redial.
        verify(
          () => repository.connectToNode(kLocalhostDefaultNodeUrl),
        ).called(2);
      },
    );

    test(
      'reconnects previousNode on Cancel of probe-first mismatch if the live '
      'connection to previousNode dropped while the dialog was open',
      () async {
        nodes = <String>[kEmbeddedNode, customNode];
        when(
          () => repository.probeNodeChainId(customNode),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));
        when(
          () => repository.connectToNode(kEmbeddedNode),
        ).thenAnswer((_) async => false);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(const NodeManagementNodeSelected(node: customNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Failed',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) =>
                  s.pendingChainIdMismatch?.connectedToTarget,
              'probe-first mismatch prompt',
              false,
            ),
          ),
        );

        // Simulate previousNode socket dropping while dialog was open.
        disconnectedOverride = true;

        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Connection failed',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.isDisconnected,
                  'marked disconnected on failed reconnect',
                  true,
                )
                .having(
                  (NodeManagementState s) =>
                      s.pendingChainIdMismatch?.reconnectFailed,
                  'retains prompt with reconnectFailed',
                  true,
                ),
          ),
        );
        verify(() => repository.connectToNode(kEmbeddedNode)).called(1);
      },
    );

    test(
      'restores previousNode when probe succeeds but live dial to target fails '
      '(and marks disconnected if restoring previousNode also fails)',
      () async {
        nodes = <String>[kEmbeddedNode, customNode];
        when(
          () => repository.probeNodeChainId(customNode),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(1));
        when(
          () => repository.connectToNode(customNode),
        ).thenAnswer((_) async => false);
        when(() => repository.getFrontierChainId()).thenAnswer((_) async => 1);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Case 1: live dial to customNode returns false, restoring previousNode
        // succeeds -> stays connected to kEmbeddedNode.
        bloc
          ..add(const NodeManagementNodeSelected(node: customNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.isConfirmingNode,
                  'confirming cleared',
                  false,
                )
                .having(
                  (NodeManagementState s) => s.selectedNode,
                  'reverted to previous',
                  kEmbeddedNode,
                )
                .having(
                  (NodeManagementState s) => s.isDisconnected,
                  'restored cleanly',
                  false,
                ),
          ),
        );
        verifyInOrder(<Object? Function()>[
          () => repository.probeNodeChainId(customNode),
          () => repository.connectToNode(customNode),
          () => repository.disconnectFromNode(),
          () => repository.connectToNode(kEmbeddedNode),
        ]);

        // Case 2: live dial fails AND restoring previousNode fails -> marks
        // isDisconnected: true instead of silently claiming A is connected.
        when(
          () => repository.connectToNode(kEmbeddedNode),
        ).thenAnswer((_) async => false);

        bloc
          ..add(const NodeManagementNodeSelected(node: customNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.isDisconnected,
                  'marked disconnected when restore fails',
                  true,
                )
                .having(
                  (NodeManagementState s) => s.selectedNode,
                  'reverted to previous',
                  kEmbeddedNode,
                ),
          ),
        );
      },
    );

    test('waits for in-flight embedded node stop before probing or connecting '
        'when immediately switching back to kEmbeddedNode', () async {
      nodes = <String>[kEmbeddedNode, customNode];
      final Completer<void> embeddedStopCompleter = Completer<void>();
      final List<String> order = <String>[];

      when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {
        order.add('stop_start');
        await embeddedStopCompleter.future;
        order.add('stop_done');
      });
      when(() => repository.probeNodeChainId(any())).thenAnswer((
        Invocation inv,
      ) async {
        order.add('probe:${inv.positionalArguments.first}');
        return const NodeChainProbeResult.unsupported();
      });
      when(() => repository.connectToNode(any())).thenAnswer((
        Invocation inv,
      ) async {
        final String node = inv.positionalArguments.first as String;
        order.add('connect:$node');
        connectedNodeOverride = node;
        return true;
      });

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      // Switch from embedded -> remote: commits remote, starts async
      // stopEmbeddedNode().
      bloc
        ..add(const NodeManagementNodeSelected(node: customNode))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>().having(
            (NodeManagementState s) => s.confirmedNode,
            'switched to remote',
            customNode,
          ),
        ),
      );
      expect(order, contains('stop_start'));

      // Immediately switch back to kEmbeddedNode while stopEmbeddedNode is
      // still finishing: must NOT probe or connect to kEmbeddedNode yet!
      bloc
        ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await Future<void>.delayed(Duration.zero);

      expect(order, isNot(contains('probe:$kEmbeddedNode')));
      expect(order, isNot(contains('connect:$kEmbeddedNode')));

      // Once embedded stop finishes, switch-back proceeds and commits.
      embeddedStopCompleter.complete();
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>().having(
            (NodeManagementState s) => s.confirmedNode,
            'switched back to embedded',
            kEmbeddedNode,
          ),
        ),
      );
      expect(
        order.indexOf('stop_done'),
        lessThan(order.indexOf('connect:$kEmbeddedNode')),
      );
    });

    test(
      'NodeManagementConnectedChainIdSynced updates state without RPC and is '
      'ignored while confirming a node switch',
      () async {
        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(const NodeManagementConnectedChainIdSynced(chainId: 73404));
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.connectedNodeChainId,
              'synced chain ID',
              73404,
            ),
          ),
        );
        verifyNever(() => repository.getNodeChainId());
      },
    );

    test(
      'leaves healthy previous remote socket untouched when embedded stop-wait '
      'times out during confirm or mismatch proceed',
      () async {
        nodes = <String>[kEmbeddedNode, customNode];
        currentNode = customNode;
        when(
          () => repository.waitForPendingEmbeddedStop(),
        ).thenAnswer((_) async => false);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Case 1: _onConfirmNodeRequested targeting kEmbeddedNode times out
        // waiting for the previous embedded stop before tearing down
        // customNode.
        bloc
          ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Embedded node still stopping',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.isConfirmingNode,
                  'confirming cleared',
                  false,
                )
                .having(
                  (NodeManagementState s) => s.selectedNode,
                  'reverted to customNode',
                  customNode,
                )
                .having(
                  (NodeManagementState s) => s.confirmedNode,
                  'confirmed remains customNode',
                  customNode,
                )
                .having(
                  (NodeManagementState s) => s.isDisconnected,
                  'remains connected',
                  false,
                ),
          ),
        );

        verify(() => repository.waitForPendingEmbeddedStop()).called(1);
        verifyNever(() => repository.probeNodeChainId(any()));
        verifyNever(() => repository.connectToNode(any()));
        verifyNever(() => repository.disconnectFromNode());
        verifyNever(() => repository.stopEmbeddedNode());
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verify(
          () => repository.reportError(any(), 'Connection failed'),
        ).called(1);

        // Case 2: _onChainIdMismatchResolved(proceed: true) targeting
        // kEmbeddedNode times out waiting for an embedded stop before teardown.
        clearInteractions(repository);
        when(
          () => repository.waitForPendingEmbeddedStop(),
        ).thenAnswer((_) async => true);
        when(
          () => repository.probeNodeChainId(kEmbeddedNode),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));

        bloc
          ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Embedded node still stopping',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>().having(
              (NodeManagementState s) => s.pendingChainIdMismatch?.node,
              'probe mismatch prompt for embedded node',
              kEmbeddedNode,
            ),
          ),
        );

        // Now embedded stop wait times out when the user clicks Proceed.
        when(
          () => repository.waitForPendingEmbeddedStop(),
        ).thenAnswer((_) async => false);

        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: true,
            connectionFailedTitle: 'Connection failed',
            connectionUnavailableMessage: 'Embedded node still stopping',
          ),
        );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.isConfirmingNode,
                  'confirming cleared',
                  false,
                )
                .having(
                  (NodeManagementState s) => s.pendingChainIdMismatch,
                  'mismatch cleared',
                  isNull,
                )
                .having(
                  (NodeManagementState s) => s.selectedNode,
                  'reverted to customNode',
                  customNode,
                )
                .having(
                  (NodeManagementState s) => s.confirmedNode,
                  'confirmed remains customNode',
                  customNode,
                )
                .having(
                  (NodeManagementState s) => s.isDisconnected,
                  'healthy previous socket untouched',
                  false,
                ),
          ),
        );

        verifyNever(() => repository.connectToNode(any()));
        verifyNever(() => repository.disconnectFromNode());
        verifyNever(() => repository.stopEmbeddedNode());
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verify(
          () => repository.reportError(any(), 'Connection failed'),
        ).called(1);
      },
    );
  });

  group('DefaultNodeManagementRepository.connectToNode embedded safety', () {
    late Zenon? originalZenon;
    late bool originalEmbeddedNodeRunning;
    late int? originalEmbeddedNodeChainId;
    late Directory tempRoot;

    setUp(() async {
      originalZenon = zenon;
      originalEmbeddedNodeRunning = kEmbeddedNodeRunning;
      originalEmbeddedNodeChainId = kEmbeddedNodeChainId;
      kEmbeddedNodeRunning = false;
      kEmbeddedNodeChainId = null;
      tempRoot = await Directory.systemTemp.createTemp(
        'syrius_repo_embedded_safety_',
      );
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() async {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      zenon = originalZenon;
      kEmbeddedNodeRunning = originalEmbeddedNodeRunning;
      kEmbeddedNodeChainId = originalEmbeddedNodeChainId;
      if (tempRoot.existsSync()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('stops tentatively started embedded isolate if second dial throws or '
        'returns false, and keeps it running on success', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(mockWs.status).thenReturn(WebsocketStatus.stopped);
      when(mockWs.stop).thenReturn(null);
      zenon = mockZenon;

      // Case 1: post-spawn dial throws -> must stop newly spawned isolate and
      // rethrow the original error.
      int spawnCalls = 0;
      int closeCalls = 0;
      when(
        () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
      ).thenAnswer((_) async => throw StateError('handshake boom'));

      final DefaultNodeManagementRepository throwingRepo =
          DefaultNodeManagementRepository(
            capabilities: const RuntimePlatformCapabilities.macOS(),
            embeddedRootDir: tempRoot,
            probeNodeChainIdentifier: (_) async =>
                const NodeChainProbeResult.unreachable(),
            embeddedConnectionDelay: Duration.zero,
            spawnEmbeddedNode: () async => spawnCalls += 1,
            closeEmbeddedNode: () async {
              closeCalls += 1;
              kEmbeddedNodeRunning = false;
              kEmbeddedNodeChainId = null;
            },
          );

      await expectLater(
        () => throwingRepo.connectToNode(kEmbeddedNode),
        throwsStateError,
      );
      expect(spawnCalls, 1);
      expect(closeCalls, 1);
      expect(kEmbeddedNodeRunning, isFalse);

      // Case 2: post-spawn dial returns true -> keeps spawned isolate running.
      spawnCalls = 0;
      closeCalls = 0;
      when(
        () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
      ).thenAnswer((_) async => true);

      final bool ok = await throwingRepo.connectToNode(kEmbeddedNode);
      expect(ok, isTrue);
      expect(spawnCalls, 1);
      expect(closeCalls, 0);
      expect(kEmbeddedNodeRunning, isTrue);
    });

    test('connectToNode(kEmbeddedNode) waits for pending embedded stop before '
        'dialing and returns false if stop times out', () async {
      final _MockZenon mockZenon = _MockZenon();
      final _MockWsClient mockWs = _MockWsClient();
      when(() => mockZenon.wsClient).thenReturn(mockWs);
      when(mockWs.status).thenReturn(WebsocketStatus.stopped);
      when(mockWs.stop).thenReturn(null);
      when(
        () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
      ).thenAnswer((_) async => true);
      zenon = mockZenon;

      final StreamController<dynamic> stoppedController =
          StreamController<dynamic>.broadcast();
      addTearDown(stoppedController.close);

      // Trigger a timed-out stop so a pending embedded stop remains active.
      kEmbeddedNodeRunning = true;
      await NodeUtils.closeEmbeddedNode(
        capabilities: const RuntimePlatformCapabilities.macOS(),
        wakelock: fakeWakelock(),
        embeddedStoppedStream: stoppedController.stream,
        stopNode: () => true,
        stopTimeout: const Duration(milliseconds: 15),
      );
      expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);

      final DefaultNodeManagementRepository repo =
          DefaultNodeManagementRepository(
            capabilities: const RuntimePlatformCapabilities.macOS(),
            embeddedRootDir: tempRoot,
            probeNodeChainIdentifier: (_) async =>
                const NodeChainProbeResult.probed(1),
            embeddedConnectionDelay: Duration.zero,
            embeddedStopWaitTimeout: const Duration(milliseconds: 20),
          );

      // Probe must return unsupported rather than probing the dying isolate.
      expect(
        await repo.probeNodeChainId(kEmbeddedNode),
        const NodeChainProbeResult.unsupported(),
      );

      // connectToNode returns false without dialing while isolate is still
      // stopping.
      expect(await repo.connectToNode(kEmbeddedNode), isFalse);
      verifyNever(() => mockWs.initialize(any(), retry: false));

      // Once the isolate exit arrives, connectToNode proceeds cleanly.
      stoppedController.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(await repo.connectToNode(kEmbeddedNode), isTrue);
      verify(
        () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
      ).called(1);
    });

    test(
      'NodeManagementBloc with DefaultNodeManagementRepository leaves healthy '
      'remote WebSocket untouched when embedded stop-wait times out',
      () async {
        const String remoteNode = 'wss://remote.example:35998';
        final String? savedCurrentNode = kCurrentNode;
        final int? savedNodeChainId = kNodeChainId;
        addTearDown(() {
          kCurrentNode = savedCurrentNode;
          kNodeChainId = savedNodeChainId;
          NodeUtils.notifyNodeStateChanged();
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(mockWs.status).thenReturn(WebsocketStatus.running);
        when(mockWs.isClosed).thenReturn(false);
        when(() => mockWs.url).thenReturn(remoteNode);
        when(mockWs.stop).thenReturn(null);
        when(
          () => mockWs.initialize(any(), retry: false),
        ).thenAnswer((_) async => true);
        zenon = mockZenon;

        final MockSharedPrefsService prefs = MockSharedPrefsService();
        when(
          () => prefs.get(kChainIdKey, defaultValue: kChainIdDefaultValue),
        ).thenReturn(1);
        when(
          () => prefs.get(
            kAutoReceiveKey,
            defaultValue: kAutoReceiveDefaultValue,
          ),
        ).thenReturn(true);

        NodeUtils.setCurrentNodeAndChainId(remoteNode, connectedNodeChainId: 1);

        final StreamController<dynamic> stoppedController =
            StreamController<dynamic>.broadcast();
        addTearDown(stoppedController.close);

        // Put embedded node into a timed-out pending stop state.
        kEmbeddedNodeRunning = true;
        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () => true,
          stopTimeout: const Duration(milliseconds: 15),
        );
        expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);

        final DefaultNodeManagementRepository repo =
            DefaultNodeManagementRepository(
              prefsService: prefs,
              capabilities: const RuntimePlatformCapabilities.macOS(),
              embeddedConnectionDelay: Duration.zero,
              embeddedStopWaitTimeout: const Duration(milliseconds: 20),
            );
        final NodeManagementBloc bloc = NodeManagementBloc(
          repository: repo,
          checkChainIdMismatch: true,
          resetHtlcBlockHeightOnChange: false,
          shuffleCommunityNodes: false,
        );
        addTearDown(bloc.close);

        bloc
          ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Embedded node still stopping',
              connectionFailedTitle: 'Connection failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<NodeManagementState>()
                .having(
                  (NodeManagementState s) => s.isConfirmingNode,
                  'confirming cleared',
                  false,
                )
                .having(
                  (NodeManagementState s) => s.selectedNode,
                  'reverted to remoteNode',
                  remoteNode,
                )
                .having(
                  (NodeManagementState s) => s.confirmedNode,
                  'confirmed remains remoteNode',
                  remoteNode,
                )
                .having(
                  (NodeManagementState s) => s.isDisconnected,
                  'stays connected',
                  false,
                ),
          ),
        );

        // The healthy remote WebSocket must never be stopped or redialed.
        verifyNever(mockWs.stop);
        verifyNever(() => mockWs.initialize(any(), retry: false));
      },
    );

    test('DefaultNodeManagementRepository.saveSelectedNode publishes node and '
        'verified chain ID atomically without emitting a mixed (newNode, '
        'oldChainId) snapshot', () async {
      const String nodeA = 'wss://node-a.example:35998';
      const String nodeB = 'wss://node-b.example:35998';
      const String nodeC = 'wss://node-c.example:35998';
      final String? savedCurrentNode = kCurrentNode;
      final int? savedNodeChainId = kNodeChainId;
      addTearDown(() {
        kCurrentNode = savedCurrentNode;
        kNodeChainId = savedNodeChainId;
        NodeUtils.notifyNodeStateChanged();
      });

      zenon = null;
      final MockSharedPrefsService prefs = MockSharedPrefsService();
      when(() => prefs.put(kSelectedNodeKey, any())).thenAnswer((_) async {});

      final DefaultNodeManagementRepository repo =
          DefaultNodeManagementRepository(prefsService: prefs);

      NodeUtils.setCurrentNodeAndChainId(nodeA, connectedNodeChainId: 1);

      final List<NodeConnectionSnapshot> snapshots = <NodeConnectionSnapshot>[];
      void listener() {
        snapshots.add(NodeUtils.connectionStateListenable.value);
      }

      NodeUtils.connectionStateListenable.addListener(listener);
      addTearDown(
        () => NodeUtils.connectionStateListenable.removeListener(listener),
      );

      // Verified switch from nodeA (chain 1) -> nodeB (chain 73404).
      await repo.saveSelectedNode(nodeB, verifiedChainId: 73404);
      expect(snapshots.length, 1);
      expect(snapshots.single.currentNode, nodeB);
      expect(snapshots.single.connectedNodeChainId, 73404);

      // Unverified switch from nodeB (chain 73404) -> nodeC (unknown chain):
      // must publish (nodeC, null) rather than carrying over 73404.
      await repo.saveSelectedNode(nodeC);
      expect(snapshots.length, 2);
      expect(snapshots.last.currentNode, nodeC);
      expect(snapshots.last.connectedNodeChainId, isNull);
      expect(
        snapshots.where(
          (NodeConnectionSnapshot s) =>
              (s.currentNode == nodeB && s.connectedNodeChainId == 1) ||
              (s.currentNode == nodeC && s.connectedNodeChainId == 73404),
        ),
        isEmpty,
      );
    });

    test('NodeManagementBloc._finalizeNodeSwitch publishes switched node and '
        'verified chain ID atomically in a single connectionStateListenable '
        'notification', () async {
      const String nodeA = 'wss://node-a.example:35998';
      const String nodeB = 'wss://node-b.example:35998';
      final String? savedCurrentNode = kCurrentNode;
      final int? savedNodeChainId = kNodeChainId;
      addTearDown(() {
        kCurrentNode = savedCurrentNode;
        kNodeChainId = savedNodeChainId;
        NodeUtils.notifyNodeStateChanged();
      });

      zenon = null;
      final MockSharedPrefsService prefs = MockSharedPrefsService();
      when(() => prefs.put(kSelectedNodeKey, any())).thenAnswer((_) async {});
      when(
        () => prefs.get(kChainIdKey, defaultValue: kChainIdDefaultValue),
      ).thenReturn(73404);
      when(
        () =>
            prefs.get(kAutoReceiveKey, defaultValue: kAutoReceiveDefaultValue),
      ).thenReturn(true);

      final DefaultNodeManagementRepository defaultRepo =
          DefaultNodeManagementRepository(prefsService: prefs);
      final MockNodeManagementRepository repo = MockNodeManagementRepository();
      String activeNode = nodeA;
      when(repo.shuffleCommunityNodes).thenReturn(null);
      when(repo.getAvailableNodes).thenReturn(<String>[nodeA, nodeB]);
      when(
        () => repo.getCurrentNode(fallback: any(named: 'fallback')),
      ).thenAnswer((_) => activeNode);
      when(repo.getClientChainId).thenReturn(73404);
      when(repo.getAutoReceive).thenReturn(true);
      when(
        () => repo.probeNodeChainId(nodeB),
      ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));
      when(() => repo.connectToNode(nodeB)).thenAnswer((_) async => true);
      when(repo.getFrontierChainId).thenAnswer((_) async => 73404);
      when(repo.waitForPendingEmbeddedStop).thenAnswer((_) async => true);
      when(repo.stopEmbeddedNode).thenAnswer((_) async {});
      when(() => repo.addNotification(any())).thenAnswer((_) async {});
      when(() => repo.reportError(any(), any())).thenAnswer((_) async {});
      when(
        () => repo.saveSelectedNode(
          any(),
          verifiedChainId: any(named: 'verifiedChainId'),
        ),
      ).thenAnswer((Invocation inv) async {
        final String node = inv.positionalArguments.first as String;
        final int? chainId = inv.namedArguments[#verifiedChainId] as int?;
        activeNode = node;
        await defaultRepo.saveSelectedNode(node, verifiedChainId: chainId);
      });

      NodeUtils.setCurrentNodeAndChainId(nodeA, connectedNodeChainId: 1);

      final List<NodeConnectionSnapshot> snapshots = <NodeConnectionSnapshot>[];
      void listener() {
        snapshots.add(NodeUtils.connectionStateListenable.value);
      }

      NodeUtils.connectionStateListenable.addListener(listener);
      addTearDown(
        () => NodeUtils.connectionStateListenable.removeListener(listener),
      );

      final NodeManagementBloc bloc = NodeManagementBloc(
        repository: repo,
        checkChainIdMismatch: true,
        resetHtlcBlockHeightOnChange: false,
        shuffleCommunityNodes: false,
      );
      addTearDown(bloc.close);

      bloc
        ..add(const NodeManagementNodeSelected(node: nodeB))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Failed',
            connectionFailedTitle: 'Connection failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>()
              .having(
                (NodeManagementState s) => s.confirmedNode,
                'confirmedNode',
                nodeB,
              )
              .having(
                (NodeManagementState s) => s.connectedNodeChainId,
                'connectedNodeChainId',
                73404,
              ),
        ),
      );

      expect(snapshots.length, 1);
      expect(snapshots.single.currentNode, nodeB);
      expect(snapshots.single.connectedNodeChainId, 73404);
    });
  });

  group('DefaultNodeManagementRepository.probeNodeChainId', () {
    test('probes remote WebSocket frontier chainIdentifier without touching '
        'global zenon client', () async {
      final HttpServer server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest request) async {
        final WebSocket socket = await WebSocketTransformer.upgrade(request);
        socket.listen((dynamic raw) {
          final Map<String, dynamic> decoded =
              json.decode(raw.toString()) as Map<String, dynamic>;
          expect(decoded['method'], 'ledger.getFrontierMomentum');
          socket.add(
            json.encode(<String, Object>{
              'jsonrpc': '2.0',
              'id': decoded['id'] as Object,
              'result': <String, Object>{'chainIdentifier': 73404},
            }),
          );
        });
      });

      final DefaultNodeManagementRepository repository =
          DefaultNodeManagementRepository();
      final String url = 'ws://127.0.0.1:${server.port}';
      final NodeChainProbeResult result = await repository.probeNodeChainId(
        url,
      );
      expect(result, const NodeChainProbeResult.probed(73404));
    });

    test('returns unreachable for closed remote port', () async {
      final HttpServer server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final int closedPort = server.port;
      await server.close(force: true);

      final DefaultNodeManagementRepository repository =
          DefaultNodeManagementRepository();
      final NodeChainProbeResult result = await repository.probeNodeChainId(
        'ws://127.0.0.1:$closedPort',
      );
      expect(result, const NodeChainProbeResult.unreachable());
    });
  });

  group('DefaultNodeManagementRepository.saveClientChainId', () {
    late int previousSdkChainId;

    setUp(() {
      previousSdkChainId = getChainIdentifier();
      setChainIdentifier();
    });

    tearDown(() {
      setChainIdentifier(chainIdentifier: previousSdkChainId);
    });

    test(
      'leaves SDK chain identifier unchanged when prefs.put throws',
      () async {
        final MockSharedPrefsService prefs = MockSharedPrefsService();
        when(
          () => prefs.put(kChainIdKey, 2),
        ).thenThrow(StateError('disk full'));

        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository(prefsService: prefs);

        await expectLater(
          () => repository.saveClientChainId(2),
          throwsStateError,
        );
        expect(getChainIdentifier(), 1);
      },
    );

    test('updates SDK chain identifier after prefs.put succeeds', () async {
      final MockSharedPrefsService prefs = MockSharedPrefsService();
      when(() => prefs.put(kChainIdKey, 2)).thenAnswer((_) async {});

      final DefaultNodeManagementRepository repository =
          DefaultNodeManagementRepository(prefsService: prefs);

      await repository.saveClientChainId(2);
      verify(() => prefs.put(kChainIdKey, 2)).called(1);
      expect(getChainIdentifier(), 2);
    });
  });

  group('DefaultNodeManagementRepository.clearAutoReceivePool', () {
    test(
      'delegates to AutoReceiveTxWorker.clearPool and emits pendingCount 0',
      () async {
        final AutoReceiveTxWorker worker = AutoReceiveTxWorker(
          isAutoReceiveEnabled: () => true,
          isHtlcAutoUnlocking: () => false,
          onRefreshPendingTransactions: () {},
          onTransactionReceived: () {},
          onNotification: (_) {},
        );
        final bool hadPrevious = sl.isRegistered<AutoReceiveTxWorker>();
        final AutoReceiveTxWorker? previous = hadPrevious
            ? sl<AutoReceiveTxWorker>()
            : null;
        if (hadPrevious) {
          sl.unregister<AutoReceiveTxWorker>();
        }
        sl.registerSingleton<AutoReceiveTxWorker>(worker);
        addTearDown(() async {
          if (sl.isRegistered<AutoReceiveTxWorker>()) {
            sl.unregister<AutoReceiveTxWorker>();
          }
          if (previous != null) {
            sl.registerSingleton<AutoReceiveTxWorker>(previous);
          }
          await worker.close();
        });

        worker.enqueueForTesting(Hash.digest(<int>[4, 5, 6]));
        expect(worker.state.pendingCount, 1);

        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository();

        final Future<void> stateCleared = expectLater(
          worker.stream,
          emits(const AutoReceiveTxState()),
        );

        repository.clearAutoReceivePool();
        await stateCleared;

        expect(worker.pool, isEmpty);
        expect(worker.state.pendingCount, 0);
      },
    );
  });

  group('Default nodes and localhost migration', () {
    late List<String> savedDefaultNodes;
    late List<String> savedCommunityNodes;
    late List<String> savedDbNodes;
    late String? savedCurrentNode;

    setUp(() {
      savedDefaultNodes = List<String>.of(kDefaultNodes);
      savedCommunityNodes = List<String>.of(kDefaultCommunityNodes);
      savedDbNodes = List<String>.of(kDbNodes);
      savedCurrentNode = kCurrentNode;
    });

    tearDown(() {
      kDefaultNodes = savedDefaultNodes;
      kDefaultCommunityNodes = savedCommunityNodes;
      kDbNodes = savedDbNodes;
      kCurrentNode = savedCurrentNode;
    });

    test('kDefaultNodes contains only kEmbeddedNode by default and allows '
        'adding external ws://127.0.0.1:35998 as a custom node', () async {
      kDefaultCommunityNodes = <String>[];
      kDbNodes = <String>[];

      final DefaultNodeManagementRepository repository =
          DefaultNodeManagementRepository();
      expect(kDefaultNodes, <String>[kEmbeddedNode]);
      expect(repository.getAvailableNodes(), <String>[
        kEmbeddedNode,
        ...kDefaultPublicCommunityNodes,
      ]);
      expect(repository.isDefaultNode(kEmbeddedNode), isTrue);
      expect(repository.isDefaultNode(kLocalhostDefaultNodeUrl), isFalse);
      expect(InputValidators.node(kLocalhostDefaultNodeUrl), isNull);

      // Adding kLocalhostDefaultNodeUrl via NodeManagementBloc succeeds
      // rather than colliding with kEmbeddedNode.
      final MockNodeManagementRepository mockRepo =
          MockNodeManagementRepository();
      final List<String> available = <String>[kEmbeddedNode];
      when(mockRepo.shuffleCommunityNodes).thenReturn(null);
      when(
        mockRepo.getAvailableNodes,
      ).thenAnswer((_) => List<String>.of(available));
      when(
        () => mockRepo.getCurrentNode(fallback: any(named: 'fallback')),
      ).thenReturn(kEmbeddedNode);
      when(mockRepo.getClientChainId).thenReturn(1);
      when(mockRepo.getAutoReceive).thenReturn(true);
      when(() => mockRepo.addCustomNode(any())).thenAnswer((
        Invocation inv,
      ) async {
        available.add(inv.positionalArguments.first as String);
      });
      when(() => mockRepo.addNotification(any())).thenAnswer((_) async {});
      when(() => mockRepo.reportError(any(), any())).thenAnswer((_) async {});

      final NodeManagementBloc bloc = NodeManagementBloc(
        repository: mockRepo,
        checkChainIdMismatch: true,
        resetHtlcBlockHeightOnChange: false,
        shuffleCommunityNodes: false,
      );
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementAddNodeRequested(
          node: kLocalhostDefaultNodeUrl,
          duplicateTitle: 'dup',
          duplicateDetails: 'dup',
          successTitle: 'added',
          successDetails: 'added',
          errorTitle: 'err',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.nodes, <String>[
        kEmbeddedNode,
        kLocalhostDefaultNodeUrl,
      ]);
      expect(bloc.state.nodeAddedNonce, 1);
      verifyNever(() => mockRepo.reportError(any(), any()));
    });

    test('NodeUtils.loadDbNodes preserves legacy selected localhost node '
        'without polluting kDefaultNodes with community nodes', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'syrius_node_default_migration_',
      );
      Hive.init(tempDir.path);
      addTearDown(() async {
        if (Hive.isBoxOpen(kNodesBox)) {
          await Hive.box<String>(kNodesBox).close();
        }
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      kDefaultNodes = <String>[kEmbeddedNode];
      kDefaultCommunityNodes = <String>['wss://my.hc1node.com:35998'];
      kCurrentNode = 'wss://my.hc1node.com:35998';
      await NodeUtils.loadDbNodes();
      expect(kDefaultNodes, <String>[kEmbeddedNode]);

      // Legacy user who previously selected ws://127.0.0.1:35998 directly
      // keeps it available without crashing or disappearing.
      kCurrentNode = kLocalhostDefaultNodeUrl;
      await NodeUtils.loadDbNodes();
      expect(kDefaultNodes, <String>[kEmbeddedNode, kLocalhostDefaultNodeUrl]);
    });
  });

  group('NodeManagementBloc per-chain embedded node, wipe/resync & restart', () {
    late MockNodeManagementRepository repository;
    late String currentNode;
    late int clientChainId;
    late bool embeddedRunning;
    late int frontierChainId;
    late Map<int, EmbeddedNodeChainStatus> chainStatuses;
    late int? previousGlobalNodeChainId;

    setUp(() {
      previousGlobalNodeChainId = kNodeChainId;
      kNodeChainId = 1;
      NodeUtils.resetWebSocketCallbackStateForTesting();
      repository = MockNodeManagementRepository();
      currentNode = kEmbeddedNode;
      clientChainId = 1;
      embeddedRunning = true;
      frontierChainId = 1;
      chainStatuses = <int, EmbeddedNodeChainStatus>{
        1: const EmbeddedNodeChainStatus(chainId: 1, dataPath: '/znn'),
        73404: EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          configError: EmbeddedNodeGenesisRequiredException(
            chainId: 73404,
            defaultGenesisPath: '/znn/chains/chain-73404/genesis.json',
          ),
        ),
      };

      when(() => repository.shuffleCommunityNodes()).thenReturn(null);
      when(
        () => repository.getAvailableNodes(),
      ).thenReturn(<String>[kEmbeddedNode, kLocalhostDefaultNodeUrl]);
      when(
        () => repository.getCurrentNode(fallback: any(named: 'fallback')),
      ).thenAnswer((_) => currentNode);
      when(
        () => repository.getClientChainId(),
      ).thenAnswer((_) => clientChainId);
      when(
        () => repository.getNodeChainId(),
      ).thenAnswer((_) async => frontierChainId);
      when(
        () => repository.getFrontierChainId(),
      ).thenAnswer((_) async => frontierChainId);
      when(() => repository.isWebSocketConnected()).thenReturn(true);
      when(() => repository.isConnectedToNode(any())).thenReturn(true);
      when(
        () => repository.probeNodeChainId(any()),
      ).thenAnswer((_) async => const NodeChainProbeResult.unsupported());
      when(() => repository.getAutoReceive()).thenReturn(true);
      when(
        () => repository.isEmbeddedNodeRunning(),
      ).thenAnswer((_) => embeddedRunning);
      when(() => repository.getEmbeddedNodeChainStatus(any())).thenAnswer((
        Invocation inv,
      ) {
        final int cid = inv.positionalArguments.first as int;
        return chainStatuses[cid] ??
            EmbeddedNodeChainStatus(
              chainId: cid,
              dataPath: cid == 1 ? '/znn' : '/znn/chains/chain-$cid',
            );
      });
      when(() => repository.disconnectFromNode()).thenReturn(null);
      when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {
        embeddedRunning = false;
      });
      when(
        () => repository.waitForPendingEmbeddedStop(),
      ).thenAnswer((_) async => true);
      when(
        () => repository.connectToNode(
          any(),
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
          allowChainMismatchReuse: any(named: 'allowChainMismatchReuse'),
          approvedMismatchChainId: any(named: 'approvedMismatchChainId'),
        ),
      ).thenAnswer((Invocation inv) async {
        if (inv.positionalArguments.first == kEmbeddedNode) {
          embeddedRunning = true;
        }
        return true;
      });
      when(
        () => repository.saveSelectedNode(
          any(),
          verifiedChainId: any(named: 'verifiedChainId'),
        ),
      ).thenAnswer((Invocation inv) async {
        currentNode = inv.positionalArguments.first as String;
      });
      final Map<int, int> wipeGenerations = <int, int>{};
      final Map<int, int> appliedWipeGenerations = <int, int>{};
      when(
        () => repository.resetLastCheckedHtlcBlockHeight(
          chainId: any(named: 'chainId'),
          wipeGeneration: any(named: 'wipeGeneration'),
        ),
      ).thenAnswer((Invocation inv) async {
        final int cid = inv.namedArguments[#chainId] as int;
        final int? gen = inv.namedArguments[#wipeGeneration] as int?;
        if (gen != null) {
          appliedWipeGenerations[cid] = gen;
        }
      });
      when(() => repository.stopHtlcSwapSync()).thenAnswer((_) async => false);
      when(() => repository.startHtlcSwapSync()).thenReturn(null);
      when(() => repository.getHtlcWipeGeneration(any())).thenAnswer(
        (Invocation inv) =>
            wipeGenerations[inv.positionalArguments.first as int] ?? 0,
      );
      when(
        () => repository.incrementHtlcWipeGeneration(
          chainId: any(named: 'chainId'),
        ),
      ).thenAnswer((Invocation inv) async {
        final int cid = inv.namedArguments[#chainId] as int;
        final int next = (wipeGenerations[cid] ?? 0) + 1;
        wipeGenerations[cid] = next;
        return next;
      });
      when(
        () => repository.isHtlcCheckpointResetPending(
          chainId: any(named: 'chainId'),
        ),
      ).thenAnswer((Invocation inv) async {
        final int cid = inv.namedArguments[#chainId] as int;
        final int requiredGen = wipeGenerations[cid] ?? 0;
        return requiredGen > 0 &&
            (appliedWipeGenerations[cid] ?? 0) < requiredGen;
      });
      when(
        () => repository.approveEmbeddedExternalConfig(
          expectedFingerprint: any(named: 'expectedFingerprint'),
        ),
      ).thenAnswer((_) async => true);
      when(
        () => repository.wipeEmbeddedNodeChainData(
          chainId: any(named: 'chainId'),
          disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => repository.saveEmbeddedNodeChainConfig(
          chainId: any(named: 'chainId'),
          config: any(named: 'config'),
        ),
      ).thenAnswer((Invocation inv) async {
        final int cid = inv.namedArguments[#chainId] as int;
        final EmbeddedNodeChainConfig cfg =
            inv.namedArguments[#config] as EmbeddedNodeChainConfig;
        chainStatuses[cid] = EmbeddedNodeChainStatus(
          chainId: cid,
          dataPath: cid == 1 ? '/znn' : '/znn/chains/chain-$cid',
          config: cfg,
          effectiveGenesisFilePath: cfg.genesisFilePath,
        );
      });
      when(() => repository.saveClientChainId(any())).thenAnswer((
        Invocation inv,
      ) async {
        clientChainId = inv.positionalArguments.first as int;
      });
      when(
        () => repository.notifyClientChainIdChanged(any()),
      ).thenAnswer((_) async {});
      when(() => repository.addNotification(any())).thenAnswer((_) async {});
      when(() => repository.reportError(any(), any())).thenAnswer((_) async {});
    });

    tearDown(() {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      kNodeChainId = previousGlobalNodeChainId;
    });

    NodeManagementBloc buildBloc() => NodeManagementBloc(
      repository: repository,
      checkChainIdMismatch: true,
      resetHtlcBlockHeightOnChange: true,
      shuffleCommunityNodes: false,
    );

    test(
      'wipe & resync stops embedded node, wipes active chain, resets HTLC '
      'height, restarts & reconnects, bumps nodeConfirmedNonce, and notifies',
      () async {
        final List<String> callOrder = <String>[];
        when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {
          callOrder.add('stop');
          embeddedRunning = false;
        });
        when(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: 1,
            disconnectActiveWebSocket: true,
          ),
        ).thenAnswer((_) async {
          callOrder.add('wipe');
        });
        when(
          () => repository.resetLastCheckedHtlcBlockHeight(
            chainId: 1,
            wipeGeneration: any(named: 'wipeGeneration'),
          ),
        ).thenAnswer((_) async {
          callOrder.add('resetHtlc');
        });
        when(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).thenAnswer((_) async {
          callOrder.add('connect');
          embeddedRunning = true;
          return true;
        });

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            wipedOnlySuccessTitle: 'Wiped only',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(callOrder, <String>['stop', 'wipe', 'resetHtlc', 'connect']);
        expect(bloc.state.isWipingEmbeddedNode, isFalse);
        expect(bloc.state.isDisconnected, isFalse);
        expect(bloc.state.nodeConfirmedNonce, 1);
        verify(
          () => repository.saveSelectedNode(kEmbeddedNode, verifiedChainId: 1),
        ).called(1);
        verify(() => repository.addNotification(any())).called(1);
        verifyNever(() => repository.reportError(any(), any()));
      },
    );

    test('wipe & resync serializes via operation guard and reports errors '
        'cleanly without leaving isWipingEmbeddedNode stuck', () async {
      final Completer<void> wipeCompleter = Completer<void>();
      int wipeCalls = 0;
      when(
        () => repository.wipeEmbeddedNodeChainData(
          chainId: 1,
          disconnectActiveWebSocket: true,
        ),
      ).thenAnswer((_) {
        wipeCalls += 1;
        return wipeCompleter.future;
      });

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc
        ..add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        )
        ..add(
          const NodeManagementRestartEmbeddedNodeRequested(
            successTitle: 'Restarted',
            successDetails: 'Restarted',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Restart failed',
          ),
        );
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.isWipingEmbeddedNode, isTrue);
      expect(wipeCalls, 1);

      wipeCompleter.completeError(const FileSystemException('locked'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isWipingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isTrue);
      verify(() => repository.reportError(any(), 'Wipe failed')).called(1);
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
    });

    test(
      'restart embedded node stops, reconnects, bumps nonce, and notifies',
      () async {
        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementRestartEmbeddedNodeRequested(
            successTitle: 'Restarted',
            successDetails: 'Chain 1',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Restart failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.isRestartingEmbeddedNode, isFalse);
        expect(bloc.state.isDisconnected, isFalse);
        expect(bloc.state.nodeConfirmedNonce, 1);
        verify(() => repository.stopEmbeddedNode()).called(1);
        verify(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).called(1);
        verify(() => repository.addNotification(any())).called(1);
      },
    );

    test('restart embedded node refuses to launch when custom chain genesis is '
        'missing', () async {
      clientChainId = 73404;
      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementRestartEmbeddedNodeRequested(
          successTitle: 'Restarted',
          successDetails: 'Chain 73404',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Restart failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isRestartingEmbeddedNode, isFalse);
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
      verify(
        () => repository.reportError(
          isA<EmbeddedNodeGenesisRequiredException>(),
          'Restart failed',
        ),
      ).called(1);
    });

    test(
      'switching Chain ID to custom chain without genesis stops embedded '
      'node, marks disconnected, and exposes missing-genesis error',
      () async {
        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.clientChainId, 73404);
        expect(bloc.state.embeddedNodeDataPath, '/znn/chains/chain-73404');
        expect(bloc.state.isDisconnected, isTrue);
        expect(
          bloc.state.embeddedNodeConfigError,
          isA<EmbeddedNodeGenesisRequiredException>(),
        );
        expect(bloc.state.nodeConfirmedNonce, 0);
        verify(() => repository.stopEmbeddedNode()).called(1);
        verifyNever(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );
        verify(
          () => repository.reportError(
            isA<EmbeddedNodeGenesisRequiredException>(),
            'Chain error',
          ),
        ).called(1);
      },
    );

    test(
      'switching Chain ID to custom chain with valid genesis stops old '
      'embedded node, restarts onto new chain, and resets HTLC height',
      () async {
        chainStatuses[73404] = const EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          effectiveGenesisFilePath: '/znn/chains/chain-73404/genesis.json',
          isGenesisAutoDetected: true,
        );
        frontierChainId = 73404;

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.clientChainId, 73404);
        expect(bloc.state.connectedNodeChainId, 73404);
        expect(bloc.state.isDisconnected, isFalse);
        expect(bloc.state.embeddedNodeDataPath, '/znn/chains/chain-73404');
        expect(bloc.state.embeddedNodeConfigError, isNull);
        expect(bloc.state.nodeConfirmedNonce, 1);
        verify(() => repository.stopEmbeddedNode()).called(1);
        verify(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).called(1);
        verify(
          () => repository.resetLastCheckedHtlcBlockHeight(chainId: 73404),
        ).called(1);
      },
    );

    test('saving per-chain embedded config persists and restarts active '
        'embedded node onto newly configured custom chain', () async {
      clientChainId = 73404;
      frontierChainId = 73404;
      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      expect(
        bloc.state.embeddedNodeConfigError,
        isA<EmbeddedNodeGenesisRequiredException>(),
      );

      const EmbeddedNodeChainConfig newConfig = EmbeddedNodeChainConfig(
        genesisFilePath: '/custom/testnet-genesis.json',
        seeders: <String>['enode://$kTestValidEnodeIdA@192.0.2.1:35995'],
      );
      bloc.add(
        const NodeManagementEmbeddedChainConfigSaved(
          chainId: 73404,
          config: newConfig,
          successTitle: 'Saved',
          successDetails: 'Saved for 73404',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Save failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isSavingEmbeddedChainConfig, isFalse);
      expect(bloc.state.embeddedChainConfig, newConfig);
      expect(bloc.state.embeddedNodeConfigError, isNull);
      expect(bloc.state.isDisconnected, isFalse);
      expect(bloc.state.connectedNodeChainId, 73404);
      expect(bloc.state.embeddedChainConfigSavedNonce, 1);
      expect(bloc.state.nodeConfirmedNonce, 1);
      verify(
        () => repository.saveEmbeddedNodeChainConfig(
          chainId: 73404,
          config: newConfig,
        ),
      ).called(1);
      verify(
        () =>
            repository.connectToNode(kEmbeddedNode, requireBundledLaunch: true),
      ).called(1);
      verify(() => repository.addNotification(any())).called(1);
    });

    test('wipe & resync refuses to wipe when embedded node stop times out and '
        'remains pending', () async {
      final bool originalEmbeddedRunning = kEmbeddedNodeRunning;
      final int? originalEmbeddedChainId = kEmbeddedNodeChainId;
      final StreamController<dynamic> stoppedController =
          StreamController<dynamic>.broadcast();
      addTearDown(() async {
        NodeUtils.resetWebSocketCallbackStateForTesting();
        kEmbeddedNodeRunning = originalEmbeddedRunning;
        kEmbeddedNodeChainId = originalEmbeddedChainId;
        await stoppedController.close();
      });

      kEmbeddedNodeRunning = true;
      kEmbeddedNodeChainId = 1;
      when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {
        await NodeUtils.closeEmbeddedNode(
          capabilities: const RuntimePlatformCapabilities.macOS(),
          wakelock: fakeWakelock(),
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () => true,
          stopTimeout: const Duration(milliseconds: 15),
        );
      });

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 1,
          successTitle: 'Wiped',
          successDetails: 'Resyncing',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
      expect(bloc.state.isWipingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isTrue);
      verifyNever(
        () => repository.wipeEmbeddedNodeChainData(
          chainId: any(named: 'chainId'),
          disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
        ),
      );
      verifyNever(
        () => repository.resetLastCheckedHtlcBlockHeight(
          chainId: any(named: 'chainId'),
        ),
      );
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
      verify(
        () => repository.reportError(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeStillStopping,
          ),
          'Wipe failed',
        ),
      ).called(1);
    });

    test('wipe & resync awaits an in-flight post-commit embedded stop before '
        'wiping chain data', () async {
      final List<String> order = <String>[];
      final Completer<void> postCommitStopCompleter = Completer<void>();
      int stopCalls = 0;

      when(
        () => repository.connectToNode(kLocalhostDefaultNodeUrl),
      ).thenAnswer((_) async => true);
      when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {
        stopCalls += 1;
        if (stopCalls == 1) {
          order.add('post_commit_stop_start');
          await postCommitStopCompleter.future;
          embeddedRunning = false;
          order.add('post_commit_stop_done');
          return;
        }
        order.add('wipe_stop_check');
      });
      when(
        () => repository.wipeEmbeddedNodeChainData(
          chainId: 1,
          disconnectActiveWebSocket: false,
        ),
      ).thenAnswer((_) async {
        order.add('wipe');
      });

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc
        ..add(const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Switched',
            successDetails: 'Switched',
            connectionUnavailableMessage: 'Unavailable',
            connectionFailedTitle: 'Switch failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>().having(
            (NodeManagementState s) => s.confirmedNode,
            'confirmed remote node',
            kLocalhostDefaultNodeUrl,
          ),
        ),
      );

      // Trigger wipe while post-commit embedded stop is still running.
      bloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 1,
          successTitle: 'Wiped',
          successDetails: 'Cleared',
          wipedOnlySuccessTitle: 'Chain 1 sync data wiped',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(order, <String>['post_commit_stop_start']);

      postCommitStopCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(order, <String>[
        'post_commit_stop_start',
        'post_commit_stop_done',
        'wipe_stop_check',
        'wipe',
      ]);
      expect(bloc.state.isWipingEmbeddedNode, isFalse);
      verifyNever(() => repository.reportError(any(), any()));
    });

    test(
      'chain ID switch discards stale NodeManagementChainIdLoaded result and '
      'refuses to relaunch if embedded stop remains pending',
      () async {
        final bool originalEmbeddedRunning = kEmbeddedNodeRunning;
        final int? originalEmbeddedChainId = kEmbeddedNodeChainId;
        final StreamController<dynamic> stoppedController =
            StreamController<dynamic>.broadcast();
        addTearDown(() async {
          NodeUtils.resetWebSocketCallbackStateForTesting();
          kEmbeddedNodeRunning = originalEmbeddedRunning;
          kEmbeddedNodeChainId = originalEmbeddedChainId;
          await stoppedController.close();
        });

        chainStatuses[73404] = const EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          effectiveGenesisFilePath: '/znn/chains/chain-73404/genesis.json',
          isGenesisAutoDetected: true,
        );

        final Completer<int?> staleChainIdCompleter = Completer<int?>();
        when(
          () => repository.getNodeChainId(),
        ).thenAnswer((_) => staleChainIdCompleter.future);

        kEmbeddedNodeRunning = true;
        kEmbeddedNodeChainId = 1;
        when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {
          await NodeUtils.closeEmbeddedNode(
            capabilities: const RuntimePlatformCapabilities.macOS(),
            wakelock: fakeWakelock(),
            embeddedStoppedStream: stoppedController.stream,
            stopNode: () => true,
            stopTimeout: const Duration(milliseconds: 15),
          );
        });

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(const NodeManagementChainIdLoaded());
        await Future<void>.delayed(Duration.zero);

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));

        // Resolve stale ChainIdLoaded from before the switch; must be
        // ignored.
        staleChainIdCompleter.complete(999);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.clientChainId, 73404);
        expect(bloc.state.connectedNodeChainId, 1);
        expect(bloc.state.isDisconnected, isTrue);
        verifyNever(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeStillStopping,
            ),
            'Chain error',
          ),
        ).called(1);
      },
    );

    test('reconciles deferred NodeManagementConnectedChainIdSynced arriving '
        'during a non-restarting embedded chain config save (1 -> 42 and '
        '1 -> 42 -> 1)', () async {
      currentNode = kLocalhostDefaultNodeUrl;
      embeddedRunning = false;
      Completer<void> saveCompleter = Completer<void>();
      when(
        () => repository.saveEmbeddedNodeChainConfig(
          chainId: 73404,
          config: any(named: 'config'),
        ),
      ).thenAnswer((_) => saveCompleter.future);

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      // Case 1: 1 -> 42 during busy config save settles at 42.
      bloc.add(
        const NodeManagementEmbeddedChainConfigSaved(
          chainId: 73404,
          config: EmbeddedNodeChainConfig(
            genesisFilePath: '/custom/testnet-genesis.json',
          ),
          successTitle: 'Saved',
          successDetails: 'Saved for 73404',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Save failed',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.isSavingEmbeddedChainConfig, isTrue);

      bloc.add(const NodeManagementConnectedChainIdSynced(chainId: 42));
      await Future<void>.delayed(Duration.zero);

      saveCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isSavingEmbeddedChainConfig, isFalse);
      expect(bloc.state.connectedNodeChainId, 42);

      // Reset to 1, then exercise 1 -> 42 -> 1 during a second busy save
      // both via events and live NodeUtils snapshot updates.
      NodeUtils.setCurrentNodeAndChainId(
        kLocalhostDefaultNodeUrl,
        connectedNodeChainId: 1,
      );
      bloc.add(const NodeManagementConnectedChainIdSynced(chainId: 1));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.connectedNodeChainId, 1);

      saveCompleter = Completer<void>();
      bloc.add(
        const NodeManagementEmbeddedChainConfigSaved(
          chainId: 73404,
          config: EmbeddedNodeChainConfig(
            genesisFilePath: '/custom/testnet-genesis-2.json',
          ),
          successTitle: 'Saved',
          successDetails: 'Saved for 73404',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Save failed',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.isSavingEmbeddedChainConfig, isTrue);

      NodeUtils.setConnectedNodeChainId(42);
      bloc.add(const NodeManagementConnectedChainIdSynced(chainId: 42));
      await Future<void>.delayed(Duration.zero);

      NodeUtils.setConnectedNodeChainId(1);
      bloc.add(const NodeManagementConnectedChainIdSynced(chainId: 1));
      await Future<void>.delayed(Duration.zero);

      saveCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isSavingEmbeddedChainConfig, isFalse);
      expect(bloc.state.connectedNodeChainId, 1);
    });

    test(
      'rejects mismatching localhost frontier chain ID before committing '
      'across chain-change, wipe, restart, and config-save handlers',
      () async {
        // 1. Chain change to 73404 when localhost answers with Chain 1
        chainStatuses[73404] = const EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          effectiveGenesisFilePath: '/znn/chains/chain-73404/genesis.json',
        );
        frontierChainId = 1;

        final NodeManagementBloc chainChangeBloc = buildBloc();
        addTearDown(chainChangeBloc.close);

        chainChangeBloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(chainChangeBloc.state.isDisconnected, isTrue);
        verify(
          () => repository.disconnectFromNode(),
        ).called(greaterThanOrEqualTo(2));
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verifyNever(
          () => repository.resetLastCheckedHtlcBlockHeight(chainId: 73404),
        );
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>()
                .having(
                  (LocalizedSyriusException e) => e.code,
                  'code',
                  SyriusErrorCode.embeddedNodeChainIdMismatch,
                )
                .having(
                  (LocalizedSyriusException e) => e.arguments,
                  'arguments',
                  const <String, Object>{
                    'actualChainId': 1,
                    'expectedChainId': 73404,
                  },
                ),
            'Chain error',
          ),
        ).called(1);

        // 2. Wipe & resync on Chain 73404 when localhost answers with Chain 1
        clearInteractions(repository);
        clientChainId = 73404;
        frontierChainId = 1;
        final NodeManagementBloc wipeBloc = buildBloc();
        addTearDown(wipeBloc.close);

        wipeBloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 73404,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(wipeBloc.state.isDisconnected, isTrue);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verifyNever(() => repository.addNotification(any()));
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeChainIdMismatch,
            ),
            'Wipe failed',
          ),
        ).called(1);

        // 3. Restart on Chain 73404 when localhost answers with Chain 1
        clearInteractions(repository);
        final NodeManagementBloc restartBloc = buildBloc();
        addTearDown(restartBloc.close);

        restartBloc.add(
          const NodeManagementRestartEmbeddedNodeRequested(
            successTitle: 'Restarted',
            successDetails: 'Chain 73404',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Restart failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(restartBloc.state.isDisconnected, isTrue);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verifyNever(() => repository.addNotification(any()));
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeChainIdMismatch,
            ),
            'Restart failed',
          ),
        ).called(1);

        // 4. Config save on active Chain 73404 when localhost answers with
        //    Chain 1
        clearInteractions(repository);
        final NodeManagementBloc saveBloc = buildBloc();
        addTearDown(saveBloc.close);

        saveBloc.add(
          const NodeManagementEmbeddedChainConfigSaved(
            chainId: 73404,
            config: EmbeddedNodeChainConfig(
              genesisFilePath: '/custom/testnet-genesis.json',
            ),
            successTitle: 'Saved',
            successDetails: 'Saved',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Save failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(saveBloc.state.isDisconnected, isTrue);
        expect(saveBloc.state.embeddedChainConfigSavedNonce, 1);
        verifyNever(
          () => repository.saveSelectedNode(
            any(),
            verifiedChainId: any(named: 'verifiedChainId'),
          ),
        );
        verifyNever(
          () => repository.resetLastCheckedHtlcBlockHeight(chainId: 73404),
        );
        verifyNever(() => repository.addNotification(any()));
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeChainIdMismatch,
            ),
            'Save failed',
          ),
        ).called(1);
      },
    );

    test(
      'wipe on remote node with restartAfterWipe=true and missing custom '
      'genesis keeps remote connection healthy and posts wiped-only notice',
      () async {
        currentNode = kLocalhostDefaultNodeUrl;
        clientChainId = 73404;
        frontierChainId = 73404;
        embeddedRunning = false;

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 73404,
            successTitle: 'Chain 73404 data wiped; resyncing from genesis',
            successDetails: 'Cleared',
            wipedOnlySuccessTitle: 'Chain 73404 sync data wiped',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.isWipingEmbeddedNode, isFalse);
        expect(bloc.state.isDisconnected, isFalse);
        expect(bloc.state.confirmedNode, kLocalhostDefaultNodeUrl);
        verifyNever(() => repository.disconnectFromNode());
        verifyNever(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );
        verify(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: 73404,
            disconnectActiveWebSocket: false,
          ),
        ).called(1);
        final VerificationResult notifyCall = verify(
          () => repository.addNotification(captureAny()),
        )..called(1);
        expect(
          (notifyCall.captured.single as WalletNotification).title,
          'Chain 73404 sync data wiped',
        );
        verify(
          () => repository.reportError(
            isA<EmbeddedNodeGenesisRequiredException>(),
            'Wipe failed',
          ),
        ).called(1);
      },
    );

    test('wipe-only on active embedded node with missing custom genesis posts '
        'wiped-only notification instead of claiming resync started', () async {
      clientChainId = 73404;
      frontierChainId = 73404;

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 73404,
          restartAfterWipe: false,
          successTitle: 'Chain 73404 data wiped; resyncing from genesis',
          successDetails: 'Cleared',
          wipedOnlySuccessTitle: 'Chain 73404 sync data wiped',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isWipingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isTrue);
      verify(
        () => repository.wipeEmbeddedNodeChainData(
          chainId: 73404,
          disconnectActiveWebSocket: true,
        ),
      ).called(1);
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
      final VerificationResult notifyCall = verify(
        () => repository.addNotification(captureAny()),
      )..called(1);
      expect(
        (notifyCall.captured.single as WalletNotification).title,
        'Chain 73404 sync data wiped',
      );
      verifyNever(() => repository.reportError(any(), any()));
    });

    test('config save on active Chain 1 uses strict stop path and does not '
        'connectToNode or report false success when stopping fails', () async {
      when(
        () => repository.stopEmbeddedNode(),
      ).thenThrow(StateError('stop failed'));

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      const EmbeddedNodeChainConfig updatedConfig = EmbeddedNodeChainConfig(
        seeders: <String>['enode://$kTestValidEnodeIdA@192.0.2.10:35995'],
      );
      bloc.add(
        const NodeManagementEmbeddedChainConfigSaved(
          chainId: 1,
          config: updatedConfig,
          successTitle: 'Saved',
          successDetails: 'Saved for 1',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Save failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isSavingEmbeddedChainConfig, isFalse);
      expect(bloc.state.embeddedChainConfig, updatedConfig);
      expect(bloc.state.embeddedChainConfigSavedNonce, 1);
      expect(bloc.state.isDisconnected, isTrue);
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
      verifyNever(() => repository.addNotification(any()));
      verify(
        () => repository.reportError(isA<StateError>(), 'Save failed'),
      ).called(1);
    });

    test(
      'wipe rejects stale chainId before stopping or deleting any chain data',
      () async {
        clientChainId = 73404;
        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.isWipingEmbeddedNode, isFalse);
        verifyNever(() => repository.disconnectFromNode());
        verifyNever(() => repository.stopEmbeddedNode());
        verifyNever(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>()
                .having(
                  (LocalizedSyriusException e) => e.code,
                  'code',
                  SyriusErrorCode.embeddedNodeWipeChainMismatch,
                )
                .having(
                  (LocalizedSyriusException e) => e.arguments,
                  'arguments',
                  const <String, Object>{
                    'expectedChainId': 1,
                    'actualChainId': 73404,
                  },
                ),
            'Wipe failed',
          ),
        ).called(1);
      },
    );

    test('wipe aborts restart and keeps embedded node stopped when resetting '
        'HTLC checkpoint fails after wipe', () async {
      when(
        () => repository.resetLastCheckedHtlcBlockHeight(
          chainId: 1,
          wipeGeneration: any(named: 'wipeGeneration'),
        ),
      ).thenThrow(StateError('sqlite busy'));

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 1,
          successTitle: 'Wiped',
          successDetails: 'Resyncing',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isWipingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isTrue);
      expect(bloc.state.nodeConfirmedNonce, 1);
      verify(
        () => repository.wipeEmbeddedNodeChainData(
          chainId: 1,
          disconnectActiveWebSocket: true,
        ),
      ).called(1);
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
      verifyNever(
        () => repository.saveSelectedNode(
          any(),
          verifiedChainId: any(named: 'verifiedChainId'),
        ),
      );
      verifyNever(() => repository.addNotification(any()));
      verify(
        () => repository.reportError(
          isA<LocalizedSyriusException>()
              .having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeHtlcCheckpointResetFailed,
              )
              .having(
                (LocalizedSyriusException e) => e.arguments,
                'arguments',
                const <String, Object>{'chainId': 1},
              ),
          'Wipe failed',
        ),
      ).called(1);
    });

    test('restart initiated from a remote node restores the remote connection '
        'when bundled embedded launch fails', () async {
      const String remoteNode = 'wss://remote.example:35998';
      currentNode = remoteNode;
      embeddedRunning = false;
      when(
        () =>
            repository.connectToNode(kEmbeddedNode, requireBundledLaunch: true),
      ).thenThrow(
        LocalizedSyriusException(
          SyriusErrorCode.embeddedNodePortInUse,
          arguments: const <String, Object>{'url': kLocalhostDefaultNodeUrl},
        ),
      );
      when(
        () => repository.connectToNode(remoteNode),
      ).thenAnswer((_) async => true);

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementRestartEmbeddedNodeRequested(
          successTitle: 'Restarted',
          successDetails: 'Chain 1',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Restart failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isRestartingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isFalse);
      expect(bloc.state.confirmedNode, remoteNode);
      expect(bloc.state.selectedNode, remoteNode);
      expect(bloc.state.connectedNodeChainId, 1);
      verify(
        () =>
            repository.connectToNode(kEmbeddedNode, requireBundledLaunch: true),
      ).called(1);
      verify(() => repository.connectToNode(remoteNode)).called(1);
      verifyNever(
        () => repository.saveSelectedNode(
          any(),
          verifiedChainId: any(named: 'verifiedChainId'),
        ),
      );
      verifyNever(() => repository.addNotification(any()));
      verify(
        () => repository.reportError(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodePortInUse,
          ),
          'Restart failed',
        ),
      ).called(1);
    });

    test('restart initiated from a remote node marks disconnected when both '
        'bundled embedded launch and remote rollback fail', () async {
      const String remoteNode = 'wss://remote.example:35998';
      currentNode = remoteNode;
      embeddedRunning = false;
      when(
        () =>
            repository.connectToNode(kEmbeddedNode, requireBundledLaunch: true),
      ).thenAnswer((_) async => false);
      when(
        () => repository.connectToNode(remoteNode),
      ).thenAnswer((_) async => false);

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementRestartEmbeddedNodeRequested(
          successTitle: 'Restarted',
          successDetails: 'Chain 1',
          connectionUnavailableMessage: 'Embedded unavailable',
          errorTitle: 'Restart failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isRestartingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isTrue);
      expect(bloc.state.confirmedNode, remoteNode);
      expect(bloc.state.selectedNode, remoteNode);
      expect(bloc.state.nodeConfirmedNonce, 1);
      verify(() => repository.connectToNode(remoteNode)).called(1);
      verifyNever(() => repository.addNotification(any()));
    });

    test('wipe & resync surfaces embeddedNodePortInUse without committing when '
        'bundled launch detects an external localhost listener', () async {
      when(
        () =>
            repository.connectToNode(kEmbeddedNode, requireBundledLaunch: true),
      ).thenThrow(
        LocalizedSyriusException(
          SyriusErrorCode.embeddedNodePortInUse,
          arguments: const <String, Object>{'url': kLocalhostDefaultNodeUrl},
        ),
      );

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 1,
          successTitle: 'Wiped',
          successDetails: 'Resyncing',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isWipingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isTrue);
      verifyNever(
        () => repository.saveSelectedNode(
          any(),
          verifiedChainId: any(named: 'verifiedChainId'),
        ),
      );
      verifyNever(() => repository.addNotification(any()));
      verify(
        () => repository.reportError(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodePortInUse,
          ),
          'Wipe failed',
        ),
      ).called(1);
    });

    test('preserves live standalone localhost connection when client chain ID '
        'follows it without disconnecting, stopping, or relaunching', () async {
      currentNode = kEmbeddedNode;
      clientChainId = 1;
      frontierChainId = 73404;
      kNodeChainId = 73404;
      embeddedRunning = false;

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementChainIdChanged(
          newChainId: 73404,
          successTitle: 'Changed',
          successDetails: '1 -> 73404',
          errorTitle: 'Chain error',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.clientChainId, 73404);
      expect(bloc.state.connectedNodeChainId, 73404);
      expect(bloc.state.isDisconnected, isFalse);
      expect(bloc.state.pendingChainIdMismatch, isNull);
      expect(bloc.state.nodeConfirmedNonce, 0);
      verifyNever(() => repository.disconnectFromNode());
      verifyNever(() => repository.stopEmbeddedNode());
      verifyNever(
        () => repository.connectToNode(
          any(),
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
          allowChainMismatchReuse: any(named: 'allowChainMismatchReuse'),
          approvedMismatchChainId: any(named: 'approvedMismatchChainId'),
        ),
      );
    });

    test('preserves live remote chain ID updates during client chain ID change '
        'even while a background embedded isolate stop is pending', () async {
      const String remoteNode = 'wss://remote.example:35998';
      final Completer<void> postCommitStopCompleter = Completer<void>();
      final Completer<void> saveChainCompleter = Completer<void>();

      when(() => repository.stopEmbeddedNode()).thenAnswer((_) async {
        await postCommitStopCompleter.future;
        embeddedRunning = false;
      });
      when(() => repository.saveClientChainId(3)).thenAnswer((_) async {
        await saveChainCompleter.future;
        clientChainId = 3;
      });

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      // Switch from embedded to remote so background embedded stop is
      // in-flight when chain ID change begins.
      bloc
        ..add(const NodeManagementNodeSelected(node: remoteNode))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Switched',
            successDetails: 'Switched',
            connectionUnavailableMessage: 'Unavailable',
            connectionFailedTitle: 'Switch failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<NodeManagementState>().having(
            (NodeManagementState s) => s.confirmedNode,
            'confirmedNode',
            remoteNode,
          ),
        ),
      );

      // Start client chain ID change on remote node while background stop
      // is still pending; deliver a live remote chain ID update mid-save.
      bloc.add(
        const NodeManagementChainIdChanged(
          newChainId: 3,
          successTitle: 'Changed',
          successDetails: '1 -> 3',
          errorTitle: 'Chain error',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      bloc.add(const NodeManagementConnectedChainIdSynced(chainId: 42));
      await Future<void>.delayed(Duration.zero);

      saveChainCompleter.complete();
      postCommitStopCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(bloc.state.confirmedNode, remoteNode);
      expect(bloc.state.clientChainId, 3);
      expect(bloc.state.connectedNodeChainId, 42);
      expect(bloc.state.isDisconnected, isFalse);
    });

    test('earlier operation finishing notification never clears a newer '
        'operation busy flag in finally', () async {
      const String remoteNode = 'wss://remote.example:35998';
      currentNode = remoteNode;
      embeddedRunning = false;

      final Completer<void> firstNotifyGate = Completer<void>();
      final Completer<void> secondSaveGate = Completer<void>();
      int notifyCalls = 0;

      when(() => repository.addNotification(any())).thenAnswer((_) async {
        notifyCalls += 1;
        if (notifyCalls == 1) {
          await firstNotifyGate.future;
        }
      });
      when(() => repository.saveClientChainId(3)).thenAnswer((_) async {
        clientChainId = 3;
      });
      when(() => repository.saveClientChainId(4)).thenAnswer((_) async {
        await secondSaveGate.future;
        clientChainId = 4;
      });

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      // Start op 1 -> commits, releases op token, pauses on notification.
      bloc.add(
        const NodeManagementChainIdChanged(
          newChainId: 3,
          successTitle: 'Changed 1',
          successDetails: '1 -> 3',
          errorTitle: 'Error',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bloc.state.isConfirmingChainId, isFalse);
      expect(notifyCalls, 1);

      // Start op 2 while op 1 is awaiting addNotification -> sets busy true.
      bloc.add(
        const NodeManagementChainIdChanged(
          newChainId: 4,
          successTitle: 'Changed 2',
          successDetails: '3 -> 4',
          errorTitle: 'Error',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bloc.state.isConfirmingChainId, isTrue);

      // Finish op 1 notification (triggers op 1 finally block) -> MUST NOT
      // clear op 2's isConfirmingChainId!
      firstNotifyGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bloc.state.isConfirmingChainId, isTrue);

      secondSaveGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(bloc.state.isConfirmingChainId, isFalse);
      expect(bloc.state.clientChainId, 4);
    });

    test(
      'wipe stops HtlcSwapSyncService and persists wipe generation BEFORE '
      'deleting sync data, resets checkpoint for that generation, and restarts '
      'HTLC sync on success, error, and wipe-only paths',
      () async {
        // 1. Success with relaunch: strict order stopHtlc -> incrementGen ->
        //    wipe -> resetHtlc(gen) -> relaunch -> startHtlc.
        final List<String> order = <String>[];
        when(() => repository.stopHtlcSwapSync()).thenAnswer((_) async {
          order.add('stopHtlc');
          return true;
        });
        when(
          () => repository.incrementHtlcWipeGeneration(chainId: 1),
        ).thenAnswer((_) async {
          order.add('incrementGen');
          return 1;
        });
        when(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: 1,
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        ).thenAnswer((_) async {
          order.add('wipe');
        });
        when(() => repository.startHtlcSwapSync()).thenAnswer((_) {
          order.add('startHtlc');
        });
        when(
          () => repository.resetLastCheckedHtlcBlockHeight(
            chainId: 1,
            wipeGeneration: 1,
          ),
        ).thenAnswer((_) async {
          order.add('resetHtlc:1');
        });
        when(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).thenAnswer((_) async {
          order.add('relaunch');
          embeddedRunning = true;
          return true;
        });

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(order, <String>[
          'stopHtlc',
          'incrementGen',
          'wipe',
          'resetHtlc:1',
          'relaunch',
          'startHtlc',
        ]);

        // 2. Failing incrementHtlcWipeGeneration aborts BEFORE calling
        //    wipeEmbeddedNodeChainData and still restarts HTLC sync in finally!
        order.clear();
        when(
          () => repository.incrementHtlcWipeGeneration(chainId: 1),
        ).thenThrow(StateError('prefs write failed'));

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(order, <String>['stopHtlc', 'startHtlc']);

        // 3. Relaunch failure: startHtlcSwapSync STILL runs in finally!
        order.clear();
        when(
          () => repository.incrementHtlcWipeGeneration(chainId: 1),
        ).thenAnswer((_) async {
          order.add('incrementGen');
          return 1;
        });
        when(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: true,
          ),
        ).thenThrow(StateError('spawn failed'));

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(order, <String>[
          'stopHtlc',
          'incrementGen',
          'wipe',
          'resetHtlc:1',
          'startHtlc',
        ]);

        // 4. Wipe-only (restartAfterWipe: false): startHtlcSwapSync STILL
        //    runs!
        order.clear();
        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            restartAfterWipe: false,
            successTitle: 'Wiped',
            successDetails: 'Cleared',
            wipedOnlySuccessTitle: 'Wiped only',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(order, <String>[
          'stopHtlc',
          'incrementGen',
          'wipe',
          'resetHtlc:1',
          'startHtlc',
        ]);
      },
    );

    test('failed wipe HTLC checkpoint reset leaves wipe generation unapplied '
        'so subsequent restart retries/blocks until reset succeeds and remote '
        'wipe-only also leaves generation pending', () async {
      bool failReset = true;
      int startHtlcCalls = 0;
      int appliedGen = 0;
      when(() => repository.stopHtlcSwapSync()).thenAnswer((_) async => true);
      when(() => repository.startHtlcSwapSync()).thenAnswer((_) {
        startHtlcCalls += 1;
      });
      when(
        () => repository.resetLastCheckedHtlcBlockHeight(
          chainId: 1,
          wipeGeneration: any(named: 'wipeGeneration'),
        ),
      ).thenAnswer((Invocation inv) async {
        if (failReset) {
          throw StateError('db busy');
        }
        appliedGen =
            (inv.namedArguments[#wipeGeneration] as int?) ?? appliedGen;
      });
      when(
        () => repository.isHtlcCheckpointResetPending(chainId: 1),
      ).thenAnswer((_) async {
        final int requiredGen = repository.getHtlcWipeGeneration(1);
        return requiredGen > 0 && appliedGen < requiredGen;
      });

      // Part A: Wipe on embedded node fails HTLC reset -> generation remains
      // unapplied; subsequent Restart blocks with
      // embeddedNodeHtlcCheckpointResetFailed until reset succeeds.
      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 1,
          successTitle: 'Wiped',
          successDetails: 'Resyncing',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(await repository.isHtlcCheckpointResetPending(chainId: 1), isTrue);
      expect(startHtlcCalls, 1);

      // Retry via Restart while reset still fails -> blocked without
      // calling connectToNode!
      bloc.add(
        const NodeManagementRestartEmbeddedNodeRequested(
          successTitle: 'Restarted',
          successDetails: 'Restarted',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Restart failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(await repository.isHtlcCheckpointResetPending(chainId: 1), isTrue);
      expect(startHtlcCalls, 2);
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
      verify(
        () => repository.reportError(
          isA<LocalizedSyriusException>().having(
            (LocalizedSyriusException e) => e.code,
            'code',
            SyriusErrorCode.embeddedNodeHtlcCheckpointResetFailed,
          ),
          'Restart failed',
        ),
      ).called(1);

      // Now DB recovers -> Restart resets checkpoint for generation 1,
      // reconnects, and restores HTLC sync!
      failReset = false;
      bloc.add(
        const NodeManagementRestartEmbeddedNodeRequested(
          successTitle: 'Restarted',
          successDetails: 'Restarted',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Restart failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(
        await repository.isHtlcCheckpointResetPending(chainId: 1),
        isFalse,
      );
      expect(bloc.state.isDisconnected, isFalse);
      expect(startHtlcCalls, 3);
      verify(
        () =>
            repository.connectToNode(kEmbeddedNode, requireBundledLaunch: true),
      ).called(1);

      // Part B: Remote-node wipe-only with reset failure also increments the
      // generation (leaving it pending) and restores HTLC sync in finally.
      currentNode = 'wss://remote.example:35998';
      embeddedRunning = false;
      failReset = true;
      final NodeManagementBloc remoteBloc = buildBloc();
      addTearDown(remoteBloc.close);

      remoteBloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 1,
          restartAfterWipe: false,
          successTitle: 'Wiped',
          successDetails: 'Cleared',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(await repository.isHtlcCheckpointResetPending(chainId: 1), isTrue);
      expect(remoteBloc.state.isDisconnected, isFalse);
      expect(startHtlcCalls, 4);
    });

    test('successful embedded restart clears obsolete pendingChainIdMismatch '
        'while failed restart preserves it', () async {
      const String remoteNode = 'wss://remote.example:35998';
      currentNode = remoteNode;
      embeddedRunning = false;
      when(
        () => repository.probeNodeChainId(kLocalhostDefaultNodeUrl),
      ).thenAnswer((_) async => const NodeChainProbeResult.probed(99));

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      // Trigger a pending mismatch prompt first.
      bloc
        ..add(const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl))
        ..add(
          const NodeManagementConfirmNodeRequested(
            successTitle: 'Connected',
            successDetails: 'Connected',
            connectionUnavailableMessage: 'Unavailable',
            connectionFailedTitle: 'Failed',
          ),
        );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(bloc.state.pendingChainIdMismatch, isNotNull);

      // Failed restart (missing genesis) MUST preserve pendingChainIdMismatch.
      chainStatuses[1] = EmbeddedNodeChainStatus(
        chainId: 1,
        dataPath: '/znn',
        configError: EmbeddedNodeGenesisRequiredException(
          chainId: 1,
          defaultGenesisPath: '/znn/genesis.json',
        ),
      );
      bloc.add(
        const NodeManagementRestartEmbeddedNodeRequested(
          successTitle: 'Restarted',
          successDetails: 'Restarted',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Restart failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(bloc.state.pendingChainIdMismatch, isNotNull);

      // Successful restart clears pendingChainIdMismatch.
      chainStatuses[1] = const EmbeddedNodeChainStatus(
        chainId: 1,
        dataPath: '/znn',
      );
      bloc.add(
        const NodeManagementRestartEmbeddedNodeRequested(
          successTitle: 'Restarted',
          successDetails: 'Restarted',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Restart failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(bloc.state.confirmedNode, kEmbeddedNode);
      expect(bloc.state.isDisconnected, isFalse);
      expect(bloc.state.pendingChainIdMismatch, isNull);
    });

    test('confirmed wipe-only request (restartAfterWipe: false) stays stopped '
        'even when valid genesis.json is present on disk', () async {
      clientChainId = 73404;
      frontierChainId = 73404;
      chainStatuses[73404] = const EmbeddedNodeChainStatus(
        chainId: 73404,
        dataPath: '/znn/chains/chain-73404',
        effectiveGenesisFilePath: '/znn/chains/chain-73404/genesis.json',
      );

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(
        const NodeManagementWipeEmbeddedNodeRequested(
          chainId: 73404,
          restartAfterWipe: false,
          successTitle: 'Wiped and resyncing',
          successDetails: 'Cleared',
          wipedOnlySuccessTitle: 'Chain 73404 sync data wiped',
          connectionUnavailableMessage: 'Unavailable',
          errorTitle: 'Wipe failed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.isWipingEmbeddedNode, isFalse);
      expect(bloc.state.isDisconnected, isTrue);
      verifyNever(
        () => repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: any(named: 'requireBundledLaunch'),
        ),
      );
      final VerificationResult notifyCall = verify(
        () => repository.addNotification(captureAny()),
      )..called(1);
      expect(
        (notifyCall.captured.single as WalletNotification).title,
        'Chain 73404 sync data wiped',
      );
    });

    test('NodeManagementApproveExternalConfigRequested verifies '
        'expectedFingerprint, persists matching approval, and refuses/refreshes '
        'when config mutated on disk', () async {
      bool approved = false;
      String customDataPath = '/data/A';
      when(
        () => repository.approveEmbeddedExternalConfig(
          expectedFingerprint: any(named: 'expectedFingerprint'),
        ),
      ).thenAnswer((Invocation inv) async {
        final String expected =
            inv.namedArguments[#expectedFingerprint] as String;
        final String currentFp =
            '1|${customDataPath.length}:$customDataPath|-1:';
        if (expected != currentFp) {
          return false;
        }
        approved = true;
        return true;
      });
      when(() => repository.getEmbeddedNodeChainStatus(1)).thenAnswer(
        (_) => EmbeddedNodeChainStatus(
          chainId: 1,
          dataPath: '/znn',
          externalConfig: EmbeddedNodeExternalConfigInfo(
            configExists: true,
            hasProducerSection: true,
            customDataPath: customDataPath,
            modificationApproved: approved,
          ),
        ),
      );

      final NodeManagementBloc bloc = buildBloc();
      addTearDown(bloc.close);

      final String staleFingerprint =
          bloc.state.embeddedExternalConfig.fingerprint;
      expect(
        bloc.state.embeddedExternalConfig.requiresConfirmationBeforeRewrite,
        isTrue,
      );

      // Mutate on-disk config from /data/A -> /data/B while dialog is open.
      customDataPath = '/data/B';
      final Completer<bool> staleCompleter = Completer<bool>();
      bloc.add(
        NodeManagementApproveExternalConfigRequested(
          expectedFingerprint: staleFingerprint,
          completer: staleCompleter,
        ),
      );
      expect(await staleCompleter.future, isFalse);
      verifyNever(
        () => repository.approveEmbeddedExternalConfig(
          expectedFingerprint: any(named: 'expectedFingerprint'),
        ),
      );
      expect(bloc.state.embeddedExternalConfig.customDataPath, '/data/B');
      expect(bloc.state.embeddedExternalConfig.modificationApproved, isFalse);

      // Re-approving with the fresh /data/B fingerprint persists cleanly!
      final String freshFingerprint =
          bloc.state.embeddedExternalConfig.fingerprint;
      final Completer<bool> freshCompleter = Completer<bool>();
      bloc.add(
        NodeManagementApproveExternalConfigRequested(
          expectedFingerprint: freshFingerprint,
          completer: freshCompleter,
        ),
      );
      expect(await freshCompleter.future, isTrue);
      verify(
        () => repository.approveEmbeddedExternalConfig(
          expectedFingerprint: freshFingerprint,
        ),
      ).called(1);
      expect(bloc.state.embeddedExternalConfig.modificationApproved, isTrue);
      expect(
        bloc.state.embeddedExternalConfig.requiresConfirmationBeforeRewrite,
        isFalse,
      );
    });

    test(
      'Follow-node standalone localhost path publishes isDisconnected and '
      'preserves pendingChainIdMismatch if socket closes during '
      'saveClientChainId',
      () async {
        currentNode = kEmbeddedNode;
        clientChainId = 1;
        frontierChainId = 73404;
        kNodeChainId = 73404;
        embeddedRunning = false;
        bool socketOpen = true;
        when(() => repository.isWebSocketConnected()).thenAnswer(
          (_) => socketOpen,
        );
        when(() => repository.isConnectedToNode(any())).thenAnswer(
          (_) => socketOpen,
        );
        when(
          () => repository.probeNodeChainId('wss://other.example:35998'),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(99));

        final Completer<void> saveGate = Completer<void>();
        when(() => repository.saveClientChainId(73404)).thenAnswer((_) async {
          await saveGate.future;
          clientChainId = 73404;
        });

        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          73404,
          clientChainId: 1,
        );
        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Seed a pendingChainIdMismatch prompt before starting Follow-node.
        bloc
          ..add(
            const NodeManagementNodeSelected(node: 'wss://other.example:35998'),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Failed',
            ),
          );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.pendingChainIdMismatch, isNotNull);

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Socket closes while saveClientChainId() is awaiting!
        socketOpen = false;
        saveGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(bloc.state.clientChainId, 73404);
        expect(bloc.state.isDisconnected, isTrue);
        expect(bloc.state.pendingChainIdMismatch, isNotNull);
        expect(NodeUtils.acceptedStandaloneLocalhostChainId, 73404);
      },
    );

    test(
      'Follow-node standalone localhost path preserves pendingChainIdMismatch '
      'and accepted chain consent when standalone node reconnects onto a '
      'different chain during saveClientChainId',
      () async {
        currentNode = kEmbeddedNode;
        clientChainId = 1;
        frontierChainId = 73404;
        kNodeChainId = 73404;
        embeddedRunning = false;
        when(
          () => repository.probeNodeChainId('wss://other.example:35998'),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(99));

        final Completer<void> saveGate = Completer<void>();
        when(() => repository.saveClientChainId(73404)).thenAnswer((_) async {
          await saveGate.future;
          clientChainId = 73404;
        });

        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          73404,
          clientChainId: 1,
        );
        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Seed a pendingChainIdMismatch prompt first.
        bloc
          ..add(
            const NodeManagementNodeSelected(node: 'wss://other.example:35998'),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Failed',
            ),
          );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.pendingChainIdMismatch, isNotNull);

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Standalone node reconnects onto Chain 1 during saveClientChainId!
        frontierChainId = 1;
        NodeUtils.setConnectedNodeChainId(1);
        bloc.add(const NodeManagementConnectedChainIdSynced(chainId: 1));
        saveGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(bloc.state.clientChainId, 73404);
        expect(bloc.state.connectedNodeChainId, 1);
        expect(bloc.state.isDisconnected, isTrue);
        expect(bloc.state.pendingChainIdMismatch, isNotNull);
        expect(NodeUtils.acceptedStandaloneLocalhostChainId, 73404);
        verify(() => repository.disconnectFromNode()).called(1);
      },
    );

    test(
      'declining a mismatch candidate while retaining an open accepted '
      'standalone localhost connection on the same endpoint preserves consent',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() async {
          await NodeUtils.clearAcceptedStandaloneLocalhostChainId(prefs: prefs);
          sharedPrefsService = originalPrefs;
        });

        currentNode = kEmbeddedNode;
        clientChainId = 1;
        frontierChainId = 73404;
        kNodeChainId = 73404;
        embeddedRunning = false;
        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          73404,
          clientChainId: 1,
          prefs: prefs,
        );
        when(
          () => repository.probeNodeChainId(kLocalhostDefaultNodeUrl),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Attempt to switch from kEmbeddedNode to explicit localhost URL
        // (same endpoint!) -> mismatch prompt opens without tearing down.
        bloc
          ..add(
            const NodeManagementNodeSelected(node: kLocalhostDefaultNodeUrl),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Failed',
            ),
          );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.pendingChainIdMismatch, isNotNull);
        expect(bloc.state.pendingChainIdMismatch!.connectedToTarget, isFalse);

        // Decline candidate -> retained localhost connection keeps consent!
        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: false,
            connectionFailedTitle: 'Failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.pendingChainIdMismatch, isNull);
        expect(bloc.state.selectedNode, kEmbeddedNode);
        expect(bloc.state.isDisconnected, isFalse);
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            73404,
            clientChainId: 1,
            prefs: prefs,
          ),
          isTrue,
        );
      },
    );

    test(
      'Follow-node path still publishes saved Chain ID and keeps pending '
      'mismatch if clearing persisted localhost consent throws',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() async {
          prefs.onPut = null;
          await NodeUtils.clearAcceptedStandaloneLocalhostChainId(prefs: prefs);
          sharedPrefsService = originalPrefs;
        });

        currentNode = kEmbeddedNode;
        clientChainId = 1;
        frontierChainId = 73404;
        kNodeChainId = 73404;
        embeddedRunning = false;
        when(
          () => repository.probeNodeChainId('wss://other.example:35998'),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(99));

        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          73404,
          clientChainId: 1,
          prefs: prefs,
        );
        final BlocObserver previousObserver = Bloc.observer;
        final _RecordingBlocObserver observer = _RecordingBlocObserver();
        Bloc.observer = observer;
        addTearDown(() => Bloc.observer = previousObserver);

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Seed a pendingChainIdMismatch prompt before Follow-node.
        bloc
          ..add(
            const NodeManagementNodeSelected(node: 'wss://other.example:35998'),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Failed',
            ),
          );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.pendingChainIdMismatch, isNotNull);

        prefs.onPut = (String key, dynamic value) async {
          if (key == kAcceptedStandaloneLocalhostChainConsentKey) {
            throw StateError('disk write failed');
          }
        };

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(bloc.state.clientChainId, 73404);
        expect(bloc.state.connectedNodeChainId, 73404);
        expect(bloc.state.isConfirmingChainId, isFalse);
        expect(bloc.state.isDisconnected, isFalse);
        expect(bloc.state.pendingChainIdMismatch, isNotNull);
        expect(observer.errors, contains(isA<StateError>()));
      },
    );

    test(
      'Follow-node path refreshes isDisconnected if socket closes during '
      'clearAcceptedStandaloneLocalhostChainId while clearing pending mismatch',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() async {
          prefs.onPut = null;
          await NodeUtils.clearAcceptedStandaloneLocalhostChainId(prefs: prefs);
          sharedPrefsService = originalPrefs;
        });

        currentNode = kEmbeddedNode;
        clientChainId = 1;
        frontierChainId = 73404;
        kNodeChainId = 73404;
        embeddedRunning = false;
        bool socketConnected = true;
        when(
          () => repository.isWebSocketConnected(),
        ).thenAnswer((_) => socketConnected);
        when(
          () => repository.isConnectedToNode(any()),
        ).thenAnswer((Invocation inv) {
          return socketConnected &&
              inv.positionalArguments.first == currentNode;
        });
        when(
          () => repository.probeNodeChainId('wss://other.example:35998'),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(99));

        await NodeUtils.setAcceptedStandaloneLocalhostChainId(
          73404,
          clientChainId: 1,
          prefs: prefs,
        );
        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        // Seed a pendingChainIdMismatch prompt before Follow-node.
        bloc
          ..add(
            const NodeManagementNodeSelected(node: 'wss://other.example:35998'),
          )
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Failed',
            ),
          );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.pendingChainIdMismatch, isNotNull);

        final Completer<void> clearGate = Completer<void>();
        prefs.onPut = (String key, dynamic value) async {
          if (key == kAcceptedStandaloneLocalhostChainConsentKey) {
            await clearGate.future;
          }
        };

        bloc.add(
          const NodeManagementChainIdChanged(
            newChainId: 73404,
            successTitle: 'Changed',
            successDetails: '1 -> 73404',
            errorTitle: 'Chain error',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 15));

        // Socket drops while clearAcceptedStandaloneLocalhostChainId awaits!
        socketConnected = false;
        clearGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(bloc.state.clientChainId, 73404);
        expect(bloc.state.isDisconnected, isTrue);
        expect(bloc.state.pendingChainIdMismatch, isNull);
      },
    );

    test(
      'mismatch Proceed passes approvedMismatchChainId and clears non-retained '
      'localhost consent if frontier chain changes to a third unapproved chain',
      () async {
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        sharedPrefsService = prefs;
        addTearDown(() async {
          await NodeUtils.clearAcceptedStandaloneLocalhostChainId(prefs: prefs);
          sharedPrefsService = originalPrefs;
        });

        currentNode = 'wss://remote.example:35998';
        when(
          () => repository.getAvailableNodes(),
        ).thenReturn(<String>[kEmbeddedNode, currentNode]);
        clientChainId = 1;
        frontierChainId = 1;
        kNodeChainId = 1;
        embeddedRunning = false;

        when(
          () => repository.probeNodeChainId(kEmbeddedNode),
        ).thenAnswer((_) async => const NodeChainProbeResult.probed(73404));
        when(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
            allowChainMismatchReuse: true,
            approvedMismatchChainId: 73404,
          ),
        ).thenAnswer((_) async {
          // Simulate connectToNode persisting pre-dial consent for 73404, then
          // standalone localhost switching to Chain 99 before frontier RPC!
          await NodeUtils.setAcceptedStandaloneLocalhostChainId(
            73404,
            clientChainId: 1,
            prefs: prefs,
          );
          frontierChainId = 99;
          return true;
        });

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(const NodeManagementNodeSelected(node: kEmbeddedNode))
          ..add(
            const NodeManagementConfirmNodeRequested(
              successTitle: 'Connected',
              successDetails: 'Connected',
              connectionUnavailableMessage: 'Unavailable',
              connectionFailedTitle: 'Failed',
            ),
          );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.pendingChainIdMismatch?.nodeChainId, 73404);

        bloc.add(
          const NodeManagementChainIdMismatchResolved(
            proceed: true,
            connectionFailedTitle: 'Failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        verify(
          () => repository.connectToNode(
            kEmbeddedNode,
            allowChainMismatchReuse: true,
            approvedMismatchChainId: 73404,
          ),
        ).called(1);
        expect(bloc.state.pendingChainIdMismatch?.nodeChainId, 99);
        expect(NodeUtils.acceptedStandaloneLocalhostChainId, isNull);
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            73404,
            clientChainId: 1,
            prefs: prefs,
          ),
          isFalse,
        );
        expect(
          NodeUtils.isStandaloneLocalhostChainAccepted(
            99,
            clientChainId: 1,
            prefs: prefs,
          ),
          isFalse,
        );
      },
    );

    test(
      'restarting wipe aborts before disconnecting or deleting sync data when '
      'fresh config inspection detects unapproved standalone config',
      () async {
        currentNode = kEmbeddedNode;
        clientChainId = 73404;
        frontierChainId = 73404;
        kNodeChainId = 73404;
        chainStatuses[73404] = const EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          effectiveGenesisFilePath: '/znn/chains/chain-73404/genesis.json',
        );

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);
        expect(
          bloc.state.embeddedExternalConfig.requiresConfirmationBeforeRewrite,
          isFalse,
        );

        // Mutate config status to require external config approval right before
        // wipe executes!
        chainStatuses[73404] = const EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          effectiveGenesisFilePath: '/znn/chains/chain-73404/genesis.json',
          externalConfig: EmbeddedNodeExternalConfigInfo(
            configExists: true,
            hasProducerSection: true,
          ),
        );

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 73404,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        verifyNever(() => repository.disconnectFromNode());
        verifyNever(() => repository.stopEmbeddedNode());
        verifyNever(() => repository.stopHtlcSwapSync());
        verifyNever(
          () => repository.incrementHtlcWipeGeneration(
            chainId: any(named: 'chainId'),
          ),
        );
        verifyNever(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeExternalConfigProtected,
            ),
            'Wipe failed',
          ),
        ).called(1);
        expect(
          bloc.state.embeddedExternalConfig.requiresConfirmationBeforeRewrite,
          isTrue,
        );
        expect(bloc.state.isWipingEmbeddedNode, isFalse);
        expect(bloc.state.isDisconnected, isFalse);
      },
    );

    test(
      'wipe rejects Chain 1 when standalone config specifies custom DataPath '
      'before disconnecting or incrementing wipe generation',
      () async {
        chainStatuses[1] = const EmbeddedNodeChainStatus(
          chainId: 1,
          dataPath: '/znn',
          externalConfig: EmbeddedNodeExternalConfigInfo(
            configExists: true,
            customDataPath: '/mnt/nvme/znn',
          ),
        );

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 1,
            successTitle: 'Wiped',
            successDetails: 'Resyncing',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        verifyNever(() => repository.disconnectFromNode());
        verifyNever(
          () => repository.incrementHtlcWipeGeneration(
            chainId: any(named: 'chainId'),
          ),
        );
        verifyNever(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
        verify(
          () => repository.reportError(
            isA<LocalizedSyriusException>().having(
              (LocalizedSyriusException e) => e.code,
              'code',
              SyriusErrorCode.embeddedNodeCustomDataPathWipeBlocked,
            ),
            'Wipe failed',
          ),
        ).called(1);
      },
    );

    test(
      'restarting wipe aborts before disconnecting or deleting sync data when '
      'genesis becomes missing or invalid, while wipe-only still wipes cleanly',
      () async {
        currentNode = kEmbeddedNode;
        clientChainId = 73404;
        frontierChainId = 73404;
        kNodeChainId = 73404;
        chainStatuses[73404] = const EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          effectiveGenesisFilePath: '/znn/chains/chain-73404/genesis.json',
          isGenesisAutoDetected: true,
        );

        final NodeManagementBloc bloc = buildBloc();
        addTearDown(bloc.close);
        expect(bloc.state.embeddedNodeConfigError, isNull);
        expect(
          bloc.state.effectiveEmbeddedGenesisPath,
          '/znn/chains/chain-73404/genesis.json',
        );
        expect(bloc.state.isEmbeddedGenesisAutoDetected, isTrue);

        // Genesis becomes missing/invalid right before the restarting wipe runs
        // (for example, deleted while the Wipe & resync dialog was open).
        final EmbeddedNodeGenesisRequiredException missingGenesisError =
            EmbeddedNodeGenesisRequiredException(
              chainId: 73404,
              defaultGenesisPath: '/znn/chains/chain-73404/genesis.json',
            );
        chainStatuses[73404] = EmbeddedNodeChainStatus(
          chainId: 73404,
          dataPath: '/znn/chains/chain-73404',
          configError: missingGenesisError,
        );

        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 73404,
            successTitle: 'Chain 73404 data wiped; resyncing from genesis',
            successDetails: 'Cleared',
            wipedOnlySuccessTitle: 'Chain 73404 sync data wiped',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        verifyNever(() => repository.disconnectFromNode());
        verifyNever(() => repository.stopEmbeddedNode());
        verifyNever(() => repository.stopHtlcSwapSync());
        verifyNever(
          () => repository.incrementHtlcWipeGeneration(
            chainId: any(named: 'chainId'),
          ),
        );
        verifyNever(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: any(named: 'chainId'),
            disconnectActiveWebSocket: any(named: 'disconnectActiveWebSocket'),
          ),
        );
        verifyNever(() => repository.addNotification(any()));
        verify(
          () => repository.reportError(missingGenesisError, 'Wipe failed'),
        ).called(1);
        expect(bloc.state.embeddedNodeConfigError, missingGenesisError);
        expect(bloc.state.effectiveEmbeddedGenesisPath, isNull);
        expect(bloc.state.isEmbeddedGenesisAutoDetected, isFalse);
        expect(bloc.state.isWipingEmbeddedNode, isFalse);
        expect(bloc.state.isDisconnected, isFalse);
        expect(bloc.state.nodeConfirmedNonce, 0);

        // Operation guard must have been released: a subsequent confirmed
        // wipe-only request (restartAfterWipe: false) with invalid genesis
        // MUST still disconnect, stop, increment wipe generation, and wipe
        // sync data cleanly!
        bloc.add(
          const NodeManagementWipeEmbeddedNodeRequested(
            chainId: 73404,
            restartAfterWipe: false,
            successTitle: 'Chain 73404 data wiped; resyncing from genesis',
            successDetails: 'Cleared',
            wipedOnlySuccessTitle: 'Chain 73404 sync data wiped',
            connectionUnavailableMessage: 'Unavailable',
            errorTitle: 'Wipe failed',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        verify(() => repository.disconnectFromNode()).called(1);
        verify(() => repository.stopEmbeddedNode()).called(1);
        verify(
          () => repository.incrementHtlcWipeGeneration(chainId: 73404),
        ).called(1);
        verify(
          () => repository.wipeEmbeddedNodeChainData(
            chainId: 73404,
            disconnectActiveWebSocket: true,
          ),
        ).called(1);
        verifyNever(
          () => repository.connectToNode(
            kEmbeddedNode,
            requireBundledLaunch: any(named: 'requireBundledLaunch'),
          ),
        );
        final VerificationResult notifyCall = verify(
          () => repository.addNotification(captureAny()),
        )..called(1);
        expect(
          (notifyCall.captured.single as WalletNotification).title,
          'Chain 73404 sync data wiped',
        );
        expect(bloc.state.isWipingEmbeddedNode, isFalse);
        expect(bloc.state.isDisconnected, isTrue);
        expect(bloc.state.embeddedNodeConfigError, missingGenesisError);
      },
    );
  });

  group(
    'DefaultNodeManagementRepository per-chain embedded node orchestration',
    () {
      late Directory tempRoot;
      late bool originalEmbeddedRunning;
      late int? originalEmbeddedChainId;
      late String? originalCurrentNode;

      setUp(() async {
        tempRoot = await Directory.systemTemp.createTemp(
          'syrius_repo_embedded_chain_',
        );
        originalEmbeddedRunning = kEmbeddedNodeRunning;
        originalEmbeddedChainId = kEmbeddedNodeChainId;
        originalCurrentNode = kCurrentNode;
        kEmbeddedNodeRunning = false;
        kEmbeddedNodeChainId = null;
        kCurrentNode = null;
        NodeUtils.resetWebSocketCallbackStateForTesting();
      });

      tearDown(() async {
        NodeUtils.resetWebSocketCallbackStateForTesting();
        kEmbeddedNodeRunning = originalEmbeddedRunning;
        kEmbeddedNodeChainId = originalEmbeddedChainId;
        kCurrentNode = originalCurrentNode;
        if (tempRoot.existsSync()) {
          await tempRoot.delete(recursive: true);
        }
      });

      test(
        'connectToNode(kEmbeddedNode) stops running embedded node when '
        'switching chains, prepares config.json, and starts new chain',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 73404;

          final String genesisPath =
              EmbeddedNodeStorage.defaultGenesisPathForChainId(
                73404,
                rootDir: tempRoot,
              );
          writeValidGoZenonGenesisFile(genesisPath, chainId: 73404);

          // Simulate embedded node previously running on Chain 1.
          kEmbeddedNodeRunning = true;
          kEmbeddedNodeChainId = 1;

          final List<String> events = <String>[];
          int establishCalls = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    const NodeChainProbeResult.unreachable(),
                closeEmbeddedNode: () async {
                  events.add('close');
                  kEmbeddedNodeRunning = false;
                  kEmbeddedNodeChainId = null;
                },
                wakelock: fakeWakelock(events),
                spawnEmbeddedNode: () async {
                  events.add('spawn');
                },
                establishConnection: (_) async {
                  establishCalls += 1;
                  return establishCalls >= 1;
                },
                embeddedConnectTimeout: const Duration(milliseconds: 50),
                embeddedConnectPollInterval: const Duration(milliseconds: 5),
              );

          final bool connected = await repository.connectToNode(kEmbeddedNode);
          expect(connected, isTrue);
          expect(events, <String>['close', 'spawn', 'enable']);
          expect(kEmbeddedNodeRunning, isTrue);
          expect(kEmbeddedNodeChainId, 73404);

          final Map<String, dynamic> config =
              json.decode(
                    File(
                      path.join(tempRoot.path, 'config.json'),
                    ).readAsStringSync(),
                  )
                  as Map<String, dynamic>;
          expect(
            config['DataPath'],
            EmbeddedNodeStorage.dataPathForChainId(73404, rootDir: tempRoot),
          );
          expect(
            config['GenesisFile'],
            path.normalize(File(genesisPath).resolveSymbolicLinksSync()),
          );
        },
      );

      test('connectToNode(kEmbeddedNode) releases the wakelock when the new '
          'embedded node never accepts a connection', () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kChainIdKey] = 1;
        final List<String> calls = <String>[];
        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository(
              prefsService: prefs,
              capabilities: const RuntimePlatformCapabilities.macOS(),
              embeddedRootDir: tempRoot,
              probeNodeChainIdentifier: (_) async =>
                  const NodeChainProbeResult.unreachable(),
              wakelock: fakeWakelock(calls),
              spawnEmbeddedNode: () async {},
              establishConnection: (_) async => false,
              embeddedConnectTimeout: const Duration(milliseconds: 20),
              embeddedConnectPollInterval: const Duration(milliseconds: 5),
            );

        expect(await repository.connectToNode(kEmbeddedNode), isFalse);
        await pumpEventQueue();
        expect(calls, <String>['enable', 'disable']);
      });

      test('connectToNode(kEmbeddedNode) throws missing-genesis exception for '
          'custom chain when localhost is unreachable without stopping or '
          'spawning', () async {
        final _InMemorySharedPrefsService prefs = _InMemorySharedPrefsService();
        prefs.store[kChainIdKey] = 73404;

        int spawns = 0;
        final DefaultNodeManagementRepository repository =
            DefaultNodeManagementRepository(
              prefsService: prefs,
              capabilities: const RuntimePlatformCapabilities.macOS(),
              embeddedRootDir: tempRoot,
              probeNodeChainIdentifier: (_) async =>
                  const NodeChainProbeResult.unreachable(),
              spawnEmbeddedNode: () async => spawns += 1,
              establishConnection: (_) async => false,
            );

        await expectLater(
          () => repository.connectToNode(kEmbeddedNode),
          throwsA(isA<EmbeddedNodeGenesisRequiredException>()),
        );
        expect(spawns, 0);
        expect(kEmbeddedNodeRunning, isFalse);
        expect(kEmbeddedNodeChainId, isNull);
      });

      test(
        'ordinary connectToNode(kEmbeddedNode) reuses a standalone Chain 73404 '
        'localhost node without requiring local genesis or touching '
        'config.json',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 73404;

          int spawns = 0;
          final List<String> connectedUrls = <String>[];
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    const NodeChainProbeResult.probed(73404),
                spawnEmbeddedNode: () async => spawns += 1,
                establishConnection: (String url) async {
                  connectedUrls.add(url);
                  return true;
                },
              );

          final bool connected = await repository.connectToNode(kEmbeddedNode);
          expect(connected, isTrue);
          expect(connectedUrls, <String>[kLocalhostDefaultNodeUrl]);
          expect(spawns, 0);
          expect(kEmbeddedNodeRunning, isFalse);
          expect(
            File(path.join(tempRoot.path, 'config.json')).existsSync(),
            isFalse,
          );
        },
      );

      test(
        'ordinary connectToNode(kEmbeddedNode) refuses wrong-chain localhost '
        'unless allowChainMismatchReuse is true',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 73404;

          int spawns = 0;
          int establishCalls = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    const NodeChainProbeResult.probed(1),
                spawnEmbeddedNode: () async => spawns += 1,
                establishConnection: (_) async {
                  establishCalls += 1;
                  return true;
                },
              );

          await expectLater(
            () => repository.connectToNode(kEmbeddedNode),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeChainIdMismatch,
              ),
            ),
          );
          expect(establishCalls, 0);
          expect(spawns, 0);

          final bool connectedOnOverride = await repository.connectToNode(
            kEmbeddedNode,
            allowChainMismatchReuse: true,
          );
          expect(connectedOnOverride, isTrue);
          expect(establishCalls, 1);
          expect(spawns, 0);
        },
      );

      test(
        'connectToNode(kEmbeddedNode, requireBundledLaunch: true) rejects an '
        'external localhost listener on the same Chain ID with '
        'embeddedNodePortInUse instead of reusing or spawning',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 1;

          int spawns = 0;
          int establishCalls = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    const NodeChainProbeResult.probed(1),
                spawnEmbeddedNode: () async => spawns += 1,
                establishConnection: (_) async {
                  establishCalls += 1;
                  return true;
                },
              );

          await expectLater(
            () => repository.connectToNode(
              kEmbeddedNode,
              requireBundledLaunch: true,
            ),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodePortInUse,
              ),
            ),
          );
          expect(spawns, 0);
          expect(establishCalls, 0);
          expect(kEmbeddedNodeRunning, isFalse);
          expect(
            File(path.join(tempRoot.path, 'config.json')).existsSync(),
            isFalse,
          );
        },
      );

      test(
        'connectToNode(kEmbeddedNode) neither duplicates nor stops an '
        'already-running Chain 1 isolate when reconnect dial fails',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 1;

          kEmbeddedNodeRunning = true;
          kEmbeddedNodeChainId = 1;

          int spawns = 0;
          int closes = 0;
          int establishCalls = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    const NodeChainProbeResult.unreachable(),
                closeEmbeddedNode: () async => closes += 1,
                spawnEmbeddedNode: () async => spawns += 1,
                establishConnection: (_) async {
                  establishCalls += 1;
                  return false;
                },
              );

          final bool connected = await repository.connectToNode(kEmbeddedNode);
          expect(connected, isFalse);
          expect(establishCalls, 1);
          expect(spawns, 0);
          expect(closes, 0);
          expect(kEmbeddedNodeRunning, isTrue);
          expect(kEmbeddedNodeChainId, 1);
        },
      );

      test(
        'wipeEmbeddedNodeChainData stops running embedded node before wiping '
        'only allowlisted files for the target chain',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          kEmbeddedNodeRunning = true;
          kEmbeddedNodeChainId = 1;

          final File nomDb = File(path.join(tempRoot.path, 'nom', 'ldb'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('chain1-data');
          final File walletFile = File(path.join(tempRoot.path, 'wallet', 'w'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('keep');

          int closes = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                closeEmbeddedNode: () async {
                  closes += 1;
                  kEmbeddedNodeRunning = false;
                  kEmbeddedNodeChainId = null;
                },
              );

          await repository.wipeEmbeddedNodeChainData(
            chainId: 1,
            disconnectActiveWebSocket: true,
          );

          expect(closes, 1);
          expect(kEmbeddedNodeRunning, isFalse);
          expect(nomDb.existsSync(), isFalse);
          expect(walletFile.existsSync(), isTrue);
        },
      );

      test(
        'wipeEmbeddedNodeChainData with disconnectActiveWebSocket=false '
        'leaves an active standalone localhost WebSocket completely untouched',
        () async {
          final Zenon? originalZenon = zenon;
          addTearDown(() => zenon = originalZenon);

          final _MockZenon mockZenon = _MockZenon();
          final _MockWsClient mockWs = _MockWsClient();
          when(() => mockZenon.wsClient).thenReturn(mockWs);
          when(mockWs.status).thenReturn(WebsocketStatus.running);
          when(mockWs.isClosed).thenReturn(false);
          when(() => mockWs.url).thenReturn(kLocalhostDefaultNodeUrl);
          when(mockWs.stop).thenReturn(null);

          zenon = mockZenon;
          kCurrentNode = kLocalhostDefaultNodeUrl;
          kEmbeddedNodeRunning = false;

          final File nomDb = File(path.join(tempRoot.path, 'nom', 'ldb'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('stale-embedded-data');

          final int sessionGenBefore = NodeUtils.webSocketSessionGeneration;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: _InMemorySharedPrefsService(),
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
              );

          await repository.wipeEmbeddedNodeChainData(
            chainId: 1,
            disconnectActiveWebSocket: false,
          );

          expect(nomDb.existsSync(), isFalse);
          expect(NodeUtils.webSocketSessionGeneration, sessionGenBefore);
          verifyNever(mockWs.stop);
        },
      );

      test(
        'wipeEmbeddedNodeChainData refuses to wipe live DB files while '
        'embedded node stop is pending/timed out and wipes after isolate exits',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          final StreamController<dynamic> stoppedController =
              StreamController<dynamic>.broadcast();
          addTearDown(stoppedController.close);

          kEmbeddedNodeRunning = true;
          kEmbeddedNodeChainId = 1;

          final File nomDb = File(path.join(tempRoot.path, 'nom', 'ldb'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('live-chain1-db');

          // Simulate an embedded stop that times out while libznn is still
          // running.
          await NodeUtils.closeEmbeddedNode(
            capabilities: const RuntimePlatformCapabilities.macOS(),
            wakelock: fakeWakelock(),
            embeddedStoppedStream: stoppedController.stream,
            stopNode: () => true,
            stopTimeout: const Duration(milliseconds: 15),
          );
          expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
          expect(kEmbeddedNodeRunning, isTrue);
          expect(kEmbeddedNodeChainId, 1);

          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                embeddedStopWaitTimeout: const Duration(milliseconds: 20),
              );

          await expectLater(
            () => repository.wipeEmbeddedNodeChainData(
              chainId: 1,
              disconnectActiveWebSocket: true,
            ),
            throwsA(
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.embeddedNodeStillStopping,
              ),
            ),
          );
          // Live DB files must remain untouched while isolate is stopping.
          expect(nomDb.existsSync(), isTrue);

          // Once the isolate reports exit, wipe succeeds cleanly.
          stoppedController.add(null);
          await Future<void>.delayed(Duration.zero);
          expect(NodeUtils.isEmbeddedNodeStopPending, isFalse);
          expect(kEmbeddedNodeRunning, isFalse);
          expect(kEmbeddedNodeChainId, isNull);

          await repository.wipeEmbeddedNodeChainData(
            chainId: 1,
            disconnectActiveWebSocket: true,
          );
          expect(nomDb.existsSync(), isFalse);
        },
      );

      test(
        'connectToNode(kEmbeddedNode) switching chains refuses to spawn a '
        'second isolate when stopping the previous chain times out',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 73404;

          final String genesisPath =
              EmbeddedNodeStorage.defaultGenesisPathForChainId(
                73404,
                rootDir: tempRoot,
              );
          writeValidGoZenonGenesisFile(genesisPath, chainId: 73404);

          final StreamController<dynamic> stoppedController =
              StreamController<dynamic>.broadcast();
          addTearDown(stoppedController.close);

          kEmbeddedNodeRunning = true;
          kEmbeddedNodeChainId = 1;

          int spawns = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    const NodeChainProbeResult.unreachable(),
                closeEmbeddedNode: () async {
                  await NodeUtils.closeEmbeddedNode(
                    capabilities: const RuntimePlatformCapabilities.macOS(),
                    wakelock: fakeWakelock(),
                    embeddedStoppedStream: stoppedController.stream,
                    stopNode: () => true,
                    stopTimeout: const Duration(milliseconds: 15),
                  );
                },
                spawnEmbeddedNode: () async => spawns += 1,
                establishConnection: (_) async => true,
                embeddedConnectTimeout: const Duration(milliseconds: 50),
                embeddedConnectPollInterval: const Duration(milliseconds: 5),
              );

          final bool connected = await repository.connectToNode(kEmbeddedNode);
          expect(connected, isFalse);
          expect(spawns, 0);
          expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);
          expect(kEmbeddedNodeRunning, isTrue);
          expect(kEmbeddedNodeChainId, 1);
        },
      );

      test(
        'connectToNode(kEmbeddedNode) throws embeddedNodePortInUse without '
        'touching config.json or spawning when localhost reports portOccupied',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 73404;

          final String genesisPath =
              EmbeddedNodeStorage.defaultGenesisPathForChainId(
                73404,
                rootDir: tempRoot,
              );
          writeValidGoZenonGenesisFile(genesisPath, chainId: 73404);

          int spawns = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    const NodeChainProbeResult.portOccupied(latencyMs: 2),
                spawnEmbeddedNode: () async => spawns += 1,
                establishConnection: (_) async => true,
              );

          for (final bool requireBundled in const <bool>[false, true]) {
            await expectLater(
              () => repository.connectToNode(
                kEmbeddedNode,
                requireBundledLaunch: requireBundled,
              ),
              throwsA(
                isA<LocalizedSyriusException>().having(
                  (LocalizedSyriusException e) => e.code,
                  'code',
                  SyriusErrorCode.embeddedNodePortInUse,
                ),
              ),
            );
            expect(spawns, 0);
            expect(
              File(path.join(tempRoot.path, 'config.json')).existsSync(),
              isFalse,
            );
          }
        },
      );

      test(
        'stopHtlcSwapSync awaits an already-draining HtlcSwapSyncService.stop '
        'even when isRunning is false and returns false',
        () async {
          final _MockHtlcSwapSyncService mockSync = _MockHtlcSwapSyncService();
          final Completer<void> drainCompleter = Completer<void>();
          when(() => mockSync.isRunning).thenReturn(false);
          when(mockSync.stop).thenAnswer((_) => drainCompleter.future);

          if (sl.isRegistered<HtlcSwapSyncService>()) {
            await sl.unregister<HtlcSwapSyncService>();
          }
          sl.registerSingleton<HtlcSwapSyncService>(mockSync);
          addTearDown(() async {
            if (sl.isRegistered<HtlcSwapSyncService>()) {
              await sl.unregister<HtlcSwapSyncService>();
            }
          });

          final DefaultNodeManagementRepository repo =
              DefaultNodeManagementRepository(
                prefsService: _InMemorySharedPrefsService(),
              );

          bool completed = false;
          final Future<bool> stopFuture = repo.stopHtlcSwapSync().then((
            bool wasRunning,
          ) {
            completed = true;
            return wasRunning;
          });

          await Future<void>.delayed(const Duration(milliseconds: 15));
          expect(completed, isFalse);
          verify(mockSync.stop).called(1);

          drainCompleter.complete();
          expect(await stopFuture, isFalse);
          expect(completed, isTrue);
        },
      );

      test(
        'connectToNode(kEmbeddedNode) with approvedMismatchChainId rejects a '
        'different unapproved probed chain without persisting consent',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kChainIdKey] = 1;
          addTearDown(
            () => NodeUtils.clearAcceptedStandaloneLocalhostChainId(
              prefs: prefs,
            ),
          );

          int probedChain = 99;
          int establishCalls = 0;
          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
                probeNodeChainIdentifier: (_) async =>
                    NodeChainProbeResult.probed(probedChain),
                establishConnection: (_) async {
                  establishCalls += 1;
                  return true;
                },
              );

          // User approved Chain 73404, but localhost switched to Chain 99 ->
          // MUST fail with embeddedNodeChainIdMismatch and NOT save consent!
          await expectLater(
            () => repository.connectToNode(
              kEmbeddedNode,
              allowChainMismatchReuse: true,
              approvedMismatchChainId: 73404,
            ),
            throwsA(
              isA<LocalizedSyriusException>()
                  .having(
                    (LocalizedSyriusException e) => e.code,
                    'code',
                    SyriusErrorCode.embeddedNodeChainIdMismatch,
                  )
                  .having(
                    (LocalizedSyriusException e) =>
                        e.arguments['actualChainId'],
                    'actualChainId',
                    99,
                  ),
            ),
          );
          expect(establishCalls, 0);
          expect(
            NodeUtils.isStandaloneLocalhostChainAccepted(
              99,
              clientChainId: 1,
              prefs: prefs,
            ),
            isFalse,
          );
          expect(
            prefs.store[kAcceptedStandaloneLocalhostChainConsentKey],
            isNull,
          );

          // When localhost reports the approved Chain 73404, connect succeeds
          // and persists consent for 73404.
          probedChain = 73404;
          final bool connected = await repository.connectToNode(
            kEmbeddedNode,
            allowChainMismatchReuse: true,
            approvedMismatchChainId: 73404,
          );
          expect(connected, isTrue);
          expect(establishCalls, 1);
          expect(
            NodeUtils.isStandaloneLocalhostChainAccepted(
              73404,
              clientChainId: 1,
              prefs: prefs,
            ),
            isTrue,
          );
        },
      );

      test(
        'saveSelectedNode clears localhost consent BEFORE saving '
        'kSelectedNodeKey so a clear failure never overwrites kSelectedNodeKey',
        () async {
          final _InMemorySharedPrefsService prefs =
              _InMemorySharedPrefsService();
          prefs.store[kSelectedNodeKey] = kEmbeddedNode;
          prefs.store[kChainIdKey] = 1;
          await NodeUtils.setAcceptedStandaloneLocalhostChainId(
            73404,
            clientChainId: 1,
            prefs: prefs,
          );
          addTearDown(() async {
            prefs.onPut = null;
            await NodeUtils.clearAcceptedStandaloneLocalhostChainId(
              prefs: prefs,
            );
          });

          prefs.onPut = (String key, dynamic value) async {
            if (key == kAcceptedStandaloneLocalhostChainConsentKey) {
              throw StateError('consent clear failed');
            }
          };

          final DefaultNodeManagementRepository repository =
              DefaultNodeManagementRepository(
                prefsService: prefs,
                capabilities: const RuntimePlatformCapabilities.macOS(),
                embeddedRootDir: tempRoot,
              );

          await expectLater(
            () => repository.saveSelectedNode('wss://remote.example:35998'),
            throwsStateError,
          );
          expect(prefs.store[kSelectedNodeKey], kEmbeddedNode);
        },
      );
    },
  );
}
