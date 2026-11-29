import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/utils/pillar_rules_utils.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Plasma check step for the sentinel creation flow.
class SentinelPlasmaCheckStep extends StatelessWidget {
  /// Creates a [SentinelPlasmaCheckStep].
  const SentinelPlasmaCheckStep({
    required this.addressController,
    required this.onNextPressed,
    super.key,
  });

  /// Selected address controller displayed in the read-only header.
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
        return const Padding(
          padding: EdgeInsets.all(8),
          child: SyriusLoadingWidget(),
        );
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
    final bool sufficient = hasSufficientSpawnPlasma(
      currentPlasma: plasmaInfo.currentPlasma,
      requiredPlasma: kSentinelPlasmaAmountNeeded,
    );
    final double ratio = kSentinelPlasmaAmountNeeded > 0
        ? (plasmaInfo.currentPlasma / kSentinelPlasmaAmountNeeded).clamp(
            0.0,
            1.0,
          )
        : 1.0;
    final String address = addressController.text;
    final String label = kAddressLabelMap[address] ?? address;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.plasmaCheck,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          sufficient
              ? context.l10n.sufficientPlasma
              : context.l10n.morePlasmaRequired,
          style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
        ),
        const SizedBox(height: 18),
        SyriusCard(
          backgroundColor: tokens.surfaceElevated,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.l10n.owner.toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        if (label != address) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            address,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SyriusStatusBadge(
                    label: sufficient
                        ? context.l10n.sufficientPlasma
                        : context.l10n.plasma,
                    tone: sufficient
                        ? SyriusBadgeTone.success
                        : SyriusBadgeTone.warning,
                    icon: sufficient
                        ? Icons.check_rounded
                        : Icons.bolt_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SyriusPlasmaBar(progress: ratio),
              const SizedBox(height: 8),
              Text(
                '${plasmaInfo.currentPlasma} / $kSentinelPlasmaAmountNeeded '
                '${context.l10n.plasma.toLowerCase()}',
                style: tokens.monoStyle(
                  fontSize: 12,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        KeyedSubtree(
          key: const Key('sentinel_plasma_next_button'),
          child: SyriusGradientButton(
            label: context.l10n.next,
            height: 38,
            onPressed: sufficient ? onNextPressed : null,
          ),
        ),
      ],
    );
  }
}
