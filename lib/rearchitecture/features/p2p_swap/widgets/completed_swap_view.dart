import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Completed native P2P swap content.
class CompletedSwapView extends StatelessWidget {
  /// Creates a [CompletedSwapView].
  const CompletedSwapView({required this._swap, super.key});

  final HtlcSwap _swap;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(
          child: SvgPicture.asset(
            'assets/svg/ic_completed_symbol.svg',
            colorFilter: ColorFilter.mode(tokens.znnBrand, BlendMode.srcIn),
            height: 60,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    context.l10n.from,
                    style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                  ),
                  SwapAmountInfo(
                    amount: _swap.fromAmount,
                    token: _swap.fromToken,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    context.l10n.to,
                    style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                  ),
                  SwapAmountInfo(
                    amount: _swap.toAmount,
                    token: _swap.toToken,
                  ),
                ],
              ),
              if (_swap.toAmount != null && _swap.toToken != null) ...<Widget>[
                const SizedBox(height: 10),
                const SyriusDivider(),
                const SizedBox(height: 6),
                ExchangeRate(
                  fromAmount: _swap.fromAmount,
                  fromToken: _swap.fromToken,
                  toAmount: _swap.toAmount!,
                  toToken: _swap.toToken!,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        HtlcSwapDetailsWidget(swap: _swap),
      ],
    );
  }
}
