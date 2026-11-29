import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/bloc/export_wallet_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Step 2 of the Seed Vault export flow where the user enters an encryption
/// password and saves the encrypted JSON backup file.
class ExportWalletPasswordScreen extends StatelessWidget {
  /// Creates an [ExportWalletPasswordScreen].
  const ExportWalletPasswordScreen(
    this._seed, {
    this._backupWalletFlow = false,
    this._bloc,
    this._onExportSuccess,
    super.key,
  });

  final String _seed;
  final bool _backupWalletFlow;
  final ExportWalletBloc? _bloc;
  final FutureOr<void> Function()? _onExportSuccess;

  @override
  Widget build(BuildContext context) {
    final ExportWalletBloc? injected = _bloc;
    final Widget view = _View(
      seed: _seed,
      backupWalletFlow: _backupWalletFlow,
      onExportSuccess: _onExportSuccess,
    );
    if (injected != null) {
      return BlocProvider<ExportWalletBloc>.value(value: injected, child: view);
    }

    return BlocProvider<ExportWalletBloc>(
      create: (_) => ExportWalletBloc(),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._seed,
    required this._backupWalletFlow,
    this._onExportSuccess,
  });

  final String _seed;
  final bool _backupWalletFlow;
  final FutureOr<void> Function()? _onExportSuccess;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  static final Logger _logger = Logger('ExportWalletPasswordScreen');

  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  final GlobalKey<FormState> _passwordKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _confirmPasswordKey = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: BlocConsumer<ExportWalletBloc, ExportWalletState>(
            listener: (BuildContext context, ExportWalletState state) {
              if (state is ExportWalletSuccess) {
                if (!state.backupWalletFlow) {
                  _updateExportedSeedList(context);
                }
                final FutureOr<void> Function()? onExportSuccess =
                    widget._onExportSuccess;
                if (onExportSuccess != null) {
                  unawaited(
                    Future<void>.sync(onExportSuccess).catchError((
                      Object error,
                      StackTrace stackTrace,
                    ) {
                      _logger.warning(
                        'onExportSuccess callback failed',
                        error,
                        stackTrace,
                      );
                    }),
                  );
                }
                NavigationUtils.popRepeated(context, 2);
              }
            },
            builder: (BuildContext context, ExportWalletState state) {
              final bool isLoading = state is ExportWalletLoading;
              final bool canExport = !isLoading && _arePasswordsValid();

              return Center(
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
                                onPressed: isLoading
                                    ? null
                                    : () => Navigator.of(context).pop(),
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
                            currentStep: 1,
                          ),
                          const SizedBox(height: 18),
                          Text(
                            context.l10n.enterStrongSeedVaultKey,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            context.l10n.password.toUpperCase(),
                            style: tokens.microLabelStyle(),
                          ),
                          const SizedBox(height: 6),
                          Form(
                            key: _passwordKey,
                            autovalidateMode:
                                AutovalidateMode.onUserInteraction,
                            child: PasswordInputField(
                              hintText: context.l10n.password,
                              controller: _passwordController,
                              expand: true,
                              validator: (String? value) =>
                                  InputValidators.validatePassword(
                                    value,
                                    l10n: context.l10n,
                                  ),
                              onChanged: (_) => setState(() {}),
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
                            autovalidateMode:
                                AutovalidateMode.onUserInteraction,
                            child: PasswordInputField(
                              hintText: context.l10n.confirmPassword,
                              controller: _confirmPasswordController,
                              expand: true,
                              validator: (String? value) =>
                                  InputValidators.checkPasswordMatch(
                                    _passwordController.text,
                                    value,
                                    l10n: context.l10n,
                                  ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(height: 14),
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
                                  context.l10n.storeSeedVaultOfflineLocations,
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
                            children: <Widget>[
                              SyriusPillButton(
                                label: context.l10n.goBack,
                                onPressed: isLoading
                                    ? null
                                    : () => Navigator.of(context).pop(),
                              ),
                              const Spacer(),
                              Builder(
                                builder: (BuildContext buttonContext) {
                                  return SyriusGradientButton(
                                    key: const Key(
                                      'export_wallet_password_submit_button',
                                    ),
                                    label: context.l10n.export,
                                    isLoading: isLoading,
                                    onPressed: canExport
                                        ? () => _submitExport(buttonContext)
                                        : null,
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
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

  void _submitExport(BuildContext buttonContext) {
    context.read<ExportWalletBloc>().add(
      ExportWalletRequested(
        seed: widget._seed,
        password: _passwordController.text,
        backupWalletFlow: widget._backupWalletFlow,
        successTitle: context.l10n.seedVaultExported,
        successDetailsBuilder: context.l10n.seedVaultExportedToPath,
        errorTitle: context.l10n.errorExportingSeedVault,
        sharePositionOrigin: _resolveSharePositionOrigin(buttonContext),
      ),
    );
  }

  Rect _resolveSharePositionOrigin(BuildContext buttonContext) {
    final RenderObject? buttonRender = buttonContext.findRenderObject();
    if (buttonRender is RenderBox &&
        buttonRender.hasSize &&
        !buttonRender.size.isEmpty) {
      return buttonRender.localToGlobal(Offset.zero) & buttonRender.size;
    }
    final RenderObject? screenRender = context.findRenderObject();
    if (screenRender is RenderBox &&
        screenRender.hasSize &&
        !screenRender.size.isEmpty) {
      return screenRender.localToGlobal(Offset.zero) & screenRender.size;
    }
    final Size screenSize = MediaQuery.sizeOf(context);
    if (!screenSize.isEmpty) {
      return Rect.fromCenter(
        center: Offset(screenSize.width / 2, screenSize.height / 2),
        width: 1,
        height: 1,
      );
    }
    return const Rect.fromLTWH(0, 0, 1, 1);
  }

  void _updateExportedSeedList(BuildContext context) {
    final ValueNotifier<List<String>> notifier =
        Provider.of<ValueNotifier<List<String>>>(context, listen: false);
    notifier.value = <String>[...notifier.value, widget._seed];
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
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }
}
