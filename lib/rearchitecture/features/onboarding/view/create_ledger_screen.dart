import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Creates a local encrypted wallet file linked to a Ledger hardware device,
/// ensures a default node is configured, and transitions cleanly to
/// [WalletSuccessScreen].
class CreateLedgerWalletScreen extends StatelessWidget {
  /// Creates a [CreateLedgerWalletScreen].
  const CreateLedgerWalletScreen(
    this._deviceInfo,
    this._password, {
    this._progressBarNumLevels = 4,
    this._steps,
    this._ledgerWalletFileBloc,
    this._nodeManagementBuilder,
    super.key,
  });

  final WalletDefinition _deviceInfo;
  final String _password;
  final int _progressBarNumLevels;
  final List<String>? _steps;
  final LedgerWalletFileBloc? _ledgerWalletFileBloc;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(
      deviceInfo: _deviceInfo,
      password: _password,
      progressBarNumLevels: _progressBarNumLevels,
      steps: _steps,
      nodeManagementBuilder: _nodeManagementBuilder,
    );
    final LedgerWalletFileBloc? injectedBloc = _ledgerWalletFileBloc;
    if (injectedBloc != null) {
      return BlocProvider<LedgerWalletFileBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<LedgerWalletFileBloc>(
      create: (_) {
        return LedgerWalletFileBloc()..add(
          LedgerWalletFileCreateRequested(
            walletId: _deviceInfo.walletId,
            password: _password,
            walletName: _deviceInfo.walletName,
          ),
        );
      },
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._deviceInfo,
    required this._password,
    required this._progressBarNumLevels,
    this._steps,
    this._nodeManagementBuilder,
  });

  final WalletDefinition _deviceInfo;
  final String _password;
  final int _progressBarNumLevels;
  final List<String>? _steps;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  bool _navigatedToSuccess = false;

  List<String> _resolvedSteps(BuildContext context) {
    final List<String>? explicit = widget._steps;
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    return <String>[
      context.l10n.device,
      context.l10n.password,
      context.l10n.ready,
    ];
  }

  Future<void> _ensureDefaultNodePersisted() async {
    kCurrentNode ??= kEmbeddedNode;
    try {
      if (sharedPrefsService != null &&
          sharedPrefsService!.get(kSelectedNodeKey) == null) {
        await sharedPrefsService!.put(kSelectedNodeKey, kEmbeddedNode);
      }
    } on Object catch (_) {}
  }

  void _navigateToWalletReady(BuildContext context) {
    if (_navigatedToSuccess || !mounted) {
      return;
    }
    _navigatedToSuccess = true;
    final List<String> steps = _resolvedSteps(context);
    NavigationUtils.pushReplacement(
      context,
      WalletSuccessScreen(
        progressBarNumLevels: widget._progressBarNumLevels,
        steps: steps,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final List<String> steps = _resolvedSteps(context);
    final int activeStep = (steps.length - 2).clamp(0, steps.length - 1);

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: BlocConsumer<LedgerWalletFileBloc, LedgerWalletFileState>(
            listener: (BuildContext context, LedgerWalletFileState state) {
              if (state is LedgerWalletFileSuccess &&
                  widget._nodeManagementBuilder == null) {
                unawaited(
                  _ensureDefaultNodePersisted().then((_) {
                    if (context.mounted) {
                      _navigateToWalletReady(context);
                    }
                  }),
                );
              }
            },
            builder: (BuildContext context, LedgerWalletFileState state) {
              if (state is LedgerWalletFileSuccess &&
                  widget._nodeManagementBuilder != null) {
                return _buildInjectedNodeStep(context, steps, activeStep);
              }

              return Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(isCompact ? 16 : 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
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
                          SyriusHorizontalStepper(
                            steps: steps,
                            currentStep: activeStep,
                          ),
                          const SizedBox(height: 28),
                          switch (state) {
                            LedgerWalletFileFailure(:final Object error) =>
                              _buildFailureBody(context, tokens, error),
                            _ => _buildLoadingBody(context, tokens),
                          },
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

  Widget _buildLoadingBody(BuildContext context, SyriusThemeTokens tokens) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SyriusLoadingWidget(size: 38, strokeWidth: 3),
        const SizedBox(height: 16),
        Text(
          context.l10n.settingUpHardwareWallet,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.keepLedgerUnlockedZenonAppOpen,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
      ],
    );
  }

  Widget _buildFailureBody(
    BuildContext context,
    SyriusThemeTokens tokens,
    Object error,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SyriusErrorWidget(error),
        const SizedBox(height: 20),
        Row(
          children: <Widget>[
            SyriusPillButton(
              label: context.l10n.goBack,
              onPressed: () => Navigator.of(context).pop(),
            ),
            const Spacer(),
            SyriusGradientButton(
              label: context.l10n.retry,
              onPressed: () {
                context.read<LedgerWalletFileBloc>().add(
                  LedgerWalletFileCreateRequested(
                    walletId: widget._deviceInfo.walletId,
                    password: widget._password,
                    walletName: widget._deviceInfo.walletName,
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildInjectedNodeStep(
    BuildContext context,
    List<String> steps,
    int activeStep,
  ) {
    void onConfirmed() {
      NavigationUtils.push(
        context,
        WalletSuccessScreen(
          progressBarNumLevels: widget._progressBarNumLevels,
          steps: steps,
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SyriusCard(
            bordered: true,
            borderRadius: 12,
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                SyriusHorizontalStepper(steps: steps, currentStep: activeStep),
                const SizedBox(height: 20),
                widget._nodeManagementBuilder!(onConfirmed),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
