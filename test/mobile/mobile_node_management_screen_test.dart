import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';

class _MockNodeManagementBloc
    extends MockBloc<NodeManagementEvent, NodeManagementState>
    implements NodeManagementBloc {}

void main() {
  const String nodeA = 'wss://my.hc1node.com:35998';
  const String nodeB = 'wss://node.atsocy.com:35998';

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
  });
}
