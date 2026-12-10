import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/widgets/node_creation_steps.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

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
  Widget build(BuildContext context) => NodePlasmaCheckStep(
    addressController: addressController,
    onNextPressed: onNextPressed,
    requiredPlasma: kSentinelPlasmaAmountNeeded,
    nextButtonKey: const Key('sentinel_plasma_next_button'),
  );
}
