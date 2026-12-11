import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Plasma check step for the pillar creation flow.
class PillarPlasmaCheckStep extends StatelessWidget {
  /// Creates a [PillarPlasmaCheckStep].
  const PillarPlasmaCheckStep({
    required this.addressController,
    required this.onNextPressed,
    super.key,
  });

  /// Selected address controller displayed in the read-only address card.
  final TextEditingController addressController;

  /// Called when the user can continue to the next step.
  final VoidCallback onNextPressed;

  @override
  Widget build(BuildContext context) => NodePlasmaCheckStep(
    addressController: addressController,
    onNextPressed: onNextPressed,
    requiredPlasma: kPillarPlasmaAmountNeeded,
    nextButtonKey: const Key('pillar_plasma_next_button'),
  );
}
