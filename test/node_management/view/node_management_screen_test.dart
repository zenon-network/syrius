import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/node_management/node_management.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

class _MockNodeManagementBloc
    extends MockBloc<NodeManagementEvent, NodeManagementState>
    implements NodeManagementBloc {}

void main() {
  setUpAll(() {
    registerFallbackValue(const NodeManagementChainIdLoaded());
  });

  group('NodeManagementScreen custom node Edit & Delete actions', () {
    const String customNode = 'wss://custom.node.example:35998';
    const String editedNode = 'wss://edited.node.example:35998';

    late _MockNodeManagementBloc bloc;

    setUp(() {
      bloc = _MockNodeManagementBloc();
      const NodeManagementState initialState = NodeManagementState(
        nodes: <String>[kEmbeddedNode, customNode],
        selectedNode: kEmbeddedNode,
        confirmedNode: kEmbeddedNode,
        clientChainId: 1,
        connectedNodeChainId: 1,
        autoReceive: true,
      );
      when(() => bloc.state).thenReturn(initialState);
      whenListen(
        bloc,
        const Stream<NodeManagementState>.empty(),
        initialState: initialState,
      );
      when(() => bloc.isDefaultNode(any())).thenAnswer(
        (Invocation inv) => inv.positionalArguments.first == kEmbeddedNode,
      );
      when(() => bloc.isCommunityNode(any())).thenReturn(false);
    });

    Widget buildApp() {
      return MaterialApp(
        theme: AppTheme.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NodeManagementScreen(bloc: bloc),
      );
    }

    testWidgets(
      'asks confirmation via showSyriusConfirmDialog before deleting a custom '
      'node and hides actions for default embedded node',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('node_management_edit_$kEmbeddedNode')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('node_management_delete_$kEmbeddedNode')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('node_management_edit_$customNode')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('node_management_delete_$customNode')),
          findsOneWidget,
        );

        // Open confirmation dialog and cancel -> must NOT dispatch delete.
        await tester.tap(
          find.byKey(const Key('node_management_delete_$customNode')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete node'), findsOneWidget);
        expect(
          find.textContaining('Are you sure you want to delete $customNode'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('delete_node_cancel_button')));
        await tester.pumpAndSettle();
        verifyNever(() => bloc.add(any()));

        // Open confirmation dialog and confirm -> dispatches delete event.
        await tester.tap(
          find.byKey(const Key('node_management_delete_$customNode')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('delete_node_confirm_button')));
        await tester.pumpAndSettle();

        final List<dynamic> captured = verify(
          () => bloc.add(captureAny()),
        ).captured;
        expect(
          captured.whereType<NodeManagementDeleteNodeRequested>(),
          hasLength(1),
        );
        expect(
          captured.whereType<NodeManagementDeleteNodeRequested>().single.node,
          customNode,
        );
      },
    );

    testWidgets('opens Edit node modal for custom node and dispatches '
        'NodeManagementEditNodeRequested on Save', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('node_management_edit_$customNode')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Edit node'), findsOneWidget);

      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('edit_node_input_field')),
          matching: find.byType(TextFormField),
        ),
        editedNode,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('edit_node_save_button')));
      await tester.pumpAndSettle();

      final List<NodeManagementEditNodeRequested> editEvents = verify(
        () => bloc.add(captureAny()),
      ).captured.whereType<NodeManagementEditNodeRequested>().toList();
      expect(editEvents, hasLength(1));
      expect(editEvents.single.oldNode, customNode);
      expect(editEvents.single.newNode, editedNode);
    });

    testWidgets(
      'accepts pasted whitespace-padded URL in Edit node modal and submits '
      'trimmed value cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('node_management_edit_$customNode')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.descendant(
            of: find.byKey(const Key('edit_node_input_field')),
            matching: find.byType(TextFormField),
          ),
          '  $editedNode  ',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('edit_node_save_button')));
        await tester.pumpAndSettle();

        final List<NodeManagementEditNodeRequested> editEvents = verify(
          () => bloc.add(captureAny()),
        ).captured.whereType<NodeManagementEditNodeRequested>().toList();
        expect(editEvents, hasLength(1));
        expect(editEvents.single.oldNode, customNode);
        expect(editEvents.single.newNode, editedNode);
      },
    );
  });
}
