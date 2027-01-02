import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app_main;
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

class _MockNotificationsListBloc
    extends MockBloc<NotificationsListEvent, NotificationsListState>
    implements NotificationsListBloc {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

void main() {
  late _MockNotificationsListBloc mockBloc;
  late _MockSharedPrefsService mockSharedPrefsService;
  late _MockNotificationsBloc mockNotificationsBloc;
  SharedPrefsService? previousSharedPrefsService;
  bool registeredNotificationsBloc = false;

  setUpAll(() {
    registerFallbackValue(const NotificationsListStarted());
    registerFallbackValue(FailureException());
  });

  setUp(() {
    mockBloc = _MockNotificationsListBloc();
    mockSharedPrefsService = _MockSharedPrefsService();
    mockNotificationsBloc = _MockNotificationsBloc();
    when(
      () => mockSharedPrefsService.get(
        any(),
        defaultValue: any<dynamic>(named: 'defaultValue'),
      ),
    ).thenReturn(false);
    when(
      () => mockNotificationsBloc.recordErrorNotification(any<Object>(), any()),
    ).thenAnswer((_) async {});

    previousSharedPrefsService = app_main.sharedPrefsService;
    app_main.sharedPrefsService = mockSharedPrefsService;

    if (!app_main.sl.isRegistered<NotificationsBloc>()) {
      app_main.sl.registerSingleton<NotificationsBloc>(mockNotificationsBloc);
      registeredNotificationsBloc = true;
    } else {
      registeredNotificationsBloc = false;
    }
  });

  tearDown(() async {
    app_main.sharedPrefsService = previousSharedPrefsService;
    if (registeredNotificationsBloc &&
        app_main.sl.isRegistered<NotificationsBloc>()) {
      await app_main.sl.unregister<NotificationsBloc>();
    }
  });

  Widget buildSubject() {
    return MaterialApp(
      theme: AppTheme.darkTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.centerRight,
          child: SyriusNotificationDrawer(
            onClose: () {},
            pendingApprovals: const <PendingApprovalItem>[],
            notificationsListBloc: mockBloc,
          ),
        ),
      ),
    );
  }

  final StoredWalletNotification sampleEntry = StoredWalletNotification(
    key: 42,
    notification: WalletNotification(
      title: 'Payment received',
      timestamp: DateTime.now().millisecondsSinceEpoch,
      details: 'Received 10 ZNN from z1q...',
      type: NotificationType.paymentReceived,
    ),
  );

  final StoredWalletNotification duplicateEntry = StoredWalletNotification(
    key: 44,
    notification: WalletNotification(
      title: 'Payment received',
      timestamp: DateTime.now().millisecondsSinceEpoch,
      details: 'Received 5 ZNN from z1q...',
      type: NotificationType.paymentReceived,
    ),
  );

  final StoredWalletNotification nullTimestampEntry = StoredWalletNotification(
    key: 43,
    notification: WalletNotification(
      title: 'Legacy entry',
      timestamp: null,
      details: '',
      type: NotificationType.error,
    ),
  );

  group('SyriusNotificationDrawer', () {
    testWidgets(
      'shows loading widget and disables Clear when NotificationsListLoading',
      (WidgetTester tester) async {
        whenListen<NotificationsListState>(
          mockBloc,
          const Stream<NotificationsListState>.empty(),
          initialState: const NotificationsListLoading(),
        );

        await tester.pumpWidget(buildSubject());
        await tester.pump();

        expect(find.text('Notifications'), findsOneWidget);
        expect(find.byType(SyriusLoadingWidget), findsOneWidget);
        final SyriusGhostButton clearButton = tester.widget<SyriusGhostButton>(
          find.widgetWithText(SyriusGhostButton, 'Clear'),
        );
        expect(clearButton.onPressed, isNull);
      },
    );

    testWidgets(
      'shows empty state and disables Clear when no notifications exist',
      (WidgetTester tester) async {
        whenListen<NotificationsListState>(
          mockBloc,
          const Stream<NotificationsListState>.empty(),
          initialState: const NotificationsListPopulated(
            notifications: <StoredWalletNotification>[],
          ),
        );

        await tester.pumpWidget(buildSubject());
        await tester.pumpAndSettle();

        expect(find.text('No notifications'), findsOneWidget);
        final SyriusGhostButton clearButton = tester.widget<SyriusGhostButton>(
          find.widgetWithText(SyriusGhostButton, 'Clear'),
        );
        expect(clearButton.onPressed, isNull);
      },
    );

    testWidgets(
      'renders populated rows including null timestamp fallback and folds '
      'consecutive duplicates',
      (WidgetTester tester) async {
        whenListen<NotificationsListState>(
          mockBloc,
          const Stream<NotificationsListState>.empty(),
          initialState: NotificationsListPopulated(
            notifications: <StoredWalletNotification>[
              sampleEntry,
              duplicateEntry,
              nullTimestampEntry,
            ],
          ),
        );

        await tester.pumpWidget(buildSubject());
        await tester.pumpAndSettle();

        expect(find.text('TODAY'), findsOneWidget);
        expect(find.text('EARLIER'), findsOneWidget);
        expect(find.text('Legacy entry'), findsOneWidget);
        expect(find.text('now'), findsAtLeastNWidgets(1));
        expect(find.textContaining('× 2'), findsOneWidget);

        // Expand folded duplicate run to reveal both individual entries.
        await tester.tap(find.textContaining('× 2'));
        await tester.pumpAndSettle();
        expect(find.text('Received 10 ZNN from z1q...'), findsOneWidget);
        expect(find.text('Received 5 ZNN from z1q...'), findsOneWidget);
      },
    );

    testWidgets('keeps the age of a folded run at the right edge', (
      WidgetTester tester,
    ) async {
      final List<StoredWalletNotification> run =
          List<StoredWalletNotification>.generate(
            2,
            (int i) => StoredWalletNotification(
              key: i,
              notification: WalletNotification(
                title: 'Zap',
                timestamp: DateTime.now().millisecondsSinceEpoch,
                details: '',
                type: NotificationType.paymentReceived,
              ),
            ),
          );
      whenListen<NotificationsListState>(
        mockBloc,
        const Stream<NotificationsListState>.empty(),
        initialState: NotificationsListPopulated(notifications: run),
      );

      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();

      final Finder row = find
          .ancestor(
            of: find.textContaining('× 2', findRichText: true),
            matching: find.byType(InkWell),
          )
          .first;
      final Finder age = find.descendant(of: row, matching: find.text('now'));
      expect(tester.getRect(row).right - tester.getRect(age).right, 16);
    });

    testWidgets(
      'confirms before clearing all notifications and respects Cancel vs Clear',
      (WidgetTester tester) async {
        when(() => mockBloc.isClosed).thenReturn(false);
        whenListen<NotificationsListState>(
          mockBloc,
          const Stream<NotificationsListState>.empty(),
          initialState: NotificationsListPopulated(
            notifications: <StoredWalletNotification>[sampleEntry],
          ),
        );

        await tester.pumpWidget(buildSubject());
        await tester.pumpAndSettle();

        // Tap Clear and cancel.
        await tester.tap(find.widgetWithText(SyriusGhostButton, 'Clear'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Are you sure you want to delete all notifications? '
            'This action cannot be undone.',
          ),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(SyriusPillButton, 'Cancel'));
        await tester.pumpAndSettle();
        verifyNever(() => mockBloc.add(const NotificationsClearAllRequested()));

        // Tap Clear and confirm.
        await tester.tap(find.widgetWithText(SyriusGhostButton, 'Clear'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(SyriusPillButton, 'Clear'));
        await tester.pumpAndSettle();
        verify(
          () => mockBloc.add(const NotificationsClearAllRequested()),
        ).called(1);
      },
    );

    testWidgets('shows foreground error when actionError is emitted', (
      WidgetTester tester,
    ) async {
      final StreamController<NotificationsListState> controller =
          StreamController<NotificationsListState>.broadcast();
      addTearDown(controller.close);

      whenListen<NotificationsListState>(
        mockBloc,
        controller.stream,
        initialState: NotificationsListPopulated(
          notifications: <StoredWalletNotification>[sampleEntry],
        ),
      );

      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();

      controller.add(
        NotificationsListPopulated(
          notifications: <StoredWalletNotification>[sampleEntry],
          actionError: NotificationsListActionError.clearAll,
          errorNonce: 1,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Error while clearing notifications'), findsOneWidget);
      verify(
        () => mockNotificationsBloc.recordErrorNotification(
          any<Object>(),
          'Error while clearing notifications',
        ),
      ).called(1);

      // Drain ToastUtils 3-second dismissal timer cleanly.
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
