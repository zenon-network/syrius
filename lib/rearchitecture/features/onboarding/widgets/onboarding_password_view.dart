import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Shared password creation form used by new, import, and hardware wallet
/// onboarding password screens.
class OnboardingPasswordView extends StatefulWidget {
  /// Creates an [OnboardingPasswordView].
  const OnboardingPasswordView({
    required this._currentLevel,
    required this._numLevels,
    required this._onConfirmed,
    this._headerSpacing = 65,
    this._progressBarSpacing = 35,
    this._popResult,
    super.key,
  });

  final int _currentLevel;
  final int _numLevels;
  final void Function(String password) _onConfirmed;
  final double _headerSpacing;
  final double _progressBarSpacing;
  final Object? _popResult;

  @override
  State<OnboardingPasswordView> createState() => _OnboardingPasswordViewState();
}

class _OnboardingPasswordViewState extends State<OnboardingPasswordView> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  final GlobalKey<FormState> _passwordKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _confirmPasswordKey = GlobalKey<FormState>();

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
                        CompactStepProgressBar(
                          currentLevel: widget._currentLevel,
                          numLevels: widget._numLevels,
                        ),
                        const SizedBox(height: 24),
                        Text(
                          context.l10n.createWalletPassword,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        kVerticalSpacing,
                        Text(
                          context.l10n.passwordRequiredToUnlockWallet,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 24),
                        _buildPasswordFields(context, isCompact: true),
                        const SizedBox(height: 20),
                        DottedBorderInfoWidget(
                          text: context.l10n.useStrongPasswordRequirements,
                        ),
                        const SizedBox(height: 24),
                        _buildActionRow(context, isCompact: true),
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
                        ProgressBar(
                          currentLevel: widget._currentLevel,
                          numLevels: widget._numLevels,
                        ),
                        const SizedBox(height: 30),
                        Text(
                          context.l10n.createWalletPassword,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        kVerticalSpacing,
                        Text(
                          context.l10n.passwordRequiredToUnlockWallet,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        SizedBox(height: widget._headerSpacing),
                        _buildPasswordFields(context, isCompact: false),
                      ],
                    ),
                    const SizedBox(height: 20),
                    DottedBorderInfoWidget(
                      text: context.l10n.useStrongPasswordRequirements,
                    ),
                    const SizedBox(height: 20),
                    _buildActionRow(context, isCompact: false),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPasswordFields(BuildContext context, {required bool isCompact}) {
    return Column(
      children: <Widget>[
        Form(
          key: _passwordKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: PasswordInputField(
            hintText: context.l10n.password,
            controller: _passwordController,
            validator: (String? value) =>
                InputValidators.validatePassword(value, l10n: context.l10n),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitIfValid(),
          ),
        ),
        kVerticalSpacing,
        Form(
          key: _confirmPasswordKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: PasswordInputField(
            hintText: context.l10n.confirmPassword,
            controller: _confirmPasswordController,
            validator: (String? value) => InputValidators.checkPasswordMatch(
              _passwordController.text,
              value,
              l10n: context.l10n,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitIfValid(),
          ),
        ),
        SizedBox(height: isCompact ? 16 : widget._progressBarSpacing),
        PasswordProgressBar(
          password: _passwordController.text,
          passwordKey: _passwordKey,
        ),
      ],
    );
  }

  Widget _buildActionRow(BuildContext context, {required bool isCompact}) {
    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildGoBackButton(context),
          const SizedBox(height: 12),
          _buildConfirmButton(context),
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _buildGoBackButton(context),
        kSpacingBetweenActionButtons,
        _buildConfirmButton(context),
      ],
    );
  }

  Widget _buildGoBackButton(BuildContext context) {
    return OnboardingButton(
      onPressed: () {
        if (widget._popResult != null) {
          Navigator.pop(context, widget._popResult);
        } else {
          Navigator.pop(context);
        }
      },
      text: context.l10n.goBack,
    );
  }

  Widget _buildConfirmButton(BuildContext context) {
    return OnboardingButton(
      onPressed: _arePasswordsValid() ? _submitIfValid : null,
      text: context.l10n.confirmPassword,
    );
  }

  void _submitIfValid() {
    if (_arePasswordsValid()) {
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
    _confirmPasswordController.dispose();
    _passwordController.dispose();
    super.dispose();
  }
}
