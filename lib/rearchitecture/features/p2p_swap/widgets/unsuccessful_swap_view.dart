import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Unsuccessful native P2P swap content.
class UnsuccessfulSwapView extends StatelessWidget {
  /// Creates an [UnsuccessfulSwapView].
  const UnsuccessfulSwapView({required this._swap, super.key});

  final HtlcSwap _swap;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(
          child: SizedBox.square(
            dimension: 60,
            child: SvgPicture.asset(
              'assets/svg/ic_unsuccessful_symbol.svg',
              colorFilter: ColorFilter.mode(tokens.error, BlendMode.srcIn),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          context.l10n.swapUnsuccessful,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: tokens.textPrimary,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                context.l10n.depositedAmountReclaimed,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
              SwapAmountInfo(
                amount: _swap.fromAmount,
                token: _swap.fromToken,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        HtlcSwapDetailsWidget(swap: _swap),
      ],
    );
  }
}
