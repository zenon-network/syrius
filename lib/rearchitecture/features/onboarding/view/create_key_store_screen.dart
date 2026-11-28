import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Creates an encrypted keystore file from a mnemonic, ensures a default node
/// is configured, and transitions cleanly to [WalletSuccessScreen].
class CreateKeyStoreScreen extends StatelessWidget {
  /// Creates a [CreateKeyStoreScreen].
  const CreateKeyStoreScreen(
    this._seed,
    this._password, {
    this._walletName,
    this._progressBarNumLevels = 5,
    this._steps,
    this._keyStoreFileBloc,
    this._nodeManagementBuilder,
    super.key,
  });

  final String _seed;
  final String _password;
  final String? _walletName;
  final int _progressBarNumLevels;
  final List<String>? _steps;
  final KeyStoreFileBloc? _keyStoreFileBloc;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(
      seed: _seed,
      password: _password,
      walletName: _walletName,
      progressBarNumLevels: _progressBarNumLevels,
      steps: _steps,
      nodeManagementBuilder: _nodeManagementBuilder,
    );
    final KeyStoreFileBloc? injectedBloc = _keyStoreFileBloc;
    if (injectedBloc != null) {
      return BlocProvider<KeyStoreFileBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<KeyStoreFileBloc>(
      create: (_) {
        _ensureDefaultNodeSynchronously();
        return KeyStoreFileBloc()..add(
          KeyStoreFileCreateRequested(
            mnemonic: _seed,
            password: _password,
            walletName: _walletName,
          ),
        );
      },
      child: view,
    );
  }

  static void _ensureDefaultNodeSynchronously() {
    kCurrentNode ??= kEmbeddedNode;
    try {
      if (sharedPrefsService != null &&
          sharedPrefsService!.get(kSelectedNodeKey) == null) {
        unawaited(sharedPrefsService!.put(kSelectedNodeKey, kEmbeddedNode));
      }
    } on Object catch (_) {}
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._seed,
    required this._password,
    required this._progressBarNumLevels,
    this._walletName,
    this._steps,
    this._nodeManagementBuilder,
  });

  final String _seed;
  final String _password;
  final String? _walletName;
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
    if (widget._progressBarNumLevels <= 4) {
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
    final List<String> steps = _resolvedSteps(context);
    final int activeStep = (steps.length - 2).clamp(0, steps.length - 1);

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: BlocConsumer<KeyStoreFileBloc, KeyStoreFileState>(
          listener: (BuildContext context, KeyStoreFileState state) {
            if (state is KeyStoreFileSuccess &&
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
          builder: (BuildContext context, KeyStoreFileState state) {
            if (state is KeyStoreFileSuccess &&
                widget._nodeManagementBuilder != null) {
              return _buildInjectedNodeStep(context, steps, activeStep);
            }

            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: SyriusCard(
                    bordered: true,
                    borderRadius: 12,
                    padding: const EdgeInsets.fromLTRB(28, 24, 28, 26),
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
                          KeyStoreFileFailure(:final Object error) =>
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
    );
  }

  Widget _buildLoadingBody(BuildContext context, SyriusThemeTokens tokens) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SyriusLoadingWidget(size: 38, strokeWidth: 3),
        const SizedBox(height: 16),
        Text(
          context.l10n.creatingYourWallet,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.encryptingKeystoreDerivingFirstAddress,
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
                context.read<KeyStoreFileBloc>().add(
                  KeyStoreFileCreateRequested(
                    mnemonic: widget._seed,
                    password: widget._password,
                    walletName: widget._walletName,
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
