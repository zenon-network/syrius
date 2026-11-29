import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Deploy step for registering a sentinel.
class DeploySentinelStep extends StatelessWidget {
  /// Creates a [DeploySentinelStep].
  const DeploySentinelStep({
    required this.onDeployDone,
    this.onBackPressed,
    super.key,
  });

  /// Called when deployment completes.
  final VoidCallback onDeployDone;

  /// Optional callback to return to the previous step.
  final VoidCallback? onBackPressed;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String address = kSelectedAddress ?? '';
    final String label = kAddressLabelMap[address] ?? address;

    return BlocConsumer<DeploySentinelBloc, DeploySentinelState>(
      listener: (BuildContext context, DeploySentinelState state) {
        if (state is DeploySentinelDone) {
          onDeployDone();
        } else if (state is DeploySentinelFailure) {
          unawaited(
            NotificationUtils.sendNotificationError(
              state.exception,
              context.l10n.errorDeployingSentinel,
            ),
          );
        }
      },
      builder: (BuildContext context, DeploySentinelState state) {
        final bool submitting = state is DeploySentinelLoading;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              context.l10n.registerSentinel,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.disassembleSentinelToUnlockCoin(kZnnCoin.symbol),
              style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
            ),
            const SizedBox(height: 16),
            SyriusCard(
              backgroundColor: tokens.surfaceElevated,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SyriusKeyValueRow(
                    label: context.l10n.owner,
                    value: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.locks,
                    value: Text(
                      '${sentinelRegisterZnnAmount.addDecimals(coinDecimals)} '
                      '${kZnnCoin.symbol}',
                      style: tokens.monoStyle(),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.slotFee,
                    value: Text(
                      '${sentinelRegisterQsrAmount.addDecimals(coinDecimals)} '
                      '${kQsrCoin.symbol}',
                      style: tokens.monoStyle(),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: <Widget>[
                if (onBackPressed != null) ...<Widget>[
                  SyriusPillButton(
                    label: context.l10n.back,
                    height: 38,
                    onPressed: submitting ? null : onBackPressed,
                  ),
                  const SizedBox(width: 10),
                ],
                KeyedSubtree(
                  key: const Key('sentinel_register_button'),
                  child: SyriusGradientButton(
                    label: context.l10n.register,
                    height: 38,
                    isLoading: submitting,
                    onPressed: submitting
                        ? null
                        : () => context.read<DeploySentinelBloc>().add(
                            const DeploySentinelRequested(),
                          ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
