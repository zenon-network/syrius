import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Shared reskinned password creation form used by new, import, and hardware
/// wallet onboarding flows.
class OnboardingPasswordView extends StatefulWidget {
  /// Creates an [OnboardingPasswordView].
  const OnboardingPasswordView({
    required this._currentLevel,
    required this._numLevels,
    required this._onConfirmed,
    this._steps,
    this._currentStep,
    this._showWalletNameField = false,
    this._initialWalletName,
    this._walletDirectory,
    this._existingWalletNames,
    this._onConfirmedWithName,
    this._headerSpacing = 20,
    this._progressBarSpacing = 14,
    this._popResult,
    super.key,
  });

  final int _currentLevel;
  final int _numLevels;
  final void Function(String password) _onConfirmed;
  final List<String>? _steps;
  final int? _currentStep;
  final bool _showWalletNameField;
  final String? _initialWalletName;
  final Directory? _walletDirectory;
  final List<String>? _existingWalletNames;
  final void Function(String password, String? walletName)?
  _onConfirmedWithName;
  final double _headerSpacing;
  final double _progressBarSpacing;
  final Object? _popResult;

  @override
  State<OnboardingPasswordView> createState() => _OnboardingPasswordViewState();
}

class _OnboardingPasswordViewState extends State<OnboardingPasswordView> {
  final TextEditingController _walletNameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  final GlobalKey<FormState> _passwordKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _confirmPasswordKey = GlobalKey<FormState>();
  final Set<String> _existingWalletNamesLower = <String>{};
  WalletNameValidationError? _submitWalletNameError;

  @override
  void initState() {
    super.initState();
    final String? initialName = widget._initialWalletName;
    if (initialName != null && initialName.isNotEmpty) {
      _walletNameController.text = initialName;
    }
    if (widget._existingWalletNames != null) {
      for (final String name in widget._existingWalletNames!) {
        _existingWalletNamesLower.add(name.trim().toLowerCase());
      }
    } else if (widget._showWalletNameField) {
      unawaited(_loadExistingWalletNames());
    }
    // Preload the Wallet Ready map Lottie during the password step (Screen 46
    // spec note) so the ready screen renders without a first-frame decode jank.
    unawaited(_preloadMapAnimation());
  }

  Future<void> _loadExistingWalletNames() async {
    try {
      final Directory dir =
          widget._walletDirectory ?? znnDefaultWalletDirectory;
      if (!dir.existsSync()) {
        return;
      }
      final Set<String> names = <String>{};
      await for (final FileSystemEntity entity in dir.list()) {
        names.add(p.basename(entity.path).toLowerCase());
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _existingWalletNamesLower
          ..clear()
          ..addAll(names);
      });
    } on Object catch (_) {
      // Ignore directory read errors during background preload.
    }
  }

  Future<void> _preloadMapAnimation() async {
    try {
      await syriusAssetLottie('assets/lottie/ic_anim_map.lottie').load();
    } on Object catch (_) {
      // Ignore asset preload errors in headless tests.
    }
  }

  List<String> _resolvedSteps(BuildContext context) {
    final List<String>? explicit = widget._steps;
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    if (widget._numLevels <= 4) {
      return <String>[
        context.l10n.seedOrFile,
        context.l10n.password,
        context.l10n.ready,
      ];
    }
    return <String>[
      context.l10n.seed,
      context.l10n.confirm,
      context.l10n.password,
      context.l10n.ready,
    ];
  }

  int _resolvedCurrentStep(List<String> steps) {
    final int? explicit = widget._currentStep;
    if (explicit != null) {
      return explicit;
    }
    return (widget._currentLevel - 1).clamp(0, steps.length - 1);
  }

  void _popBack() {
    if (widget._popResult != null) {
      Navigator.pop(context, widget._popResult);
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final List<String> steps = _resolvedSteps(context);
    final int currentStep = _resolvedCurrentStep(steps);
    final bool canContinue = _arePasswordsValid() && _isWalletNameValid();

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(isCompact ? 16 : 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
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
                            onPressed: _popBack,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              context.l10n.createWalletPassword,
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
                        steps: steps,
                        currentStep: currentStep,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        context.l10n.passwordRequiredToUnlockWallet,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                      SizedBox(height: isCompact ? 16 : widget._headerSpacing),
                      if (widget._showWalletNameField) ...<Widget>[
                        _buildWalletNameField(context, tokens),
                        const SizedBox(height: 14),
                      ],
                      _buildPasswordFields(context, tokens),
                      SizedBox(height: widget._progressBarSpacing),
                      _buildStrengthMeter(tokens),
                      const SizedBox(height: 14),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(
                              Icons.info_outline_rounded,
                              size: 15,
                              color: tokens.textMuted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.l10n.useStrongPasswordRequirements,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: tokens.textMuted,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          SyriusPillButton(
                            label: context.l10n.goBack,
                            onPressed: _popBack,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: SyriusGradientButton(
                              key: const Key(
                                'onboarding_password_confirm_button',
                              ),
                              label: context.l10n.confirmPassword,
                              onPressed: canContinue ? _submitIfValid : null,
                            ),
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

  Widget _buildWalletNameField(BuildContext context, SyriusThemeTokens tokens) {
    final String? errorText = _walletNameErrorText(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.walletName.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('onboarding_wallet_name_field'),
          controller: _walletNameController,
          onChanged: (_) {
            setState(() {
              _submitWalletNameError = null;
            });
          },
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.deny(RegExp(r'[/\\:*?"<>|]')),
            LengthLimitingTextInputFormatter(40),
          ],
          style: TextStyle(fontSize: 14, color: tokens.textPrimary),
          decoration: InputDecoration(
            hintText: context.l10n.mainOptional,
            errorText: errorText,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
          ),
        ),
      ],
    );
  }

  WalletNameValidationError? _currentWalletNameError() {
    if (!widget._showWalletNameField) {
      return null;
    }
    final String trimmed = _walletNameController.text.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final WalletNameValidationError? syntax =
        WalletFile.validateWalletNameSyntax(trimmed);
    if (syntax != null) {
      return syntax;
    }
    if (_existingWalletNamesLower.contains(trimmed.toLowerCase())) {
      return WalletNameValidationError.alreadyExists;
    }
    return _submitWalletNameError;
  }

  String? _walletNameErrorText(BuildContext context) {
    return switch (_currentWalletNameError()) {
      WalletNameValidationError.invalidCharacters =>
        context.l10n.walletNameInvalidCharacters,
      WalletNameValidationError.alreadyExists =>
        context.l10n.walletNameAlreadyExists,
      null => null,
    };
  }

  bool _isWalletNameValid() => _currentWalletNameError() == null;

  Widget _buildPasswordFields(BuildContext context, SyriusThemeTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          context.l10n.password.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _passwordKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: PasswordInputField(
            controller: _passwordController,
            expand: true,
            hintText: context.l10n.password,
            validator: (String? value) =>
                InputValidators.validatePassword(value, l10n: context.l10n),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitIfValid(),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.confirmPassword.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        Form(
          key: _confirmPasswordKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: PasswordInputField(
            controller: _confirmPasswordController,
            expand: true,
            hintText: context.l10n.confirmPassword,
            validator: (String? value) => InputValidators.checkPasswordMatch(
              _passwordController.text,
              value,
              l10n: context.l10n,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitIfValid(),
          ),
        ),
      ],
    );
  }

  Widget _buildStrengthMeter(SyriusThemeTokens tokens) {
    final PasswordStrengthTier tier = classifyPasswordStrength(
      _passwordController.text,
      isValid:
          InputValidators.validatePassword(_passwordController.text) == null,
    );
    final int activeSegments = switch (tier) {
      PasswordStrengthTier.empty => 0,
      PasswordStrengthTier.weak => 1,
      PasswordStrengthTier.medium => 2,
      PasswordStrengthTier.strong => 3,
    };
    final Color activeColor = switch (tier) {
      PasswordStrengthTier.empty => tokens.border,
      PasswordStrengthTier.weak => tokens.error,
      PasswordStrengthTier.medium => tokens.warning,
      PasswordStrengthTier.strong => tokens.znnGreen,
    };

    return Row(
      children: List<Widget>.generate(3, (int index) {
        return Expanded(
          child: Padding(
            padding: EdgeInsets.only(right: index < 2 ? 8 : 0),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 5,
              decoration: BoxDecoration(
                color: index < activeSegments ? activeColor : tokens.border,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        );
      }),
    );
  }

  void _submitIfValid() {
    unawaited(_submitIfValidAsync());
  }

  Future<void> _submitIfValidAsync() async {
    if (!_arePasswordsValid() || !_isWalletNameValid()) {
      return;
    }
    final String rawName = _walletNameController.text.trim();
    final String? walletName = rawName.isEmpty ? null : rawName;
    if (widget._showWalletNameField &&
        walletName != null &&
        widget._existingWalletNames == null) {
      final WalletNameValidationError? liveError =
          await WalletFile.validateNewWalletName(
            walletName,
            walletDirectory: widget._walletDirectory,
          );
      if (!mounted) {
        return;
      }
      if (liveError != null) {
        setState(() {
          _submitWalletNameError = liveError;
          if (liveError == WalletNameValidationError.alreadyExists) {
            _existingWalletNamesLower.add(walletName.toLowerCase());
          }
        });
        return;
      }
    }
    final void Function(String, String?)? withName =
        widget._onConfirmedWithName;
    if (withName != null) {
      withName(_passwordController.text, walletName);
    } else {
      widget._onConfirmed(_passwordController.text);
    }
  }

  bool _arePasswordsValid() {
    return InputValidators.validatePassword(_passwordController.text) == null &&
        InputValidators.checkPasswordMatch(
              _passwordController.text,
              _confirmPasswordController.text,
            ) ==
            null;
  }

  @override
  void dispose() {
    _walletNameController.dispose();
    _confirmPasswordController.dispose();
    _passwordController.dispose();
    super.dispose();
  }
}
