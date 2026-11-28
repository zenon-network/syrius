import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Warns the user about the experimental nature of P2P swaps.
class P2pSwapWarningModal extends StatelessWidget {
  /// Creates a P2P swap warning modal.
  const P2pSwapWarningModal({super.key});

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SyriusModalShell(
        title: context.l10n.p2pSwapWarningTitle,
        leadingIcon: Icons.warning_amber_rounded,
        leadingIconColor: tokens.warning,
        actions: <Widget>[
          SyriusPillButton(
            label: context.l10n.cancel,
            onPressed: () => Navigator.pop(context, false),
          ),
          SyriusGradientButton(
            label: context.l10n.continueText,
            height: 36,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
        child: Text(
          context.l10n.p2pSwapWarningDescription,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: tokens.textSecondary,
          ),
        ),
      ),
    );
  }
}
