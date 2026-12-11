import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// QSR deposit and withdrawal management step for the sentinel creation flow.
class SentinelQsrManagementStep extends StatelessWidget {
  /// Creates a [SentinelQsrManagementStep].
  const SentinelQsrManagementStep({
    required this.accountInfo,
    required this.addressController,
    required this.onNextPressed,
    required this.qsrAmountController,
    this.onBackPressed,
    this.postTxPollInterval = const Duration(seconds: 3),
    this.maxPostTxPollAttempts = 40,
    super.key,
  });

  /// Account balances for the selected address.
  final AccountInfo accountInfo;

  /// Selected address controller displayed in the read-only header.
  final TextEditingController addressController;

  /// Controller containing the QSR amount to deposit.
  final TextEditingController qsrAmountController;

  /// Called when the user can continue to the next step.
  final VoidCallback onNextPressed;

  /// Optional callback to return to the previous step.
  final VoidCallback? onBackPressed;

  /// Interval between follow-up QSR info polls after a deposit or withdrawal.
  final Duration postTxPollInterval;

  /// Maximum number of follow-up QSR info poll attempts after a transaction.
  final int maxPostTxPollAttempts;

  @override
  Widget build(BuildContext context) {
    return NodeQsrManagementStep<
      CreateSentinelQsrInfoBloc,
      CreateSentinelQsrInfoData
    >(
      accountInfo: accountInfo,
      addressController: addressController,
      onNextPressed: onNextPressed,
      onBackPressed: onBackPressed,
      qsrAmountController: qsrAmountController,
      postTxPollInterval: postTxPollInterval,
      maxPostTxPollAttempts: maxPostTxPollAttempts,
      subtitleBuilder: (BuildContext context, String costFormatted) =>
          context.l10n.requiredForSentinelNode(costFormatted, kQsrCoin.symbol),
      bannersBuilder: (BuildContext context) => <Widget>[
        NodeQsrInfoBanner(
          text: context.l10n.cannotReuseAddressForSentinel,
          isWarning: true,
        ),
        NodeQsrInfoBanner(
          text: context.l10n.disassembleSentinelToUnlockCoin(kQsrCoin.symbol),
        ),
      ],
      amountFieldKey: const Key('sentinel_qsr_amount_field'),
      nextButtonKey: const Key('sentinel_qsr_next_button'),
      depositButtonBuilder:
          ({
            required ValueChanged<BigInt?> onDone,
            required VoidCallback onFailure,
            required VoidCallback? onPressed,
          }) => _DepositButton(
            onDone: onDone,
            onFailure: onFailure,
            onPressed: onPressed,
          ),
      withdrawButtonBuilder:
          ({
            required String address,
            required VoidCallback onStarted,
            required VoidCallback onDone,
            required VoidCallback onFailure,
          }) => _WithdrawButton(
            address: address,
            onStarted: onStarted,
            onDone: onDone,
            onFailure: onFailure,
          ),
      onDepositRequested:
          (BuildContext context, Address address, BigInt amount) {
            context.read<SentinelDepositQsrBloc>().add(
              SentinelDepositQsrRequested(address: address, amount: amount),
            );
          },
    );
  }
}

class _DepositButton extends StatelessWidget {
  const _DepositButton({
    required this.onDone,
    required this.onFailure,
    required this.onPressed,
  });

  final ValueChanged<BigInt?> onDone;
  final VoidCallback onFailure;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<SentinelDepositQsrBloc, SentinelDepositQsrState>(
      listener: (_, SentinelDepositQsrState state) {
        if (state is SentinelDepositQsrDone) {
          onDone(state.expectedDepositedQsr);
        } else if (state is SentinelDepositQsrFailure) {
          onFailure();
          unawaited(
            NotificationUtils.sendNotificationError(
              state.exception,
              context.l10n.errorWhileDepositing(kQsrCoin.symbol),
            ),
          );
        }
      },
      builder: (BuildContext context, SentinelDepositQsrState state) {
        final bool loading = state is SentinelDepositQsrLoading;
        return KeyedSubtree(
          key: const Key('sentinel_qsr_deposit_button'),
          child: SyriusGradientButton(
            label: context.l10n.deposit,
            height: 38,
            isLoading: loading,
            onPressed: loading ? null : onPressed,
          ),
        );
      },
    );
  }
}

class _WithdrawButton extends StatelessWidget {
  const _WithdrawButton({
    required this.address,
    required this.onStarted,
    required this.onDone,
    required this.onFailure,
  });

  final String address;
  final VoidCallback onStarted;
  final VoidCallback onDone;
  final VoidCallback onFailure;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<SentinelWithdrawQsrBloc, SentinelWithdrawQsrState>(
      listener: (_, SentinelWithdrawQsrState state) {
        if (state is SentinelWithdrawQsrFailure) {
          onFailure();
          unawaited(
            NotificationUtils.sendNotificationError(
              state.exception,
              context.l10n.errorWhileWithdrawing(kQsrCoin.symbol),
            ),
          );
        } else if (state is SentinelWithdrawQsrPopulated) {
          onDone();
        }
      },
      builder: (BuildContext context, SentinelWithdrawQsrState state) {
        final bool loading = state is SentinelWithdrawQsrLoading;
        return SyriusPillButton(
          label: context.l10n.withdraw,
          compact: true,
          isLoading: loading,
          onPressed: loading
              ? null
              : () {
                  onStarted();
                  context.read<SentinelWithdrawQsrBloc>().add(
                    SentinelWithdrawQsrRequested(
                      address: Address.parse(address),
                    ),
                  );
                },
        );
      },
    );
  }
}
