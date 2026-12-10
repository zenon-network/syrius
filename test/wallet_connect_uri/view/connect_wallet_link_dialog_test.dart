import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/tab_children_widgets/settings_tab_child.dart';

class _MockWeb3WalletService extends Mock implements IWeb3WalletService {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

PairingInfo _buildPairing(String topic) => PairingInfo(
  topic: topic,
  expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
  relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
  active: false,
);

void main() {
  const String validUriA =
      'wc:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa@2'
      '?relay-protocol=irn&symKey='
      '1111111111111111111111111111111111111111111111111111111111111111';
  const String validUriB =
      'wc:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb@2'
      '?relay-protocol=irn&symKey='
      '2222222222222222222222222222222222222222222222222222222222222222';

  late _MockWeb3WalletService web3WalletService;
  late _MockSharedPrefsService mockSharedPrefs;
  SharedPrefsService? previousSharedPrefs;

  setUpAll(() {
    registerFallbackValue(Uri.parse(validUriA));
  });

  setUp(() async {
    await sl.reset();
    previousSharedPrefs = sharedPrefsService;
    mockSharedPrefs = _MockSharedPrefsService();
    when(
      () =>
          mockSharedPrefs.get(any(), defaultValue: any(named: 'defaultValue')),
    ).thenAnswer(
      (Invocation invocation) => invocation.namedArguments[#defaultValue],
    );
    sharedPrefsService = mockSharedPrefs;
    kLastWalletConnectUriNotifier.value = null;
    web3WalletService = _MockWeb3WalletService();
    sl.registerSingleton<IWeb3WalletService>(web3WalletService);
  });

  tearDown(() async {
    kLastWalletConnectUriNotifier.value = null;
    sharedPrefsService = previousSharedPrefs;
    await sl.reset();
  });

  Future<WalletConnectPairBloc> openLinkDialog(WidgetTester tester) async {
    final WalletConnectPairBloc pairBloc = WalletConnectPairBloc(
      web3WalletService: web3WalletService,
    );
    addTearDown(pairBloc.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  unawaited(
                    showSyriusBlurredDialog<void>(
                      context: context,
                      builder: (_) => buildConnectWalletLinkDialogForTest(
                        pairBloc: pairBloc,
                      ),
                    ),
                  );
                },
                child: const Text('Open Link Dialog'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Link Dialog'));
    await tester.pumpAndSettle();
    return pairBloc;
  }

  testWidgets(
    'clears pre-populated initial URI and dismisses dialog cleanly after '
    'pairing succeeds',
    (WidgetTester tester) async {
      kLastWalletConnectUriNotifier.value = validUriA;
      when(
        () => web3WalletService.pair(any()),
      ).thenAnswer((_) async => _buildPairing('topic-a'));

      await openLinkDialog(tester);

      final TextField field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, validUriA);
      expect(kLastWalletConnectUriNotifier.value, isNull);

      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      verify(() => web3WalletService.pair(any())).called(1);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Open Link Dialog'), findsOneWidget);
    },
  );

  testWidgets(
    'preserves newer external URI delivered via notifier while an earlier '
    'pairing is in flight instead of dismissing',
    (WidgetTester tester) async {
      final Completer<PairingInfo> pairCompleter = Completer<PairingInfo>();
      when(
        () => web3WalletService.pair(any()),
      ).thenAnswer((_) => pairCompleter.future);

      await openLinkDialog(tester);

      await tester.enterText(find.byType(TextField), validUriA);
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pump();

      // External deep-link delivers URI B while pairing A is still in flight.
      kLastWalletConnectUriNotifier.value = validUriB;
      await tester.pump();

      pairCompleter.complete(_buildPairing('topic-a'));
      await tester.pumpAndSettle();

      // Stale revision guard must keep dialog open and preserve URI B.
      final TextField field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, validUriB);
    },
  );

  testWidgets(
    'surfaces pairing failure inline and allows retrying after error',
    (WidgetTester tester) async {
      int attempts = 0;
      when(() => web3WalletService.pair(any())).thenAnswer((_) async {
        attempts += 1;
        if (attempts == 1) {
          throw Exception('relay unreachable');
        }
        return _buildPairing('topic-retry');
      });

      await openLinkDialog(tester);

      await tester.enterText(find.byType(TextField), validUriA);
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      expect(find.textContaining('relay unreachable'), findsOneWidget);
      final TextField field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, validUriA);

      // Retrying succeeds and closes the dialog.
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.byType(TextField), findsNothing);
    },
  );
}
