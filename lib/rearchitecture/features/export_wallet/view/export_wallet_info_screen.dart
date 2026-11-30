import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/view/export_wallet_password_screen.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Step 1 of the Seed Vault export flow explaining offline backup requirements.
class ExportWalletInfoScreen extends StatefulWidget {
  /// Creates an [ExportWalletInfoScreen].
  const ExportWalletInfoScreen(
    this._seed, {
    this._backupWalletFlow = false,
    this._onExportSuccess,
    super.key,
  });

  final String _seed;
  final bool _backupWalletFlow;
  final FutureOr<void> Function()? _onExportSuccess;

  @override
  State<ExportWalletInfoScreen> createState() => _ExportWalletInfoScreenState();
}

class _ExportWalletInfoScreenState extends State<ExportWalletInfoScreen> {
  bool _isSecure = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(isCompact ? 16 : 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: SyriusCard(
                  bordered: true,
                  borderRadius: 12,
                  padding: EdgeInsets.fromLTRB(
                    isCompact ? 18 : 28,
                    isCompact ? 20 : 24,
                    isCompact ? 18 : 28,
                    isCompact ? 20 : 26,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          SyriusGhostButton(
                            label: context.l10n.back,
                            icon: Icons.chevron_left,
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              context.l10n.exportSeedVault,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SyriusHorizontalStepper(
                        steps: <String>[
                          context.l10n.seedVault,
                          context.l10n.password,
                        ],
                        currentStep: 0,
                      ),
                      const SizedBox(height: 20),
                      _buildExplanationBox(context, tokens),
                      const SizedBox(height: 20),
                      _buildSeedVaultIcons(
                        context,
                        tokens,
                        isCompact: isCompact,
                      ),
                      const SizedBox(height: 18),
                      Divider(height: 1, color: tokens.border),
                      const SizedBox(height: 12),
                      _buildConfirmationCheckbox(context, tokens),
                      const SizedBox(height: 20),
                      _buildActionButtons(context),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExplanationBox(BuildContext context, SyriusThemeTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Text(
        context.l10n.seedVaultBackupExplanation,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.5,
          color: tokens.textPrimary,
        ),
      ),
    );
  }

  Widget _buildSeedVaultIcons(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isCompact,
  }) {
    final double gap = isCompact ? 6 : 10;
    return Row(
      children: <Widget>[
        Expanded(
          child: _buildConceptTile(
            tokens: tokens,
            icon: SvgPicture.asset(
              'assets/svg/ic_seed.svg',
              colorFilter: ColorFilter.mode(tokens.qsrBlue, BlendMode.srcIn),
              height: isCompact ? 24 : 28,
            ),
            label: context.l10n.seed,
          ),
        ),
        SizedBox(width: gap),
        Icon(Icons.add_rounded, size: 16, color: tokens.textMuted),
        SizedBox(width: gap),
        Expanded(
          child: _buildConceptTile(
            tokens: tokens,
            icon: Icon(
              Icons.key_rounded,
              size: isCompact ? 24 : 28,
              color: tokens.error,
            ),
            label: context.l10n.seedVaultKey,
          ),
        ),
        SizedBox(width: gap),
        Icon(Icons.arrow_forward_rounded, size: 16, color: tokens.textMuted),
        SizedBox(width: gap),
        Expanded(
          child: _buildConceptTile(
            tokens: tokens,
            icon: SvgPicture.asset(
              'assets/svg/ic_vault_seed.svg',
              colorFilter: ColorFilter.mode(tokens.znnGreen, BlendMode.srcIn),
              height: isCompact ? 24 : 28,
            ),
            label: context.l10n.seedVault,
          ),
        ),
      ],
    );
  }

  Widget _buildConceptTile({
    required SyriusThemeTokens tokens,
    required Widget icon,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          icon,
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: tokens.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmationCheckbox(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return InkWell(
      onTap: () => setState(() => _isSecure = !_isSecure),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _isSecure,
                onChanged: (bool? value) {
                  setState(() {
                    _isSecure = value ?? false;
                  });
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.l10n.willSecurelyStoreSeedVault,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    return Row(
      children: <Widget>[
        SyriusPillButton(
          label: context.l10n.goBack,
          onPressed: () => Navigator.of(context).pop(),
        ),
        const Spacer(),
        SyriusGradientButton(
          key: const Key('export_wallet_info_continue_button'),
          label: context.l10n.continueText,
          onPressed: _isSecure
              ? () {
                  NavigationUtils.push(
                    context,
                    ExportWalletPasswordScreen(
                      widget._seed,
                      backupWalletFlow: widget._backupWalletFlow,
                      onExportSuccess: widget._onExportSuccess,
                    ),
                  );
                }
              : null,
        ),
      ],
    );
  }
}
