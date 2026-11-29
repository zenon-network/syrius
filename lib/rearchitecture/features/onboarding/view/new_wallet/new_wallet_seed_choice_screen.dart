import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Screen generating and presenting a 12- or 24-word recovery seed for backup.
class NewWalletSeedChoiceScreen extends StatelessWidget {
  /// Creates a [NewWalletSeedChoiceScreen].
  const NewWalletSeedChoiceScreen({
    bool? export,
    this._clearAddressesBox,
    super.key,
  }) : _export = export ?? false;

  final bool _export;
  final Future<void> Function()? _clearAddressesBox;

  @override
  Widget build(BuildContext context) {
    return _View(
      export: _export,
      clearAddressesBox: _clearAddressesBox ?? _defaultClearAddressesBox,
    );
  }

  static Future<void> _defaultClearAddressesBox() async {
    final bool addressesBoxExists = await Hive.boxExists(kAddressesBox);
    if (addressesBoxExists) {
      final Box<dynamic> addressesBox = await Hive.openBox<dynamic>(
        kAddressesBox,
      );
      await addressesBox.clear();
    }
  }
}

class _View extends StatefulWidget {
  const _View({required this._export, required this._clearAddressesBox});

  final bool _export;
  final Future<void> Function() _clearAddressesBox;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  bool _isSeed12Selected = false;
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
    unawaited(_clearCachedAddresses());
    _generatedSeed24 = Mnemonic.generateMnemonic(256).split(' ');
    _generatedSeed12 = Mnemonic.generateMnemonic(128).split(' ');
  }

  Future<void> _clearCachedAddresses() async {
    try {
      await widget._clearAddressesBox();
    } on Object catch (error, stackTrace) {
      Logger(
        'NewWalletSeedChoiceScreen',
      ).log(Level.WARNING, '_clearCachedAddresses', error, stackTrace);
    }
  }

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
                        const CompactStepProgressBar(currentLevel: 1),
                        const SizedBox(height: 20),
                        Text(
                          context.l10n.thisIsYourWordsSeed(
                            _isSeed12Selected ? 12 : 24,
                          ),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          context.l10n.writeDownAndExportSeedSafely,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        if (!_isSeedSecure) ...<Widget>[
                          const SizedBox(height: 16),
                          Center(child: _buildSeedChoice()),
                        ],
                        const SizedBox(height: 16),
                        CompactSeedWordsGrid(seedWords: _activeSeedWords),
                        if (!_isSeedSecure) ...<Widget>[
                          const SizedBox(height: 16),
                          _buildBackUpSeedButton(context, isCompact: true),
                        ],
                        const SizedBox(height: 16),
                        _buildConfirmSecureCheckbox(context, isCompact: true),
                        _buildConfirmWrittenDownCheckbox(
                          context,
                          isCompact: true,
                        ),
                        const SizedBox(height: 20),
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
                    Column(
                      children: <Widget>[
                        const ProgressBar(currentLevel: 1),
                        const SizedBox(height: 30),
                        Text(
                          context.l10n.thisIsYourWordsSeed(
                            _isSeed12Selected ? 12 : 24,
                          ),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        kVerticalSpacing,
                        Text(
                          context.l10n.writeDownAndExportSeedSafely,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        kVerticalSpacing,
                        SizedBox(
                          height: 45,
                          child: Visibility(
                            visible: !_isSeedSecure,
                            child: _buildSeedChoice(),
                          ),
                        ),
                        kVerticalSpacing,
                        _buildSeedGrid(),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 40,
                      child: Visibility(
                        visible: !_isSeedSecure,
                        child: _buildBackUpSeedButton(
                          context,
                          isCompact: false,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Column(
                      children: <Widget>[
                        _buildConfirmSecureCheckbox(context, isCompact: false),
                        _buildConfirmWrittenDownCheckbox(
                          context,
                          isCompact: false,
                        ),
                      ],
                    ),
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

  Widget _buildSeedGrid() {
    return SeedGrid(
      _activeSeedWords,
      enableSeedInputFields: false,
      key: _seedGridKey,
    );
  }

  Widget _buildSeedChoice() {
    return SeedChoice(
      isSeed12Selected: _isSeed12Selected,
      onSeed24Selected: () {
        setState(() {
          _isSeedWrittenDown = false;
          _isSeed12Selected = false;
          _seedGridKey.currentState?.changedSeed(_generatedSeed24);
        });
      },
      onSeed12Selected: () {
        setState(() {
          _isSeedWrittenDown = false;
          _isSeed12Selected = true;
          _seedGridKey.currentState?.changedSeed(_generatedSeed12);
        });
      },
    );
  }

  Widget _buildBackUpSeedButton(
    BuildContext context, {
    required bool isCompact,
  }) {
    return Consumer<ValueNotifier<List<String>>>(
      builder: (_, ValueNotifier<List<String>> exportedSeed, _) => Container(
        decoration: BoxDecoration(
          color: _isSeedExported(exportedSeed.value)
              ? AppColors.znnColor
              : Colors.transparent,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          border: Border.all(color: AppColors.znnColor),
        ),
        child: InkWell(
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          onTap: () {
            final String seed = _activeSeedWords.join(' ');
            NavigationUtils.push(context, ExportWalletInfoScreen(seed));
          },
          child: FocusableActionDetector(
            child: SizedBox(
              height: isCompact ? 44 : 50,
              width: isCompact ? double.infinity : 150,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  ColoredBox(
                    color: Colors.transparent,
                    child: SvgPicture.asset(
                      'assets/svg/ic_export_seed.svg',
                      colorFilter: ColorFilter.mode(
                        Theme.of(context).textTheme.headlineSmall!.color!,
                        BlendMode.srcIn,
                      ),
                      height: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    context.l10n.exportSeed,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildConfirmSecureCheckbox(
    BuildContext context, {
    required bool isCompact,
  }) {
    final Widget checkbox = Checkbox(
      value: _isSeedSecure,
      checkColor: Theme.of(context).colorScheme.primary,
      activeColor: AppColors.znnColor,
      onChanged: (bool? value) {
        setState(() {
          _isSeedSecure = value ?? false;
        });
      },
    );

    if (isCompact) {
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          setState(() {
            _isSeedSecure = !_isSeedSecure;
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
                  context.l10n.backedUpSeedInSafeLocation,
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
            context.l10n.backedUpSeedInSafeLocation,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
      ],
    );
  }

  Widget _buildConfirmWrittenDownCheckbox(
    BuildContext context, {
    required bool isCompact,
  }) {
    final Widget checkbox = Checkbox(
      value: _isSeedWrittenDown,
      checkColor: Theme.of(context).colorScheme.primary,
      activeColor: AppColors.znnColor,
      onChanged: (bool? value) {
        setState(() {
          _isSeedWrittenDown = value ?? false;
        });
      },
    );

    if (isCompact) {
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          setState(() {
            _isSeedWrittenDown = !_isSeedWrittenDown;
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
                  context.l10n.writtenDownMySeed,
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
            context.l10n.writtenDownMySeed,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButtons(BuildContext context, {required bool isCompact}) {
    final bool isSeedGridReady =
        !(_seedGridKey.currentState?.continueButtonDisabled ?? false);
    final bool canContinue =
        _isSeedSecure && _isSeedWrittenDown && isSeedGridReady;

    final Widget goBackButton = OnboardingButton(
      onPressed: () {
        if (widget._export) {
          Navigator.popUntil(
            context,
            ModalRoute.withName(AccessWalletScreen.route),
          );
        } else {
          Navigator.pop(context);
        }
      },
      text: context.l10n.goBack,
    );
    final Widget continueButton = OnboardingButton(
      onPressed: canContinue
          ? () {
              NavigationUtils.push(
                context,
                NewWalletConfirmSeedScreen(_activeSeedWords),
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

  bool _isSeedExported(List<String> exportedSeeds) =>
      exportedSeeds.contains(_activeSeedWords.join(' '));
}
