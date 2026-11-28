import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Displays expandable technical details for an HTLC swap.
class HtlcSwapDetailsWidget extends StatefulWidget {
  /// Creates a details widget for the provided swap.
  const HtlcSwapDetailsWidget({required this._swap, super.key});

  final HtlcSwap _swap;

  @override
  State<HtlcSwapDetailsWidget> createState() => _HtlcSwapDetailsWidgetState();
}

class _HtlcSwapDetailsWidgetState extends State<HtlcSwapDetailsWidget> {
  static const Duration _animationDuration = Duration(milliseconds: 180);

  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Center(
          child: SyriusGhostButton(
            label: _isExpanded
                ? context.l10n.hideDetails
                : context.l10n.showDetails,
            icon: _isExpanded
                ? Icons.keyboard_arrow_up
                : Icons.keyboard_arrow_down,
            onPressed: () => setState(() => _isExpanded = !_isExpanded),
          ),
        ),
        AnimatedSize(
          duration: _animationDuration,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _isExpanded
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const SizedBox(height: 10),
                    Divider(height: 1, color: tokens.border),
                    const SizedBox(height: 12),
                    _buildDetailsList(widget._swap),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildDetailsList(HtlcSwap swap) {
    final String yourDepositId = swap.direction == P2pSwapDirection.outgoing
        ? swap.initialHtlcId
        : swap.counterHtlcId!;
    final String? counterpartyDepositId =
        swap.direction == P2pSwapDirection.incoming
        ? swap.initialHtlcId
        : swap.counterHtlcId;

    final List<Widget> children = <Widget>[
      DetailsRow(
        label: context.l10n.yourAddress,
        value: swap.selfAddress,
        valueToShow: ZenonAddressUtils.getLabel(swap.selfAddress),
      ),
      DetailsRow(
        label: context.l10n.counterpartyAddress,
        value: swap.counterpartyAddress,
        valueToShow: ZenonAddressUtils.getLabel(swap.counterpartyAddress),
      ),
      DetailsRow(
        label: context.l10n.yourDepositId,
        value: yourDepositId,
        valueToShow: Hash.parse(yourDepositId).toShortString(),
      ),
      DetailsRow(
        label: context.l10n.hashlock,
        value: swap.hashLock,
        valueToShow: Hash.parse(swap.hashLock).toShortString(),
      ),
    ];

    if (counterpartyDepositId != null) {
      children.add(
        DetailsRow(
          label: context.l10n.counterpartyDepositId,
          value: counterpartyDepositId,
          valueToShow: Hash.parse(counterpartyDepositId).toShortString(),
        ),
      );
    }
    if (swap.preimage != null) {
      children.add(
        DetailsRow(
          label: context.l10n.swapSecret,
          value: swap.preimage!,
          valueToShow: Hash.parse(swap.preimage!).toShortString(),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: children,
    );
  }
}
