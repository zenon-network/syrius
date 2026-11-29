import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_vector_icons/flutter_vector_icons.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/view/export_wallet_password_screen.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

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
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            if (isCompact) {
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const CompactStepProgressBar(
                          currentLevel: 1,
                          numLevels: 2,
                        ),
                        const SizedBox(height: 20),
                        Center(
                          child: SvgPicture.asset(
                            'assets/svg/ic_export_seed.svg',
                            colorFilter: const ColorFilter.mode(
                              AppColors.znnColor,
                              BlendMode.srcIn,
                            ),
                            height: 44,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          context.l10n.exportSeedVault,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        const SizedBox(height: 16),
                        _buildExplanationBox(context, isCompact: true),
                        const SizedBox(height: 20),
                        _buildSeedVaultIcons(context, isCompact: true),
                        const SizedBox(height: 20),
                        _buildConfirmationCheckbox(context, isCompact: true),
                        const SizedBox(height: 24),
                        _buildActionButtons(context, isCompact: true),
                      ],
                    ),
                  ),
                ),
              );
            }

            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 60).clamp(
                    0.0,
                    double.infinity,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    const ProgressBar(currentLevel: 1, numLevels: 2),
                    const SizedBox(height: 16),
                    SvgPicture.asset(
                      'assets/svg/ic_export_seed.svg',
                      colorFilter: const ColorFilter.mode(
                        AppColors.znnColor,
                        BlendMode.srcIn,
                      ),
                      height: 55,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      context.l10n.exportSeedVault,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineLarge,
                    ),
                    const SizedBox(height: 16),
                    _buildExplanationBox(context, isCompact: false),
                    const SizedBox(height: 16),
                    _buildSeedVaultIcons(context, isCompact: false),
                    const SizedBox(height: 16),
                    _buildConfirmationCheckbox(context, isCompact: false),
                    const SizedBox(height: 16),
                    _buildActionButtons(context, isCompact: false),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildExplanationBox(BuildContext context, {required bool isCompact}) {
    if (isCompact) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
        ),
        child: Text(
          context.l10n.seedVaultBackupExplanation,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge!.copyWith(color: Colors.white, height: 1.45),
          textAlign: TextAlign.start,
        ),
      );
    }

    final double seedFieldsGridWidth = MediaQuery.sizeOf(context).width * 0.5;
    return Container(
      width: seedFieldsGridWidth,
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 50),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.secondaryContainer,
        borderRadius: const BorderRadius.all(Radius.circular(10)),
      ),
      child: Text(
        context.l10n.seedVaultBackupExplanation,
        style: Theme.of(
          context,
        ).textTheme.bodyLarge!.copyWith(color: Colors.white),
        textAlign: TextAlign.justify,
      ),
    );
  }

  Widget _buildSeedVaultIcons(BuildContext context, {required bool isCompact}) {
    final double iconSize = isCompact ? 38 : 50;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: isCompact ? 0 : MediaQuery.sizeOf(context).width * 0.2,
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: isCompact ? 24 : 32,
        runSpacing: 16,
        children: <Widget>[
          Column(
            children: <Widget>[
              SvgPicture.asset(
                'assets/svg/ic_seed.svg',
                colorFilter: const ColorFilter.mode(
                  AppColors.qsrColor,
                  BlendMode.srcIn,
                ),
                height: iconSize,
              ),
              const SizedBox(height: 8),
              Text(
                context.l10n.seed,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ],
          ),
          Column(
            children: <Widget>[
              Icon(
                SimpleLineIcons.key,
                size: iconSize,
                color: AppColors.errorColor,
              ),
              const SizedBox(height: 8),
              Text(
                context.l10n.seedVaultKey,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ],
          ),
          Column(
            children: <Widget>[
              SvgPicture.asset(
                'assets/svg/ic_vault_seed.svg',
                colorFilter: const ColorFilter.mode(
                  AppColors.znnColor,
                  BlendMode.srcIn,
                ),
                height: iconSize,
              ),
              const SizedBox(height: 8),
              Text(
                context.l10n.seedVault,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmationCheckbox(
    BuildContext context, {
    required bool isCompact,
  }) {
    final Widget checkbox = Checkbox(
      value: _isSecure,
      checkColor: Colors.black,
      activeColor: AppColors.znnColor,
      onChanged: (bool? value) {
        setState(() {
          _isSecure = value ?? false;
        });
      },
    );

    if (isCompact) {
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          setState(() {
            _isSecure = !_isSecure;
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: <Widget>[
              checkbox,
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  context.l10n.willSecurelyStoreSeedVault,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        checkbox,
        Flexible(
          child: Text(
            context.l10n.willSecurelyStoreSeedVault,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButtons(BuildContext context, {required bool isCompact}) {
    final Widget goBackButton = OnboardingButton(
      onPressed: () {
        Navigator.of(context).pop();
      },
      text: context.l10n.goBack,
    );
    final Widget continueButton = OnboardingButton(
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
      text: context.l10n.continueText,
    );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          goBackButton,
          const SizedBox(height: 12),
          continueButton,
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        goBackButton,
        kSpacingBetweenActionButtons,
        continueButton,
      ],
    );
  }
}
