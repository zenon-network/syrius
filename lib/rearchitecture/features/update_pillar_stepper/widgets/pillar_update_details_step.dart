import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Details step for updating a pillar.
class PillarUpdateDetailsStep extends StatelessWidget {
  /// Creates a [PillarUpdateDetailsStep].
  const PillarUpdateDetailsStep({
    required this.onCancelPressed,
    required this.onNextPressed,
    required this.pillarNameController,
    required this.pillarProducerController,
    required this.pillarRewardController,
    super.key,
  });

  /// Called when the user cancels the update flow.
  final VoidCallback onCancelPressed;

  /// Called when valid details can continue to the next step.
  final VoidCallback onNextPressed;

  /// Controller containing the immutable pillar name.
  final TextEditingController pillarNameController;

  /// Controller containing the reward address.
  final TextEditingController pillarRewardController;

  /// Controller containing the producer address.
  final TextEditingController pillarProducerController;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        pillarRewardController,
        pillarProducerController,
      ]),
      builder: (_, _) {
        final bool rewardIsThisAddress =
            pillarRewardController.text.trim() == kSelectedAddress;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              context.l10n.pillarDetails,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.pillarName.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: pillarNameController,
              enabled: false,
              style: TextStyle(fontSize: 14, color: tokens.textSecondary),
              decoration: _fieldDecoration(
                tokens,
                hintText: context.l10n.pillarName,
                fillColor: tokens.surfaceSubtle,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.pillarProducerAddress.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            TextFormField(
              autovalidateMode: AutovalidateMode.onUserInteraction,
              controller: pillarProducerController,
              style: tokens.monoStyle(color: tokens.textPrimary),
              decoration: _fieldDecoration(
                tokens,
                hintText: context.l10n.pillarProducerAddress,
                suffixIcon: IconButton(
                  tooltip: context.l10n.addresses,
                  iconSize: 17,
                  color: tokens.textSecondary,
                  onPressed: () => unawaited(
                    _openContactsPicker(context, pillarProducerController),
                  ),
                  icon: const Icon(Icons.menu_book_outlined),
                ),
              ),
              validator: (String? value) =>
                  InputValidators.validatePillarMomentumAddress(
                    value,
                    l10n: context.l10n,
                  ),
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.pillarProducerAddressDifferentSeed,
              style: TextStyle(fontSize: 12, color: tokens.textMuted),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.pillarRewardAddress.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            TextFormField(
              autovalidateMode: AutovalidateMode.onUserInteraction,
              controller: pillarRewardController,
              style: tokens.monoStyle(color: tokens.textPrimary),
              decoration: _fieldDecoration(
                tokens,
                hintText: context.l10n.pillarRewardAddress,
                suffixIcon: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          final String? selected = kSelectedAddress;
                          if (selected != null) {
                            pillarRewardController.text = selected;
                          }
                        },
                        child: SyriusStatusBadge(
                          label: context.l10n.thisAddress,
                          tone: rewardIsThisAddress
                              ? SyriusBadgeTone.success
                              : SyriusBadgeTone.neutral,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              validator: (String? value) =>
                  InputValidators.checkAddress(value, l10n: context.l10n),
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.addressToCollectRewards,
              style: TextStyle(fontSize: 12, color: tokens.textMuted),
            ),
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.cancel,
                  height: 38,
                  onPressed: onCancelPressed,
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  label: context.l10n.next,
                  height: 38,
                  onPressed: _arePillarDetailsValid() ? onNextPressed : null,
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  InputDecoration _fieldDecoration(
    SyriusThemeTokens tokens, {
    required String hintText,
    Color? fillColor,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: fillColor ?? tokens.surfaceElevated,
      hintText: hintText,
      hintStyle: TextStyle(fontSize: 13, color: tokens.textMuted),
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.border),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.borderStrong),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.error),
      ),
    );
  }

  Future<void> _openContactsPicker(
    BuildContext context,
    TextEditingController targetController,
  ) async {
    Map<String, String> contacts = const <String, String>{};
    try {
      contacts = Provider.of<AppUiPreferencesNotifier>(
        context,
        listen: false,
      ).contacts;
    } on ProviderNotFoundException {
      contacts = const <String, String>{};
    }

    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 440,
      builder: (BuildContext dialogContext) {
        final SyriusThemeTokens tokens = dialogContext.syriusTheme;
        return SyriusModalShell(
          title: dialogContext.l10n.addresses,
          child: contacts.isEmpty
              ? SyriusEmptyState(
                  message: dialogContext.l10n.noneYet,
                  compact: true,
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: contacts.entries.map((MapEntry<String, String> e) {
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        e.value,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        e.key,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.monoStyle(
                          fontSize: 12,
                          color: tokens.textMuted,
                        ),
                      ),
                      onTap: () {
                        targetController.text = e.key;
                        Navigator.of(dialogContext).pop();
                      },
                    );
                  }).toList(),
                ),
        );
      },
    );
  }

  bool _arePillarDetailsValid() =>
      InputValidators.checkAddress(pillarRewardController.text) == null &&
      InputValidators.validatePillarMomentumAddress(
            pillarProducerController.text,
          ) ==
          null;
}
