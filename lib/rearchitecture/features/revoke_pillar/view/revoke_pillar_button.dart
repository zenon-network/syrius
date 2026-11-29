import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/multiple_balance/multiple_balance.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars_by_owner/pillars_by_owner.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/revoke_pillar/bloc/revoke_pillar_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Button that handles the pillar revoke/disassemble flow.
class RevokePillarButton extends StatelessWidget {
  /// Creates a [RevokePillarButton].
  const RevokePillarButton({
    required this.pillarName,
    required this.onRevoked,
    this.enabled = true,
    this.disabledTooltip,
    super.key,
  });

  /// Name of the pillar to revoke.
  final String pillarName;

  /// Called after the pillar revoke operation succeeds.
  final VoidCallback onRevoked;

  /// Whether disassembling is currently permitted (revocation window open).
  final bool enabled;

  /// Optional tooltip displayed when [enabled] is `false`.
  final String? disabledTooltip;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<RevokePillarBloc>(
      create: (_) => RevokePillarBloc(
        accountBlockUtils: AccountBlockUtils(),
        zenon: zenon!,
        zenonAddressUtils: ZenonAddressUtils(),
      ),
      child: BlocConsumer<RevokePillarBloc, RevokePillarState>(
        listener: (BuildContext context, RevokePillarState state) {
          if (state is RevokePillarDone) {
            final String? selected = kSelectedAddress;
            if (selected != null && selected.isNotEmpty) {
              try {
                context.read<PillarsByOwnerBloc>().add(
                  FetchRequestData(address: Address.parse(selected)),
                );
              } on ProviderNotFoundException {
                // Optional ancestor bloc in standalone usages.
              }
            }
            if (sl.isRegistered<MultipleBalanceBloc>()) {
              sl<MultipleBalanceBloc>().add(
                MultipleBalanceFetch(
                  addresses: kDefaultAddressList.whereType<String>().toList(),
                ),
              );
            }
            onRevoked();
          } else if (state is RevokePillarFailure) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.exception,
                context.l10n.errorDisassemblingPillar,
              ),
            );
          }
        },
        builder: (BuildContext context, RevokePillarState state) {
          final bool loading = state is RevokePillarLoading;
          final Widget button = SyriusPillButton(
            label: context.l10n.disassemble,
            icon: Icons.delete_outline_rounded,
            destructive: enabled,
            compact: true,
            isLoading: loading,
            onPressed: enabled && !loading
                ? () => _confirmAndRevoke(context)
                : null,
          );
          if (!enabled &&
              disabledTooltip != null &&
              disabledTooltip!.isNotEmpty) {
            return Tooltip(message: disabledTooltip, child: button);
          }
          return button;
        },
      ),
    );
  }

  Future<void> _confirmAndRevoke(BuildContext context) async {
    final RevokePillarBloc revokePillarBloc = context.read<RevokePillarBloc>();
    final bool confirmed = await showSyriusPasswordConfirmDialog(
      context: context,
      title: context.l10n.disassemble,
      description: context.l10n.disassemblePillarPermanentlyRevokes(pillarName),
      confirmLabel: context.l10n.disassemble,
      wrongPasswordText: context.l10n.incorrectPassword,
      requireDoubleConfirm: true,
      secondStepTitle: context.l10n.disassemble,
      secondStepDescription: context.l10n.actionCannotBeUndoneConfirmOnceMore,
      secondStepConfirmLabel: context.l10n.disassemble,
      verifyPassword: _verifyWalletPassword,
    );

    if (confirmed) {
      revokePillarBloc.add(
        RevokePillarRequested(pillarName: pillarName),
      );
    }
  }

  static Future<bool> _verifyWalletPassword(String password) async {
    final String? walletPath = kWalletPath;
    if (walletPath == null || walletPath.isEmpty) {
      return false;
    }
    try {
      final WalletFile walletFile = await WalletUtils.decryptWalletFile(
        walletPath,
        password,
      );
      try {
        return true;
      } finally {
        await walletFile.close();
      }
    } on Object {
      return false;
    }
  }
}
