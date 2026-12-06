import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/auto_receive_tx.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/node_management/node_management.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class MockNodeManagementRepository extends Mock
    implements NodeManagementRepository {}

class MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class FakeWalletNotification extends Fake implements WalletNotification {}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeWalletNotification());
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
      when(() => repository.isConnectedToNode(any())).thenAnswer((
        Invocation inv,
      ) {
        if (disconnectedOverride) {
          return false;
        }
        final String node = inv.positionalArguments.first as String;
        return (connectedNodeOverride ?? currentNode) == node;
      });
      when(() => repository.connectToNode(any())).thenAnswer((
        Invocation inv,
      ) async {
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
        ),
      ).thenAnswer((_) async {});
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
        when(() => repository.probeNodeChainId(customNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(73404),
        );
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
        when(() => repository.probeNodeChainId(customNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(73404),
        );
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
        when(() => repository.probeNodeChainId(customNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.unreachable(),
        );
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

    test(
      'discards stale NodeManagementChainIdLoaded result if a node switch '
      'commits while the RPC is in flight',
      () async {
        nodes = <String>[kEmbeddedNode, customNode];
        clientChainId = 73404;
        kNodeChainId = 1;
        final Completer<int?> staleLoad = Completer<int?>();
        when(
          () => repository.getNodeChainId(),
        ).thenAnswer((_) => staleLoad.future);
        when(() => repository.probeNodeChainId(customNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(73404),
        );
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
      },
    );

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
        when(() => repository.probeNodeChainId(customNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(73404),
        );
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
        when(() => repository.probeNodeChainId(customNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(1),
        );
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

    test(
      'waits for in-flight embedded node stop before probing or connecting '
      'when immediately switching back to kEmbeddedNode',
      () async {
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
      },
    );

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
        when(() => repository.probeNodeChainId(kEmbeddedNode)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(73404),
        );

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

    setUp(() {
      originalZenon = zenon;
      originalEmbeddedNodeRunning = kEmbeddedNodeRunning;
      NodeUtils.resetWebSocketCallbackStateForTesting();
    });

    tearDown(() {
      NodeUtils.resetWebSocketCallbackStateForTesting();
      zenon = originalZenon;
      kEmbeddedNodeRunning = originalEmbeddedNodeRunning;
    });

    test(
      'stops tentatively started embedded isolate if second dial throws or '
      'returns false, and keeps it running on success',
      () async {
        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(mockWs.status).thenReturn(WebsocketStatus.stopped);
        when(mockWs.stop).thenReturn(null);
        zenon = mockZenon;

        // Case 1: second dial throws -> must stop newly spawned isolate and
        // rethrow the original error.
        int dialCalls = 0;
        int spawnCalls = 0;
        int closeCalls = 0;
        when(
          () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
        ).thenAnswer((_) async {
          dialCalls += 1;
          if (dialCalls == 1) {
            return false;
          }
          throw StateError('handshake boom');
        });

        final DefaultNodeManagementRepository throwingRepo =
            DefaultNodeManagementRepository(
              capabilities: const RuntimePlatformCapabilities.macOS(),
              embeddedConnectionDelay: Duration.zero,
              spawnEmbeddedNode: () async => spawnCalls += 1,
              closeEmbeddedNode: () async {
                closeCalls += 1;
                kEmbeddedNodeRunning = false;
              },
            );

        await expectLater(
          () => throwingRepo.connectToNode(kEmbeddedNode),
          throwsStateError,
        );
        expect(spawnCalls, 1);
        expect(closeCalls, 1);
        expect(kEmbeddedNodeRunning, isFalse);

        // Case 2: second dial returns true -> keeps spawned isolate running.
        dialCalls = 0;
        spawnCalls = 0;
        closeCalls = 0;
        when(
          () => mockWs.initialize(kLocalhostDefaultNodeUrl, retry: false),
        ).thenAnswer((_) async {
          dialCalls += 1;
          return dialCalls == 2;
        });

        final bool ok = await throwingRepo.connectToNode(kEmbeddedNode);
        expect(ok, isTrue);
        expect(spawnCalls, 1);
        expect(closeCalls, 0);
        expect(kEmbeddedNodeRunning, isTrue);
      },
    );

    test(
      'connectToNode(kEmbeddedNode) waits for pending embedded stop before '
      'dialing and returns false if stop times out',
      () async {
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
          isWakelockEnabled: () async => false,
          disableWakelock: () async {},
          embeddedStoppedStream: stoppedController.stream,
          stopNode: () => true,
          stopTimeout: const Duration(milliseconds: 15),
        );
        expect(NodeUtils.isEmbeddedNodeStopPending, isTrue);

        final DefaultNodeManagementRepository repo =
            DefaultNodeManagementRepository(
              capabilities: const RuntimePlatformCapabilities.macOS(),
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
      },
    );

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
          isWakelockEnabled: () async => false,
          disableWakelock: () async {},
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

    test(
      'DefaultNodeManagementRepository.saveSelectedNode publishes node and '
      'verified chain ID atomically without emitting a mixed (newNode, '
      'oldChainId) snapshot',
      () async {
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

        final List<NodeConnectionSnapshot> snapshots =
            <NodeConnectionSnapshot>[];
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
      },
    );

    test(
      'NodeManagementBloc._finalizeNodeSwitch publishes switched node and '
      'verified chain ID atomically in a single connectionStateListenable '
      'notification',
      () async {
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
          () => prefs.get(
            kAutoReceiveKey,
            defaultValue: kAutoReceiveDefaultValue,
          ),
        ).thenReturn(true);

        final DefaultNodeManagementRepository defaultRepo =
            DefaultNodeManagementRepository(prefsService: prefs);
        final MockNodeManagementRepository repo =
            MockNodeManagementRepository();
        String activeNode = nodeA;
        when(repo.shuffleCommunityNodes).thenReturn(null);
        when(repo.getAvailableNodes).thenReturn(<String>[nodeA, nodeB]);
        when(
          () => repo.getCurrentNode(fallback: any(named: 'fallback')),
        ).thenAnswer((_) => activeNode);
        when(repo.getClientChainId).thenReturn(73404);
        when(repo.getAutoReceive).thenReturn(true);
        when(() => repo.probeNodeChainId(nodeB)).thenAnswer(
          (_) async => const NodeChainProbeResult.probed(73404),
        );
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

        final List<NodeConnectionSnapshot> snapshots =
            <NodeConnectionSnapshot>[];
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
      },
    );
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
}
