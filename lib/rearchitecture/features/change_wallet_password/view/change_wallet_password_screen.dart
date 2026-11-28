import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/change_wallet_password/change_wallet_password.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Full-screen workflow for changing the wallet password while atomically
/// migrating and rekeying encrypted HTLC swap storage.
class ChangeWalletPasswordScreen extends StatelessWidget {
  /// Creates a [ChangeWalletPasswordScreen].
  const ChangeWalletPasswordScreen({
    required this._onStepperNotificationSeeMorePressed,
    this._bloc,
    super.key,
  });

  final VoidCallback _onStepperNotificationSeeMorePressed;
  final ChangeWalletPasswordBloc? _bloc;

  @override
  Widget build(BuildContext context) {
    final ChangeWalletPasswordBloc? injected = _bloc;
    final Widget view = _View(
      onStepperNotificationSeeMorePressed: _onStepperNotificationSeeMorePressed,
    );
    if (injected != null) {
      return BlocProvider<ChangeWalletPasswordBloc>.value(
        value: injected,
        child: view,
      );
    }

    return BlocProvider<ChangeWalletPasswordBloc>(
      create: (_) => ChangeWalletPasswordBloc(),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({required this._onStepperNotificationSeeMorePressed});

  final VoidCallback _onStepperNotificationSeeMorePressed;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final TextEditingController _currentPasswordController =
      TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;

  @override
  void dispose() {
    _confirmPasswordController.dispose();
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocConsumer<ChangeWalletPasswordBloc, ChangeWalletPasswordState>(
      listener: (BuildContext context, ChangeWalletPasswordState state) {
        if (state is ChangeWalletPasswordSuccess) {
          Navigator.of(context).pop(true);
        }
      },
      builder: (BuildContext context, ChangeWalletPasswordState state) {
        final bool isLoading = state is ChangeWalletPasswordLoading;
        final String? currentPassErrorText =
            state is ChangeWalletPasswordIncorrectCurrentPassword
            ? context.l10n.incorrectPassword
            : null;
        final String? newPassErrorText = _newPasswordController.text.isEmpty
            ? null
            : InputValidators.validatePassword(
                _newPasswordController.text,
                l10n: context.l10n,
              );
        final String? confirmPassErrorText =
            _confirmPasswordController.text.isEmpty
            ? null
            : InputValidators.checkPasswordMatch(
                _newPasswordController.text,
                _confirmPasswordController.text,
                l10n: context.l10n,
              );
        final bool canSubmit =
            !isLoading && _arePasswordsValid(currentPassErrorText);
        final PasswordStrengthTier strength = classifyPasswordStrength(
          _newPasswordController.text,
          isValid:
              InputValidators.validatePassword(_newPasswordController.text) ==
              null,
        );

        return PopScope(
          canPop: !isLoading,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SyriusAmbientBackdrop(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: SyriusCard(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          _buildHeader(context, tokens, isLoading: isLoading),
                          const SizedBox(height: 20),
                          _buildPasswordField(
                            tokens,
                            label: context.l10n.currentPassword,
                            controller: _currentPasswordController,
                            obscureText: _obscureCurrent,
                            enabled: !isLoading,
                            autofocus: true,
                            errorText: currentPassErrorText,
                            onToggleObscure: () => setState(
                              () => _obscureCurrent = !_obscureCurrent,
                            ),
                            onChanged: (_) {
                              if (currentPassErrorText != null) {
                                context.read<ChangeWalletPasswordBloc>().add(
                                  const ChangeWalletPasswordErrorCleared(),
                                );
                              }
                              setState(() {});
                            },
                          ),
                          const SizedBox(height: 16),
                          _buildPasswordField(
                            tokens,
                            label: context.l10n.newPassword,
                            controller: _newPasswordController,
                            obscureText: _obscureNew,
                            enabled: !isLoading,
                            errorText: newPassErrorText,
                            onToggleObscure: () =>
                                setState(() => _obscureNew = !_obscureNew),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 10),
                          _buildStrengthMeter(tokens, strength),
                          const SizedBox(height: 16),
                          _buildPasswordField(
                            tokens,
                            label: context.l10n.repeatNewPassword,
                            controller: _confirmPasswordController,
                            obscureText: _obscureConfirm,
                            enabled: !isLoading,
                            errorText: confirmPassErrorText,
                            onToggleObscure: () => setState(
                              () => _obscureConfirm = !_obscureConfirm,
                            ),
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) {
                              if (canSubmit) {
                                _submit(context);
                              }
                            },
                          ),
                          const SizedBox(height: 16),
                          _buildRequirementsNote(context, tokens),
                          const SizedBox(height: 24),
                          _buildActionButtons(
                            context,
                            isLoading: isLoading,
                            canSubmit: canSubmit,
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
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isLoading,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            SyriusGhostButton(
              label: context.l10n.back,
              icon: Icons.arrow_back_rounded,
              onPressed: isLoading
                  ? null
                  : () => Navigator.of(context).pop(false),
            ),
            const Spacer(),
            IconButton(
              tooltip: context.l10n.notifications,
              iconSize: 16,
              splashRadius: 16,
              color: tokens.textMuted,
              onPressed: isLoading
                  ? null
                  : widget._onStepperNotificationSeeMorePressed,
              icon: const Icon(Icons.notifications_none_rounded),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          context.l10n.changeWalletPassword,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildPasswordField(
    SyriusThemeTokens tokens, {
    required String label,
    required TextEditingController controller,
    required bool obscureText,
    required bool enabled,
    required VoidCallback onToggleObscure,
    required ValueChanged<String> onChanged,
    bool autofocus = false,
    String? errorText,
    ValueChanged<String>? onSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label.toUpperCase(), style: tokens.microLabelStyle()),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscureText,
          enabled: enabled,
          autofocus: autofocus,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
          decoration: InputDecoration(
            hintText: label,
            errorText: errorText,
            suffixIcon: IconButton(
              splashRadius: 16,
              iconSize: 17,
              color: tokens.textMuted,
              onPressed: enabled ? onToggleObscure : null,
              icon: Icon(
                obscureText
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStrengthMeter(
    SyriusThemeTokens tokens,
    PasswordStrengthTier tier,
  ) {
    final int activeBars = switch (tier) {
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
        final bool filled = index < activeBars;
        return Expanded(
          child: Container(
            height: 4,
            margin: EdgeInsets.only(right: index < 2 ? 6 : 0),
            decoration: BoxDecoration(
              color: filled ? activeColor : tokens.border,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildRequirementsNote(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.info_outline_rounded, size: 15, color: tokens.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.useStrongPasswordRequirements,
              style: TextStyle(
                fontSize: 12,
                color: tokens.textSecondary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(
    BuildContext context, {
    required bool isLoading,
    required bool canSubmit,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: isLoading ? null : () => Navigator.of(context).pop(false),
        ),
        const SizedBox(width: 10),
        SyriusGradientButton(
          label: context.l10n.changePassword,
          height: 38,
          isLoading: isLoading,
          onPressed: canSubmit ? () => _submit(context) : null,
        ),
      ],
    );
  }

  bool _arePasswordsValid(String? currentPassErrorText) {
    return currentPassErrorText == null &&
        _currentPasswordController.text.isNotEmpty &&
        InputValidators.validatePassword(_newPasswordController.text) == null &&
        InputValidators.checkPasswordMatch(
              _newPasswordController.text,
              _confirmPasswordController.text,
            ) ==
            null;
  }

  void _submit(BuildContext context) {
    context.read<ChangeWalletPasswordBloc>().add(
      ChangeWalletPasswordSubmitted(
        currentPassword: _currentPasswordController.text,
        newPassword: _newPasswordController.text,
        decryptErrorTitle: context.l10n.errorDecryptingWallet,
        changePasswordErrorTitle: context.l10n.errorChangingPassword,
      ),
    );
  }
}
