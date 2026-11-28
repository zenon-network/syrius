import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/cancel_stake/bloc/cancel_stake_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Button that handles the stake cancellation and withdrawal flow.
class CancelStakeButton extends StatelessWidget {
  /// Creates a [CancelStakeButton].
  const CancelStakeButton({
    required this.stakeHash,
    required this.onCancelled,
    super.key,
  });

  /// Hash of the stake entry that should be cancelled.
  final Hash stakeHash;

  /// Called after the stake cancellation succeeds.
  final VoidCallback onCancelled;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<CancelStakeBloc>(
      create: (_) => CancelStakeBloc(
        accountBlockUtils: AccountBlockUtils(),
        zenon: zenon!,
        zenonAddressUtils: ZenonAddressUtils(),
      ),
      child: BlocConsumer<CancelStakeBloc, CancelStakeState>(
        listener: (BuildContext context, CancelStakeState state) {
          if (state is CancelStakeDone) {
            if (sl.isRegistered<MultipleBalanceBloc>()) {
              sl<MultipleBalanceBloc>().add(
                MultipleBalanceFetch(
                  addresses: kDefaultAddressList.whereType<String>().toList(),
                ),
              );
            }
            onCancelled();
          } else if (state is CancelStakeFailure) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.exception,
                context.l10n.errorWhileCancellingStake,
              ),
            );
          }
        },
        builder: (BuildContext context, CancelStakeState state) {
          final bool loading = state is CancelStakeLoading;
          return SyriusPillButton(
            label: context.l10n.cancelAndWithdraw,
            compact: true,
            isLoading: loading,
            onPressed: loading ? null : () => _confirmAndCancel(context),
          );
        },
      ),
    );
  }

  Future<void> _confirmAndCancel(BuildContext context) async {
    final CancelStakeBloc cancelStakeBloc = context.read<CancelStakeBloc>();
    final bool? confirmed = await showSyriusBlurredDialog<bool>(
      context: context,
      maxWidth: 420,
      builder: (BuildContext dialogContext) {
        final SyriusThemeTokens tokens = dialogContext.syriusTheme;
        return SyriusModalShell(
          title: dialogContext.l10n.cancelAndWithdraw,
          actions: <Widget>[
            SyriusPillButton(
              label: dialogContext.l10n.cancel,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            SyriusGradientButton(
              label: dialogContext.l10n.cancelAndWithdraw,
              height: 36,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
          child: Text(
            dialogContext.l10n.cancelUnlockedStakeAndWithdrawZnn,
            style: TextStyle(
              fontSize: 13.5,
              color: tokens.textSecondary,
              height: 1.45,
            ),
          ),
        );
      },
    );

    if (confirmed ?? false) {
      cancelStakeBloc.add(
        CancelStakeRequested(stakeHash: stakeHash),
      );
    }
  }
}
