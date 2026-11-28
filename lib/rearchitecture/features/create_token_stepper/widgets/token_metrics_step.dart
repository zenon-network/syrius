import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/create_token_stepper/utils/token_validation_utils.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Step that collects token decimal and supply metrics (Screen 25).
class TokenMetricsStep extends StatefulWidget {
  /// Creates a [TokenMetricsStep].
  const TokenMetricsStep({
    required this.maxSupplyController,
    required this.onBackPressed,
    required this.onContinuePressed,
    required this.tokenData,
    required this.totalSupplyController,
    super.key,
  });

  /// Controller for max supply input.
  final TextEditingController maxSupplyController;

  /// Called when the user wants to go back.
  final VoidCallback onBackPressed;

  /// Called when the user can continue.
  final VoidCallback onContinuePressed;

  /// Token data draft updated by this step.
  final ValueNotifier<NewTokenData> tokenData;

  /// Controller for total supply input.
  final TextEditingController totalSupplyController;

  @override
  State<TokenMetricsStep> createState() => _TokenMetricsStepState();
}

class _TokenMetricsStepState extends State<TokenMetricsStep> {
  String get _maxSupply => widget.maxSupplyController.text;

  bool get _isMintable => widget.tokenData.value.isMintable;

  int get _decimals => widget.tokenData.value.decimals;

  String? get _maxSupplyError => _isMintable
      ? InputValidators.correctValue(
          _maxSupply,
          kBigP255m1,
          _decimals,
          kMinTokenTotalMaxSupply,
          canBeEqualToMin: true,
          l10n: context.l10n,
        )
      : InputValidators.isMaxSupplyZero(_maxSupply, l10n: context.l10n);

  String get _totalSupply => widget.totalSupplyController.text;

  String? get _totalSupplyError => InputValidators.correctValue(
    _totalSupply,
    _isMintable
        ? _maxSupply.isNotEmpty
              ? _maxSupply.extractDecimals(_decimals)
              : kBigP255m1
        : kBigP255m1,
    _decimals,
    _isMintable ? BigInt.zero : kMinTokenTotalMaxSupply,
    canBeEqualToMin: true,
    l10n: context.l10n,
  );

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.totalSupplyController,
        widget.maxSupplyController,
      ]),
      builder: (_, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        context.l10n.decimalsLabel.toUpperCase(),
                        style: tokens.microLabelStyle(),
                      ),
                      SyriusStatusBadge(label: '$_decimals'),
                    ],
                  ),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: tokens.znnGreen,
                      inactiveTrackColor: tokens.border,
                      thumbColor: tokens.znnGreen,
                      overlayColor: tokens.znnGreen.withValues(alpha: 0.16),
                      trackHeight: 4,
                    ),
                    child: Slider(
                      key: const Key('token_decimals_slider'),
                      value: _decimals
                          .clamp(kTokenDecimalsMin, kTokenDecimalsMax)
                          .toDouble(),
                      min: kTokenDecimalsMin.toDouble(),
                      max: kTokenDecimalsMax.toDouble(),
                      divisions: kTokenDecimalsMax - kTokenDecimalsMin,
                      onChanged: (double value) {
                        widget.tokenData.value = widget.tokenData.value
                            .copyWith(decimals: value.toInt());
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (_isMintable) ...<Widget>[
              Text(
                context.l10n.maxSupply.toUpperCase(),
                style: tokens.microLabelStyle(),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const Key('token_max_supply_field'),
                inputFormatters: FormatUtils.getAmountTextInputFormatters(
                  widget.maxSupplyController.text,
                ),
                controller: widget.maxSupplyController,
                style: tokens.monoStyle(
                  fontSize: 15,
                  color: tokens.textPrimary,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surfaceElevated,
                  errorText: _maxSupply.isNotEmpty ? _maxSupplyError : null,
                  hintText: context.l10n.maxSupply,
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text(
              context.l10n.totalSupply.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('token_total_supply_field'),
              inputFormatters: FormatUtils.getAmountTextInputFormatters(
                widget.totalSupplyController.text,
              ),
              controller: widget.totalSupplyController,
              style: tokens.monoStyle(fontSize: 15, color: tokens.textPrimary),
              decoration: InputDecoration(
                filled: true,
                fillColor: tokens.surfaceElevated,
                errorText: _totalSupply.isNotEmpty ? _totalSupplyError : null,
                hintText: context.l10n.totalSupply,
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.goBack,
                  onPressed: widget.onBackPressed,
                ),
                const SizedBox(width: 10),
                SyriusGradientButton(
                  key: const Key('token_metrics_next_button'),
                  label: context.l10n.continueText,
                  onPressed: _areTokenMetricsCorrect()
                      ? _onContinuePressed
                      : null,
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  bool _areTokenMetricsCorrect() => validateTokenSupplyMetrics(
    isMintable: _isMintable,
    totalSupplyText: _totalSupply,
    maxSupplyText: _maxSupply,
    decimals: _decimals,
  ).isValid;

  void _onContinuePressed() {
    final BigInt totalSupply = _totalSupply.extractDecimals(_decimals);
    final BigInt maxSupply = resolveEffectiveTokenMaxSupply(
      isMintable: _isMintable,
      totalSupply: totalSupply,
      maxSupplyInput: _isMintable
          ? _maxSupply.extractDecimals(_decimals)
          : BigInt.zero,
    );
    widget.tokenData.value = widget.tokenData.value.copyWith(
      decimals: _decimals,
      maxSupply: maxSupply,
      totalSupply: totalSupply,
    );
    widget.onContinuePressed();
  }
}
