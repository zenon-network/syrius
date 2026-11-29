import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/onboarding_password_view.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Password creation screen for new wallet onboarding (Step 3 of 4).
class NewWalletPasswordScreen extends StatelessWidget {
  /// Creates a [NewWalletPasswordScreen].
  const NewWalletPasswordScreen(this._seedWords, {super.key});

  final List<String> _seedWords;

  @override
  Widget build(BuildContext context) {
    final List<String> steps = <String>[
      context.l10n.seed,
      context.l10n.confirm,
      context.l10n.password,
      context.l10n.ready,
    ];
    return OnboardingPasswordView(
      currentLevel: 3,
      numLevels: 5,
      steps: steps,
      currentStep: 2,
      showWalletNameField: true,
      popResult: false,
      onConfirmed: (_) {},
      onConfirmedWithName: (String password, String? walletName) {
        NavigationUtils.push(
          context,
          CreateKeyStoreScreen(
            _seedWords.join(' '),
            password,
            walletName: walletName,
            steps: steps,
          ),
        );
      },
    );
  }
}
