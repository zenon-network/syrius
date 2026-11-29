import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/complete_swap/widgets/complete_swap_button.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swap/model/p2p_swap.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/loading_info_text.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Active P2P swap content.
class ActiveSwapView extends StatefulWidget {
  /// Creates an [ActiveSwapView].
  const ActiveSwapView({required this._swap, super.key});

  final HtlcSwap _swap;

  @override
  State<ActiveSwapView> createState() => _ActiveSwapViewState();
}

class _ActiveSwapViewState extends State<ActiveSwapView> {
  bool _shouldShowIncorrectAmountInstructions = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HtlcCard.sending(context: context, swap: widget._swap),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tokens.surfaceLevel3,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.border),
              ),
              child: Icon(
                Icons.arrow_downward_rounded,
                size: 15,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ),
        HtlcCard.receiving(context: context, swap: widget._swap),
        const SizedBox(height: 14),
        _buildBottomSection(tokens, widget._swap),
      ],
    );
  }

  Widget _buildBottomSection(SyriusThemeTokens tokens, HtlcSwap swap) {
    if (swap.counterHtlcId == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              context.l10n.shareDepositIdWithCounterparty,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: tokens.textSecondary,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 14),
          SyriusPillButton(
            label: context.l10n.copyDepositId,
            icon: Icons.copy_rounded,
            onPressed: () =>
                ClipboardUtils.copyToClipboard(swap.initialHtlcId, context),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: _buildExchangeRateWidget(swap),
        ),
        const SizedBox(height: 12),
        if (swap.direction == P2pSwapDirection.outgoing)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (swap.toToken != null &&
                  !isTrustedToken(swap.toToken!.tokenStandard.toString())) ...<
                Widget
              >[
                _buildWarningBanner(
                  tokens,
                  context.l10n.verifyNonFavoriteToken(
                    swap.toToken?.tokenStandard.toString() ?? '',
                  ),
                ),
                const SizedBox(height: 10),
              ],
              _buildExpirationWarningForOutgoingSwap(tokens, swap),
              CompleteSwapButton(swap: swap),
              const SizedBox(height: 10),
              Center(child: _buildIncorrectAmountButton(tokens, swap)),
            ],
          ),
        if (swap.direction == P2pSwapDirection.incoming)
          LoadingInfoText(
            text: context.l10n.waitingForCounterpartyKeepRunning,
            tooltipText: context.l10n.walletNotAutoLocked,
          ),
      ],
    );
  }

  Widget _buildWarningBanner(SyriusThemeTokens tokens, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 16, color: tokens.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.textPrimary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpirationWarningForOutgoingSwap(
    SyriusThemeTokens tokens,
    HtlcSwap swap,
  ) {
    const Duration warningThreshold = Duration(minutes: 10);
    final Duration timeToCompleteSwap =
        Duration(
          seconds:
              swap.counterHtlcExpirationTime! - DateTime.now().unixTimestamp,
        ) -
        kMinSafeTimeToCompleteSwap;
    return TweenAnimationBuilder<Duration>(
      duration: timeToCompleteSwap,
      tween: Tween<Duration>(begin: timeToCompleteSwap, end: Duration.zero),
      onEnd: () => setState(() {}),
      builder: (_, Duration duration, _) {
        if (timeToCompleteSwap > warningThreshold) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _buildWarningBanner(
            tokens,
            context.l10n.swapExpiresIn(duration.toString().split('.').first),
          ),
        );
      },
    );
  }

  Widget _buildIncorrectAmountButton(SyriusThemeTokens tokens, HtlcSwap swap) {
    return AnimatedCrossFade(
      duration: const Duration(milliseconds: 120),
      firstCurve: Curves.easeInOut,
      firstChild: SyriusGhostButton(
        label: context.l10n.receivingWrongTokenOrAmount,
        onPressed: () => setState(() {
          _shouldShowIncorrectAmountInstructions = true;
        }),
      ),
      secondChild: _buildIncorrectAmountInstructions(
        tokens,
        swap.initialHtlcExpirationTime,
      ),
      crossFadeState: _shouldShowIncorrectAmountInstructions
          ? CrossFadeState.showSecond
          : CrossFadeState.showFirst,
    );
  }

  Widget _buildIncorrectAmountInstructions(
    SyriusThemeTokens tokens,
    int expirationTime,
  ) {
    return Text(
      context.l10n.waitToReclaimIncorrectDeposit(
        FormatUtils.formatDate(
          expirationTime * Duration.millisecondsPerSecond,
          dateFormat: kDefaultDateTimeFormat,
        ),
      ),
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 12.5,
        color: tokens.textSecondary,
        height: 1.4,
      ),
    );
  }

  Widget _buildExchangeRateWidget(HtlcSwap swap) {
    final BigInt? toAmount = swap.toAmount;
    final Token? toToken = swap.toToken;
    if (toAmount == null || toToken == null) {
      return const SizedBox.shrink();
    }

    return ExchangeRate(
      fromAmount: swap.fromAmount,
      fromToken: swap.fromToken,
      toAmount: toAmount,
      toToken: toToken,
    );
  }
}
