import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Screen generating and presenting a 12- or 24-word recovery seed for backup
/// (New Wallet Step 1 of 4).
class NewWalletSeedChoiceScreen extends StatelessWidget {
  /// Creates a [NewWalletSeedChoiceScreen].
  ///
  /// The optional [clearAddressesBox] parameter is retained for backwards
  /// compatibility; [ZenonAddressUtils.setAddresses] isolates addresses per
  /// wallet on decryption so this screen does not eagerly clear
  /// `kAddressesBox` when mounted.
  const NewWalletSeedChoiceScreen({
    bool? export,
    // Retained for backwards compatibility with existing callers/tests.
    // ignore: avoid_unused_constructor_parameters
    Future<void> Function()? clearAddressesBox,
    super.key,
  }) : _export = export ?? false;

  final bool _export;

  @override
  Widget build(BuildContext context) {
    return _View(export: _export);
  }
}

class _View extends StatefulWidget {
  const _View({required this._export});

  final bool _export;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  bool _isSeed12Selected = true;
  bool _isSeedSecure = false;
  bool _isSeedWrittenDown = false;

  late final List<String> _generatedSeed24;
  late final List<String> _generatedSeed12;

  final GlobalKey<SeedGridState> _seedGridKey = GlobalKey<SeedGridState>();

  List<String> get _activeSeedWords =>
      _isSeed12Selected ? _generatedSeed12 : _generatedSeed24;

  @override
  void initState() {
    super.initState();
    _generatedSeed24 = Mnemonic.generateMnemonic(256).split(' ');
    _generatedSeed12 = Mnemonic.generateMnemonic(128).split(' ');
  }

  void _onBackPressed(BuildContext context) {
    if (widget._export) {
      Navigator.popUntil(
        context,
        (Route<dynamic> route) =>
            route.settings.name == AccessWalletScreen.route || route.isFirst,
      );
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final bool isSeedGridReady =
        !(_seedGridKey.currentState?.continueButtonDisabled ?? false);
    final bool canContinue =
        _isSeedSecure && _isSeedWrittenDown && isSeedGridReady;

    final Widget wordCountToggle = SyriusSegmentedControl<bool>(
      compact: true,
      selected: _isSeed12Selected,
      onChanged: (bool is12) {
        setState(() {
          _isSeedWrittenDown = false;
          _isSeed12Selected = is12;
          _seedGridKey.currentState?.changedSeed(
            is12 ? _generatedSeed12 : _generatedSeed24,
          );
        });
      },
      options: <SyriusSegmentOption<bool>>[
        SyriusSegmentOption<bool>(
          value: true,
          label: context.l10n.wordsCount(12),
        ),
        SyriusSegmentOption<bool>(
          value: false,
          label: context.l10n.wordsCount(24),
        ),
      ],
    );

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(isCompact ? 16 : 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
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
                      if (isCompact) ...<Widget>[
                        Row(
                          children: <Widget>[
                            SyriusGhostButton(
                              label: context.l10n.back,
                              icon: Icons.chevron_left,
                              onPressed: () => _onBackPressed(context),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                context.l10n.thisIsYourWordsSeed(
                                  _isSeed12Selected ? 12 : 24,
                                ),
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Center(child: wordCountToggle),
                      ] else
                        Row(
                          children: <Widget>[
                            SyriusGhostButton(
                              label: context.l10n.back,
                              icon: Icons.chevron_left,
                              onPressed: () => _onBackPressed(context),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                context.l10n.thisIsYourWordsSeed(
                                  _isSeed12Selected ? 12 : 24,
                                ),
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            wordCountToggle,
                          ],
                        ),
                      const SizedBox(height: 16),
                      SyriusHorizontalStepper(
                        steps: <String>[
                          context.l10n.seed,
                          context.l10n.confirm,
                          context.l10n.password,
                          context.l10n.ready,
                        ],
                        currentStep: 0,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        context.l10n.writeDownAndExportSeedSafely,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (isCompact)
                        CompactSeedWordsGrid(seedWords: _activeSeedWords)
                      else
                        SeedGrid(
                          _activeSeedWords,
                          enableSeedInputFields: false,
                          key: _seedGridKey,
                        ),
                      const SizedBox(height: 16),
                      Divider(height: 1, color: tokens.border),
                      const SizedBox(height: 12),
                      _buildCheckboxRow(
                        tokens: tokens,
                        value: _isSeedSecure,
                        label: context.l10n.backedUpSeedInSafeLocation,
                        onChanged: (bool value) {
                          setState(() => _isSeedSecure = value);
                        },
                      ),
                      const SizedBox(height: 4),
                      _buildCheckboxRow(
                        tokens: tokens,
                        value: _isSeedWrittenDown,
                        label: context.l10n.writtenDownMySeed,
                        onChanged: (bool value) {
                          setState(() => _isSeedWrittenDown = value);
                        },
                      ),
                      const SizedBox(height: 20),
                      if (isCompact)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            SyriusGradientButton(
                              key: const Key('new_wallet_seed_continue_button'),
                              label: context.l10n.continueText,
                              height: 44,
                              expanded: true,
                              onPressed: canContinue
                                  ? () {
                                      NavigationUtils.push(
                                        context,
                                        NewWalletConfirmSeedScreen(
                                          _activeSeedWords,
                                        ),
                                      );
                                    }
                                  : null,
                            ),
                            const SizedBox(height: 10),
                            _buildBackUpSeedButton(context),
                          ],
                        )
                      else
                        Row(
                          children: <Widget>[
                            _buildBackUpSeedButton(context),
                            const Spacer(),
                            SyriusGradientButton(
                              key: const Key('new_wallet_seed_continue_button'),
                              label: context.l10n.continueText,
                              onPressed: canContinue
                                  ? () {
                                      NavigationUtils.push(
                                        context,
                                        NewWalletConfirmSeedScreen(
                                          _activeSeedWords,
                                        ),
                                      );
                                    }
                                  : null,
                            ),
                          ],
                        ),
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

  Widget _buildCheckboxRow({
    required SyriusThemeTokens tokens,
    required bool value,
    required String label,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: value,
                onChanged: (bool? next) => onChanged(next ?? false),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBackUpSeedButton(BuildContext context) {
    final ValueNotifier<List<String>>? exportedNotifier =
        _maybeReadExportedNotifier(context);

    Widget buildButton(List<String> exportedSeeds) {
      final bool exported = _isSeedExported(exportedSeeds);
      return SyriusPillButton(
        label: context.l10n.exportSeed,
        icon: exported ? Icons.check_rounded : Icons.download_outlined,
        highlighted: exported,
        onPressed: () {
          NavigationUtils.push(
            context,
            ExportWalletInfoScreen(_activeSeedWords.join(' ')),
          );
        },
      );
    }

    if (exportedNotifier == null) {
      return buildButton(const <String>[]);
    }

    return ValueListenableBuilder<List<String>>(
      valueListenable: exportedNotifier,
      builder: (_, List<String> exportedSeeds, _) => buildButton(exportedSeeds),
    );
  }

  ValueNotifier<List<String>>? _maybeReadExportedNotifier(
    BuildContext context,
  ) {
    try {
      return Provider.of<ValueNotifier<List<String>>>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  bool _isSeedExported(List<String> exportedSeeds) =>
      exportedSeeds.contains(_activeSeedWords.join(' '));
}
