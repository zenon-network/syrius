// BDD Usage comments intentionally mirror Gherkin placeholders.
// ignore_for_file: lines_longer_than_80_chars
// ignore_for_file: non_constant_identifier_names
// ignore_for_file: unintended_html_in_doc_comment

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

/// Usage: I create a <duration_months> month stake of <amount> ZNN from <stake_address>
Future<void> iCreateAMonthStakeOfZnnFrom(
  WidgetTester tester,
  dynamic duration_months,
  dynamic amount,
  dynamic stake_address,
) async {
  final DevnetTestContext context = app.sl<DevnetTestContext>();
  final String durationMonths = duration_months as String;
  final String stakeAmount = amount as String;
  final String stakeAddress = stake_address as String;
  final AccountInfo accountInfo = await app.zenon!.ledger
      .getAccountInfoByAddress(Address.parse(stakeAddress));

  selectDevnetSender(stakeAddress);

  final StakingRewardsHistoryBloc rewardsHistoryBloc =
      StakingRewardsHistoryBloc(zenon: app.zenon!);
  StreamSubscription<SendTransactionState>? subscription;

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
          BlocProvider<StakingRewardsHistoryBloc>.value(
            value: rewardsHistoryBloc,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: StakingTabChild()),
        ),
      ),
    );
    app.sl<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(addresses: <String>[stakeAddress]),
    );
    await tester.pumpAndSettle();

    expect(
      accountInfo.getBalance(znnZts),
      greaterThanOrEqualTo(stakeAmount.extractDecimals(coinDecimals)),
      reason: 'Stake address does not have enough ZNN for the test stake',
    );

    final Finder openDrawerButton = find.byKey(
      const Key('staking_open_create_drawer_button'),
    );
    await pumpUntilFound(
      tester,
      openDrawerButton,
      description: 'StakingTabChild open Stake drawer button',
    );
    await tester.tap(openDrawerButton);
    await tester.pumpAndSettle();

    await _selectDuration(tester, durationMonths);
    await tester.enterText(
      find.byKey(const Key('create_stake_amount_field')),
      stakeAmount,
    );
    await tester.pumpAndSettle();

    final Finder submitButton = find.byKey(
      const Key('create_stake_submit_button'),
    );
    await pumpUntilEnabledGradientButton(
      tester,
      submitButton,
      description: 'StakingTabChild create stake submit button',
    );
    await tester.ensureVisible(submitButton);
    await tester.pumpAndSettle();

    final SendTransactionBloc sendTransactionBloc = tester
        .element(submitButton)
        .read<SendTransactionBloc>();
    final Completer<AccountBlockTemplate> completer =
        Completer<AccountBlockTemplate>();
    subscription = sendTransactionBloc.stream.listen((
      SendTransactionState state,
    ) {
      if (state.status == SendTransactionStatus.success &&
          state.data != null &&
          !completer.isCompleted) {
        completer.complete(state.data);
      } else if (state.status == SendTransactionStatus.failure &&
          !completer.isCompleted) {
        completer.completeError(
          state.error ?? StateError('Stake transaction failed'),
        );
      }
    });

    await tester.tap(submitButton);
    context.stakeBlock = await pumpUntilComplete<AccountBlockTemplate>(
      tester,
      completer.future,
      'stake transaction success',
    );
  } finally {
    await subscription?.cancel();
    await tester.pumpWidget(const SizedBox.shrink());
    await rewardsHistoryBloc.close();
  }
}

Future<void> _selectDuration(WidgetTester tester, String durationMonths) async {
  final Finder durationControl = find.byKey(
    const Key('create_stake_duration_control'),
  );
  await pumpUntilFound(
    tester,
    durationControl,
    description: 'StakingTabChild duration segmented control',
  );

  final String optionLabel = durationMonths == '12'
      ? '12 months'
      : durationMonths;
  final Finder durationOption = find.descendant(
    of: durationControl,
    matching: find.text(optionLabel),
  );
  await pumpUntilFound(
    tester,
    durationOption,
    description: 'Staking duration option $optionLabel',
  );
  await tester.ensureVisible(durationOption);
  await tester.tap(durationOption);
  await tester.pumpAndSettle();
}
