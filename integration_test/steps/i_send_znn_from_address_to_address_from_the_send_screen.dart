// BDD Usage comments intentionally mirror Gherkin placeholders.
// ignore_for_file: unintended_html_in_doc_comment, lines_longer_than_80_chars

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../support/devnet_bdd_helpers.dart';
import '../support/devnet_test_context.dart';

/// Usage: I send <amount> ZNN from <sender> address to <recipient> address from the Send screen
Future<void> iSendZnnFromAddressToAddressFromTheSendScreen(
  WidgetTester tester,
  String amount,
  String sender,
  String recipient,
) async {
  final DevnetTestContext context = app.sl<DevnetTestContext>();
  selectDevnetSender(sender);
  final Address expectedSenderAddress = Address.parse(sender);
  final BigInt blockchainAmount = amount.extractDecimals(coinDecimals);
  final SendTransactionBloc sendTransactionBloc = SendTransactionBloc();
  final PendingTransactionsBloc pendingTransactionsBloc =
      PendingTransactionsBloc(zenon: app.zenon!);

  final AccountInfo accountInfo = await app.zenon!.ledger
      .getAccountInfoByAddress(expectedSenderAddress);
  expect(
    accountInfo.getBalance(znnZts),
    greaterThanOrEqualTo(blockchainAmount),
    reason: 'Devnet sender does not have enough ZNN for the test transfer',
  );

  final Completer<AccountBlockTemplate> completer =
      Completer<AccountBlockTemplate>();
  final StreamSubscription<SendTransactionState> subscription =
      sendTransactionBloc.stream.listen((SendTransactionState state) {
        if (state.status == SendTransactionStatus.success &&
            state.data != null &&
            !completer.isCompleted) {
          completer.complete(state.data);
        } else if (state.status == SendTransactionStatus.failure &&
            !completer.isCompleted) {
          completer.completeError(
            state.error ?? StateError('Send transaction failed'),
          );
        }
      });

  try {
    configureDesktopTestViewport(tester);
    await tester.pumpWidget(
      MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<AppUiPreferencesNotifier>(
            create: (_) => AppUiPreferencesNotifier(),
          ),
          ChangeNotifierProvider<SelectedAddressNotifier>(
            create: (_) => SelectedAddressNotifier(),
          ),
          BlocProvider<MultipleBalanceBloc>.value(
            value: app.sl<MultipleBalanceBloc>(),
          ),
          BlocProvider<SendTransactionBloc>.value(value: sendTransactionBloc),
          BlocProvider<PendingTransactionsBloc>.value(
            value: pendingTransactionsBloc,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: TransferTabChild()),
        ),
      ),
    );
    app.sl<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(addresses: <String>[sender]),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('send_recipient_field')),
      recipient,
    );
    await tester.enterText(find.byKey(const Key('send_amount_field')), amount);
    await tester.pumpAndSettle();

    final Finder submitButton = find.byKey(const Key('send_submit_button'));
    await pumpUntilEnabledGradientButton(
      tester,
      submitButton,
      description: 'TransferTabChild send submit button',
    );
    await tester.ensureVisible(submitButton);
    await tester.tap(submitButton);
    await tester.pumpAndSettle();

    final Finder confirmButton = find.byKey(
      const Key('send_confirm_dialog_button'),
    );
    await pumpUntilFound(
      tester,
      confirmButton,
      description: 'Send confirmation dialog button',
    );
    await tester.tap(confirmButton);
    context.sentBlock = await pumpUntilComplete<AccountBlockTemplate>(
      tester,
      completer.future,
      'send transaction success',
    );
  } finally {
    await subscription.cancel();
    await tester.pumpWidget(const SizedBox.shrink());
    await pendingTransactionsBloc.close();
    await sendTransactionBloc.close();
  }
}
