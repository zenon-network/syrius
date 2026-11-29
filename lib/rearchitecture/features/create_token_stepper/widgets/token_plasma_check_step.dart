import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Plasma check step for the token creation flow.
class TokenPlasmaCheckStep extends StatelessWidget {
  /// Creates a [TokenPlasmaCheckStep].
  const TokenPlasmaCheckStep({
    required this.addressController,
    required this.onNextPressed,
    super.key,
  });

  /// Selected address controller displayed by the address summary card.
  final TextEditingController addressController;

  /// Called when the user can continue to the next step.
  final VoidCallback onNextPressed;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PlasmaInfo?>(
      future: zenon!.embedded.plasma.get(Address.parse(kSelectedAddress!)),
      builder: (_, AsyncSnapshot<PlasmaInfo?> snapshot) {
        if (snapshot.hasError) {
          return SyriusErrorWidget(snapshot.error!);
        } else if (snapshot.hasData) {
          return _Populated(
            addressController: addressController,
            onNextPressed: onNextPressed,
            plasmaInfo: snapshot.data!,
          );
        }
        return const SyriusLoadingWidget();
      },
    );
  }
}

class _Populated extends StatelessWidget {
  const _Populated({
    required this.addressController,
    required this.onNextPressed,
    required this.plasmaInfo,
  });

  final TextEditingController addressController;
  final VoidCallback onNextPressed;
  final PlasmaInfo plasmaInfo;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool hasEnoughPlasma =
        plasmaInfo.currentPlasma >= kIssueTokenPlasmaAmountNeeded;
    final double progress =
        (plasmaInfo.currentPlasma / kIssueTokenPlasmaAmountNeeded).clamp(
          0.0,
          1.0,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.plasmaCheck,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.morePlasmaRequired,
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.l10n.address.toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          addressController.text,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.monoStyle(
                            fontSize: 12.5,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SyriusStatusBadge(
                    label: hasEnoughPlasma
                        ? context.l10n.ready
                        : context.l10n.plasma,
                    tone: hasEnoughPlasma
                        ? SyriusBadgeTone.success
                        : SyriusBadgeTone.warning,
                    icon: hasEnoughPlasma
                        ? Icons.check_rounded
                        : Icons.bolt_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SyriusPlasmaBar(progress: progress),
              const SizedBox(height: 8),
              Text(
                '${plasmaInfo.currentPlasma} / $kIssueTokenPlasmaAmountNeeded '
                '${context.l10n.plasma}',
                style: tokens.monoStyle(fontSize: 12, color: tokens.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        SyriusGradientButton(
          key: const Key('token_plasma_next_button'),
          label: context.l10n.next,
          onPressed: hasEnoughPlasma ? onNextPressed : null,
        ),
      ],
    );
  }
}
