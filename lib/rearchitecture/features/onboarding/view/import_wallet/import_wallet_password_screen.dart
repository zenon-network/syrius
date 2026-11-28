import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/onboarding_password_view.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Password creation screen for importing a wallet from a seed or keyfile
/// (Step 2 of 3).
class ImportWalletPasswordScreen extends StatelessWidget {
  /// Creates an [ImportWalletPasswordScreen].
  const ImportWalletPasswordScreen(
    this._seed, {
    this._progressBarNumLevels = 4,
    super.key,
  });

  final String _seed;
  final int _progressBarNumLevels;

  @override
  Widget build(BuildContext context) {
    final List<String> steps = <String>[
      context.l10n.seedOrFile,
      context.l10n.password,
      context.l10n.ready,
    ];
    return OnboardingPasswordView(
      currentLevel: 2,
      numLevels: _progressBarNumLevels,
      steps: steps,
      currentStep: 1,
      showWalletNameField: true,
      onConfirmed: (_) {},
      onConfirmedWithName: (String password, String? walletName) {
        NavigationUtils.push(
          context,
          CreateKeyStoreScreen(
            _seed,
            password,
            walletName: walletName,
            progressBarNumLevels: _progressBarNumLevels,
            steps: steps,
          ),
        );
      },
    );
  }
}
