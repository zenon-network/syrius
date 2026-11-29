import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/svg.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/reclaim_deposit/bloc/reclaim_deposit_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/reclaim_deposit/widgets/reclaim_deposit_button.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Modal containing the flow used to reclaim an expired deposit.
class ReclaimDepositModal extends StatelessWidget {
  /// Creates a [ReclaimDepositModal].
  const ReclaimDepositModal({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider<ReclaimDepositBloc>(
      create: (_) => ReclaimDepositBloc(
        accountBlockUtils: AccountBlockUtils(publishSuccessNotification: false),
        walletAddressesProvider: () => kDefaultAddressList,
        zenon: zenon!,
        zenonAddressUtils: ZenonAddressUtils(),
      ),
      child: const _View(),
    );
  }
}

class _View extends StatefulWidget {
  const _View();

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final TextEditingController _depositIdController = TextEditingController();

  @override
  void dispose() {
    _depositIdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: BlocBuilder<ReclaimDepositBloc, ReclaimDepositState>(
        builder: (_, ReclaimDepositState state) => SyriusModalShell(
          title: context.l10n.reclaimDeposit,
          headerTrailing: SyriusGhostButton(
            label: context.l10n.howItWorks,
            onPressed: () {
              unawaited(NavigationUtils.openUrl(kP2pSwapTutorialLink));
            },
          ),
          child: state is ReclaimDepositDone
              ? _buildDoneView(tokens)
              : _buildSearchView(tokens),
        ),
      ),
    );
  }

  Widget _buildDoneView(SyriusThemeTokens tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SvgPicture.asset(
            'assets/svg/ic_completed_symbol.svg',
            colorFilter: ColorFilter.mode(tokens.znnBrand, BlendMode.srcIn),
            height: 60,
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.reclaimTransactionSentFundsShortly,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: tokens.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          SyriusPillButton(
            label: context.l10n.close,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchView(SyriusThemeTokens tokens) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _depositIdController,
      builder: (_, TextEditingValue value, _) {
        final String? depositIdError = InputValidators.checkHash(
          value.text,
          l10n: context.l10n,
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              context.l10n.reclaimExpiredDepositWithId,
              style: TextStyle(
                fontSize: 13,
                color: tokens.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.depositId.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _depositIdController,
              style: tokens.monoStyle(
                fontSize: 12.5,
                color: tokens.textPrimary,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: tokens.surfaceElevated,
                errorText: value.text.isNotEmpty ? depositIdError : null,
                hintText: context.l10n.depositId,
                suffixIcon: FieldSuffixButtons(
                  controller: _depositIdController,
                ),
              ),
            ),
            const SizedBox(height: 16),
            ReclaimDepositButton(
              depositId: value.text,
              isEnabled: depositIdError == null && value.text.isNotEmpty,
              text: context.l10n.reclaimDeposit,
              loadingText: context.l10n.sendingTransaction,
              successMessage: context.l10n.reclaimTransactionSentFundsShortly,
              instructionText: context.l10n.inputDepositId,
            ),
          ],
        );
      },
    );
  }
}
