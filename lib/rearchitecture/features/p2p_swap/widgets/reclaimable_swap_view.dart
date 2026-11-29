import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/svg.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Reclaimable native P2P swap content.
class ReclaimableSwapView extends StatelessWidget {
  /// Creates a [ReclaimableSwapView].
  const ReclaimableSwapView({required this._swap, super.key});

  final HtlcSwap _swap;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<ReclaimDepositBloc>(
      create: (_) => ReclaimDepositBloc(
        accountBlockUtils: AccountBlockUtils(publishSuccessNotification: false),
        walletAddressesProvider: () => kDefaultAddressList,
        zenon: zenon!,
        zenonAddressUtils: ZenonAddressUtils(),
      ),
      child: _View(swap: _swap),
    );
  }
}

class _View extends StatefulWidget {
  const _View({required this._swap});

  final HtlcSwap _swap;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final ({int expirationTime, String id}) fundedHtlc =
        widget._swap.fundedHtlc!;
    final Duration remainingDuration = Duration(
      seconds: fundedHtlc.expirationTime - DateTime.now().unixTimestamp,
    );
    final bool canReclaim = remainingDuration.inSeconds <= 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(
          child: SizedBox.square(
            dimension: 60,
            child: SvgPicture.asset(
              'assets/svg/ic_unsuccessful_symbol.svg',
              colorFilter: ColorFilter.mode(tokens.warning, BlendMode.srcIn),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          canReclaim
              ? context.l10n.swapUnsuccessful
              : context.l10n.swapUnsuccessfulWaitForExpiration,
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
                context.l10n.depositedAmount,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
              SwapAmountInfo(
                amount: widget._swap.fromAmount,
                token: widget._swap.fromToken,
              ),
            ],
          ),
        ),
        if (remainingDuration.inSeconds > 0) ...<Widget>[
          const SizedBox(height: 12),
          TweenAnimationBuilder<Duration>(
            duration: remainingDuration,
            tween: Tween<Duration>(
              begin: remainingDuration,
              end: Duration.zero,
            ),
            onEnd: () => setState(() {}),
            builder: (_, Duration duration, _) {
              if (duration.inSeconds <= 0) {
                return const SizedBox.shrink();
              }
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      context.l10n.depositExpiresIn,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                    Text(
                      duration.toString().split('.').first,
                      style: tokens.monoStyle(color: tokens.textPrimary),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
        if (canReclaim) ...<Widget>[
          const SizedBox(height: 14),
          ReclaimDepositButton(
            depositId: fundedHtlc.id,
            isEnabled: true,
            text: context.l10n.reclaimDeposit,
            loadingText: context.l10n.reclaimingFundsPleaseWait,
            successMessage: context.l10n.swapReclaimBlockCreated,
          ),
        ],
        const SizedBox(height: 12),
        HtlcSwapDetailsWidget(swap: widget._swap),
      ],
    );
  }
}
