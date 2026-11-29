import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/svg.dart';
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
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: SafeArea(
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
            return LayoutBuilder(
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
                            _buildHeaderAndForm(context, isCompact: true),
                            const SizedBox(height: 20),
                            DottedBorderInfoWidget(
                              text: context.l10n.storeSeedVaultOfflineLocations,
                            ),
                            const SizedBox(height: 24),
                            _buildActionButtons(
                              context,
                              isLoading: isLoading,
                              isCompact: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    vertical: 30,
                    horizontal: 24,
                  ),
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
                        _buildHeaderAndForm(context, isCompact: false),
                        const SizedBox(height: 20),
                        DottedBorderInfoWidget(
                          text: context.l10n.storeSeedVaultOfflineLocations,
                        ),
                        const SizedBox(height: 20),
                        _buildActionButtons(
                          context,
                          isLoading: isLoading,
                          isCompact: false,
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeaderAndForm(BuildContext context, {required bool isCompact}) {
    return Column(
      children: <Widget>[
        if (isCompact)
          const CompactStepProgressBar(currentLevel: 2, numLevels: 2)
        else
          const ProgressBar(currentLevel: 2, numLevels: 2),
        kVerticalSpacing,
        SvgPicture.asset(
          'assets/svg/ic_export_seed.svg',
          colorFilter: const ColorFilter.mode(
            AppColors.znnColor,
            BlendMode.srcIn,
          ),
          height: isCompact ? 44 : 55,
        ),
        kVerticalSpacing,
        Text(
          context.l10n.exportSeedVault,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        kVerticalSpacing,
        Text(
          context.l10n.enterStrongSeedVaultKey,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        SizedBox(height: isCompact ? 24 : 50),
        Column(
          children: <Widget>[
            Form(
              key: _passwordKey,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: PasswordInputField(
                hintText: context.l10n.password,
                controller: _passwordController,
                validator: (String? value) =>
                    InputValidators.validatePassword(value, l10n: context.l10n),
                onChanged: (String value) {
                  setState(() {});
                },
              ),
            ),
            kVerticalSpacing,
            Form(
              key: _confirmPasswordKey,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: PasswordInputField(
                hintText: context.l10n.confirmPassword,
                controller: _confirmPasswordController,
                validator: (String? value) =>
                    InputValidators.checkPasswordMatch(
                      _passwordController.text,
                      value,
                      l10n: context.l10n,
                    ),
                onChanged: (String value) {
                  setState(() {});
                },
              ),
            ),
            kVerticalSpacing,
            PasswordProgressBar(
              password: _passwordController.text,
              passwordKey: _passwordKey,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionButtons(
    BuildContext context, {
    required bool isLoading,
    required bool isCompact,
  }) {
    final Widget goBackButton = OnboardingButton(
      onPressed: isLoading
          ? null
          : () {
              Navigator.of(context).pop();
            },
      text: context.l10n.goBack,
    );
    final Widget exportButton = OnboardingButton(
      onPressed: !isLoading && _arePasswordsValid()
          ? () {
              context.read<ExportWalletBloc>().add(
                ExportWalletRequested(
                  seed: widget._seed,
                  password: _passwordController.text,
                  backupWalletFlow: widget._backupWalletFlow,
                  successTitle: context.l10n.seedVaultExported,
                  successDetailsBuilder: context.l10n.seedVaultExportedToPath,
                  errorTitle: context.l10n.errorExportingSeedVault,
                ),
              );
            }
          : null,
      text: context.l10n.export,
    );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          goBackButton,
          const SizedBox(height: 12),
          exportButton,
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        goBackButton,
        kSpacingBetweenActionButtons,
        exportButton,
      ],
    );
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
