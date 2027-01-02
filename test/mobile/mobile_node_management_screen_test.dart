import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations_en.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/redesign.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';

class _MockNodeManagementBloc
    extends MockBloc<NodeManagementEvent, NodeManagementState>
    implements NodeManagementBloc {}

void main() {
  const String nodeA = 'wss://my.hc1node.com:35998';
  const String nodeB = 'wss://node.atsocy.com:35998';
  final Finder chainControl = find.byKey(const Key('mobile_chain_id_control'));
  final Finder customIdField = find.byKey(
    const Key('mobile_custom_chain_id_field'),
  );
  final Finder followNodeButton = find.byKey(
    const Key('mobile_chain_follow_node_button'),
  );

  setUpAll(() {
    registerFallbackValue(const NodeManagementNodeSelected(node: nodeA));
    registerFallbackValue(
      const NodeManagementConfirmNodeRequested(
        successTitle: 'Connected',
        successDetails: 'Connected',
        connectionUnavailableMessage: 'Unavailable',
        connectionFailedTitle: 'Failed',
      ),
    );
    registerFallbackValue(
      const NodeManagementConnectedChainIdSynced(chainId: 1),
    );
    registerFallbackValue(
      const NodeManagementChainIdChanged(
        newChainId: 1,
        successTitle: 'Changed',
        successDetails: 'Changed',
        errorTitle: 'Error',
      ),
    );
  });

  group('MobileNodeManagementScreen navigation ownership & reconnect', () {
    testWidgets(
      'blocks route pop while confirming node or chain ID, and restores pop '
      'once settled',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final StreamController<NodeManagementState> controller =
            StreamController<NodeManagementState>.broadcast();
        addTearDown(controller.close);

        final _MockNodeManagementBloc bloc = _MockNodeManagementBloc();
        const NodeManagementState busyConfirmState = NodeManagementState(
          nodes: <String>[nodeA, nodeB],
          selectedNode: nodeB,
          confirmedNode: nodeA,
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
          isConfirmingNode: true,
        );
        when(() => bloc.state).thenReturn(busyConfirmState);
        whenListen(bloc, controller.stream, initialState: busyConfirmState);
        when(() => bloc.isDefaultNode(any())).thenReturn(true);
        when(() => bloc.isCommunityNode(any())).thenReturn(false);

        final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              MobileNodeManagementScreen(bloc: bloc),
                        ),
                      );
                    },
                    child: const Text('Open Node Management'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Node Management'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(MobileNodeManagementScreen), findsOneWidget);

        // PopScope must veto maybePop while isConfirmingNode is true.
        expect(
          tester.widget<PopScope<dynamic>>(find.byType(PopScope)).canPop,
          isFalse,
        );
        await navKey.currentState!.maybePop();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(MobileNodeManagementScreen), findsOneWidget);

        // Back button must also be disabled while switching.
        final BackButton backButton = tester.widget<BackButton>(
          find.byType(BackButton),
        );
        expect(backButton.onPressed, isNull);

        // Still blocked when isConfirmingChainId is true.
        final NodeManagementState busyChainIdState = busyConfirmState.copyWith(
          isConfirmingNode: false,
          isConfirmingChainId: true,
        );
        when(() => bloc.state).thenReturn(busyChainIdState);
        controller.add(busyChainIdState);
        await tester.pump();
        expect(
          tester.widget<PopScope<dynamic>>(find.byType(PopScope)).canPop,
          isFalse,
        );
        await navKey.currentState!.maybePop();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(MobileNodeManagementScreen), findsOneWidget);

        // Once settled, route pop is allowed again.
        final NodeManagementState idleState = busyChainIdState.copyWith(
          isConfirmingChainId: false,
          confirmedNode: nodeB,
        );
        when(() => bloc.state).thenReturn(idleState);
        controller.add(idleState);
        await tester.pump();
        await tester.pump();
        expect(
          tester.widget<PopScope<dynamic>>(find.byType(PopScope)).canPop,
          isTrue,
        );

        await navKey.currentState!.maybePop();
        await tester.pumpAndSettle();
        expect(find.byType(MobileNodeManagementScreen), findsNothing);
      },
    );

    testWidgets(
      'shows Reconnect button and allows tapping confirmed node to reconnect '
      'when disconnected',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockNodeManagementBloc bloc = _MockNodeManagementBloc();
        const NodeManagementState disconnectedState = NodeManagementState(
          nodes: <String>[nodeA, nodeB],
          selectedNode: nodeA,
          confirmedNode: nodeA,
          clientChainId: 1,
          connectedNodeChainId: 1,
          autoReceive: true,
          isDisconnected: true,
        );
        when(() => bloc.state).thenReturn(disconnectedState);
        whenListen(
          bloc,
          const Stream<NodeManagementState>.empty(),
          initialState: disconnectedState,
        );
        when(() => bloc.isDefaultNode(any())).thenReturn(true);
        when(() => bloc.isCommunityNode(any())).thenReturn(false);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileNodeManagementScreen(bloc: bloc),
          ),
        );
        await tester.pumpAndSettle();

        // Dedicated Reconnect button is shown even when selectedNode equals
        // confirmedNode.
        final Finder reconnectButton = find.byKey(
          const Key('mobile_reconnect_node_button'),
        );
        expect(reconnectButton, findsOneWidget);

        await tester.tap(reconnectButton);
        await tester.pump();
        verify(
          () => bloc.add(any(that: isA<NodeManagementConfirmNodeRequested>())),
        ).called(1);

        // Tapping the confirmed node row while disconnected also dispatches
        // reconnect.
        await tester.tap(find.text(nodeA).last);
        await tester.pump();
        verify(
          () => bloc.add(any(that: isA<NodeManagementConfirmNodeRequested>())),
        ).called(1);
      },
    );

    test(
      'validateMobileNodeUrl accepts case-insensitive wss:// and rejects '
      'loopback ws:// URLs',
      () {
        final AppLocalizations l10n = AppLocalizationsEn();
        expect(
          validateMobileNodeUrl('WSS://my.hc1node.com:35998', l10n: l10n),
          isNull,
        );
        expect(
          validateMobileNodeUrl('Wss://my.hc1node.com:35998', l10n: l10n),
          isNull,
        );
        expect(
          validateMobileNodeUrl('ws://localhost:35998', l10n: l10n),
          l10n.nodeUrlMustUseWss,
        );
        expect(
          validateMobileNodeUrl('ws://[::1]:35998', l10n: l10n),
          l10n.nodeUrlMustUseWss,
        );
      },
    );

    testWidgets(
      'syncs live NodeUtils chain ID, surfaces dual chain mismatch UI, '
      'redacts credentialed URLs, and dispatches client chain ID changes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _MockNodeManagementBloc bloc = _MockNodeManagementBloc();
        const String credentialedNode = 'wss://user:secret@my.hc1node.com:35998';
        const NodeManagementState mismatchState = NodeManagementState(
          nodes: <String>[credentialedNode, nodeB],
          selectedNode: credentialedNode,
          confirmedNode: credentialedNode,
          clientChainId: 1,
          connectedNodeChainId: 3,
          autoReceive: true,
        );
        when(() => bloc.state).thenReturn(mismatchState);
        whenListen(
          bloc,
          const Stream<NodeManagementState>.empty(),
          initialState: mismatchState,
        );
        when(() => bloc.isDefaultNode(any())).thenReturn(true);
        when(() => bloc.isCommunityNode(any())).thenReturn(false);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileNodeManagementScreen(bloc: bloc),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        // Credentialed URL must be redacted before display.
        expect(find.textContaining('secret'), findsNothing);
        expect(find.text('wss://my.hc1node.com:35998'), findsWidgets);

        // Dual Chain ID and mismatch warning banner are visible.
        expect(
          find.byKey(const Key('mobile_node_chain_mismatch_banner')),
          findsOneWidget,
        );
        expect(find.text('Chain 3 · Client 1'), findsOneWidget);

        // Publishing a live NodeUtils chain ID update dispatches sync event.
        final NodeConnectionSnapshot prev =
            NodeUtils.connectionStateListenable.value;
        addTearDown(
          () => NodeUtils.setCurrentNodeAndChainId(
            prev.currentNode,
            connectedNodeChainId: prev.connectedNodeChainId,
          ),
        );
        NodeUtils.setCurrentNodeAndChainId(
          nodeA,
          connectedNodeChainId: 5,
        );
        await tester.pump();
        verify(
          () => bloc.add(
            const NodeManagementConnectedChainIdSynced(chainId: 5),
          ),
        ).called(1);

        // Tapping Follow node (3) dispatches NodeManagementChainIdChanged(3).
        final Finder followNodeBtn = find.byKey(
          const Key('mobile_chain_follow_node_button'),
        );
        await tester.scrollUntilVisible(
          followNodeBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(followNodeBtn);
        await tester.pump();
        verify(
          () => bloc.add(
            any(
              that: isA<NodeManagementChainIdChanged>().having(
                (NodeManagementChainIdChanged e) => e.newChainId,
                'newChainId',
                3,
              ),
            ),
          ),
        ).called(1);
      },
    );

    group('chain identifier card', () {
      Future<_MockNodeManagementBloc> pumpCard(
        WidgetTester tester, {
        required int clientChainId,
        required int connectedNodeChainId,
      }) async {
        tester.view.physicalSize = const Size(390, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final NodeManagementState state = NodeManagementState(
          nodes: const <String>[nodeA],
          selectedNode: nodeA,
          confirmedNode: nodeA,
          clientChainId: clientChainId,
          connectedNodeChainId: connectedNodeChainId,
          autoReceive: true,
        );
        final _MockNodeManagementBloc bloc = _MockNodeManagementBloc();
        whenListen(
          bloc,
          const Stream<NodeManagementState>.empty(),
          initialState: state,
        );
        when(() => bloc.isDefaultNode(any())).thenReturn(true);
        when(() => bloc.isCommunityNode(any())).thenReturn(false);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MobileNodeManagementScreen(bloc: bloc),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          chainControl,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        return bloc;
      }

      void verifyChainChange(_MockNodeManagementBloc bloc, int chainId) {
        verify(
          () => bloc.add(
            any(
              that: isA<NodeManagementChainIdChanged>().having(
                (NodeManagementChainIdChanged e) => e.newChainId,
                'newChainId',
                chainId,
              ),
            ),
          ),
        ).called(1);
      }

      testWidgets(
        'shows the current chain as selected and hides what does not apply',
        (WidgetTester tester) async {
          final _MockNodeManagementBloc bloc = await pumpCard(
            tester,
            clientChainId: 1,
            connectedNodeChainId: 1,
          );

          expect(
            tester.widget<SyriusSegmentedControl<int>>(chainControl).selected,
            1,
          );
          expect(followNodeButton, findsNothing);
          expect(customIdField, findsNothing);

          await tester.tap(find.text('Chain 3'));
          verifyChainChange(bloc, 3);
        },
      );

      testWidgets(
        'reveals the ID field for Custom and applies only a new chain ID',
        (WidgetTester tester) async {
          final _MockNodeManagementBloc bloc = await pumpCard(
            tester,
            clientChainId: 1,
            connectedNodeChainId: 1,
          );

          await tester.tap(find.text('Custom'));
          await tester.pumpAndSettle();
          expect(customIdField, findsOneWidget);
          // Opening the field changes nothing by itself.
          verifyNever(
            () => bloc.add(any(that: isA<NodeManagementChainIdChanged>())),
          );

          SyriusPillButton applyButton() => tester.widget<SyriusPillButton>(
            find.byKey(const Key('mobile_custom_chain_id_apply_button')),
          );
          expect(applyButton().onPressed, isNull);
          await tester.enterText(customIdField, '1');
          await tester.pump();
          expect(applyButton().onPressed, isNull);

          await tester.enterText(customIdField, '73404');
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('mobile_custom_chain_id_apply_button')),
          );
          await tester.pumpAndSettle();
          verifyChainChange(bloc, 73404);
        },
      );

      testWidgets(
        'selects Custom for an unlisted chain and offers to follow the node',
        (WidgetTester tester) async {
          final _MockNodeManagementBloc bloc = await pumpCard(
            tester,
            clientChainId: 73404,
            connectedNodeChainId: 3,
          );

          expect(customIdField, findsOneWidget);
          await tester.tap(followNodeButton);
          verifyChainChange(bloc, 3);
        },
      );
    });
  });
}
