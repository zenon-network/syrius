// BDD Usage comments intentionally mirror Gherkin placeholders.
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

/// Usage: I fuse <amount> QSR to <fuse_address> from the Fuse Plasma card
Future<void> iFuseQsrToFromTheFusePlasmaCard(
  WidgetTester tester,
  dynamic amount,
  dynamic fuse_address,
) async {
  final DevnetTestContext context = app.sl<DevnetTestContext>();
  final String fuseAmount = amount as String;
  final String fuseAddress = fuse_address as String;

  selectDevnetSender(fuseAddress);

  StreamSubscription<FusePlasmaState>? subscription;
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
          ChangeNotifierProvider<PlasmaGeneratedNotifier>(
            create: (_) => PlasmaGeneratedNotifier(),
          ),
          BlocProvider<MultipleBalanceBloc>.value(
            value: app.sl<MultipleBalanceBloc>(),
          ),
          BlocProvider<PlasmaStatsBloc>.value(value: app.sl<PlasmaStatsBloc>()),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: PlasmaTabChild()),
        ),
      ),
    );
    app.sl<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(addresses: <String>[fuseAddress]),
    );
    await tester.pumpAndSettle();

    final Finder openDrawerButton = find.byKey(
      const Key('plasma_open_fuse_drawer_button'),
    );
    await pumpUntilFound(
      tester,
      openDrawerButton,
      description: 'PlasmaTabChild open Fuse drawer button',
    );
    await tester.tap(openDrawerButton);
    await tester.pumpAndSettle();

    final Finder amountField = find.byKey(
      const Key('fuse_plasma_amount_field'),
    );
    await pumpUntilFound(
      tester,
      amountField,
      description: 'PlasmaTabChild fuse amount input field',
    );
    await tester.enterText(amountField, fuseAmount);

    final Finder beneficiaryField = find.byKey(
      const Key('fuse_plasma_beneficiary_address_field'),
    );
    if (beneficiaryField.evaluate().isEmpty) {
      final Finder friendlyBeneficiary = find.byKey(
        const Key('fuse_plasma_beneficiary_display'),
      );
      await pumpUntilFound(
        tester,
        friendlyBeneficiary,
        description: 'PlasmaTabChild beneficiary selector display',
      );
      await tester.tap(friendlyBeneficiary);
      await tester.pumpAndSettle();
    }
    await pumpUntilFound(
      tester,
      beneficiaryField,
      description: 'PlasmaTabChild beneficiary address input field',
    );
    await tester.enterText(beneficiaryField, fuseAddress);
    await tester.pumpAndSettle();

    final Finder submitButton = find.byKey(
      const Key('fuse_plasma_submit_button'),
    );
    await pumpUntilEnabledGradientButton(
      tester,
      submitButton,
      description: 'PlasmaTabChild fuse submit button',
    );
    await tester.ensureVisible(submitButton);
    await tester.pumpAndSettle();

    final FusePlasmaBloc fusePlasmaBloc = tester
        .element(submitButton)
        .read<FusePlasmaBloc>();
    final Completer<AccountBlockTemplate> completer =
        Completer<AccountBlockTemplate>();
    subscription = fusePlasmaBloc.stream.listen((FusePlasmaState state) {
      if (state is FusePlasmaDone && !completer.isCompleted) {
        completer.complete(state.accountBlock);
      } else if (state is FusePlasmaFailure && !completer.isCompleted) {
        completer.completeError(state.exception);
      }
    });

    await tester.tap(submitButton);
    context
      ..plasmaFuseAmount = fuseAmount.extractDecimals(coinDecimals)
      ..plasmaFuseBlock = await pumpUntilComplete<AccountBlockTemplate>(
        tester,
        completer.future,
        'plasma fusion success',
      );
  } finally {
    await subscription?.cancel();
    await tester.pumpWidget(const SizedBox.shrink());
  }
}
