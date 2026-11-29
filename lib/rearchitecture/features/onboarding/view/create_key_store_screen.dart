import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Creates an encrypted keystore file from a mnemonic, ensures a default node
/// is configured, and transitions cleanly to [WalletSuccessScreen] on desktop
/// or directly to [MainAppContainer] on mobile.
class CreateKeyStoreScreen extends StatelessWidget {
  /// Creates a [CreateKeyStoreScreen].
  const CreateKeyStoreScreen(
    this._seed,
    this._password, {
    this._walletName,
    this._progressBarNumLevels = 5,
    this._steps,
    this._keyStoreFileBloc,
    this._keyStoreFileBlocFactory,
    this._nodeManagementBuilder,
    this._onWalletCreated,
    this._markBackedUp = false,
    this._autoNodeConnector,
    this._homeBuilder,
    this._capabilities,
    super.key,
  });

  /// Default destination builder landing directly on live home on mobile.
  static Widget defaultHomeBuilder(BuildContext context) {
    return const MainAppContainer(redirectedFromWalletSuccess: true);
  }

  final String _seed;
  final String _password;
  final String? _walletName;
  final int _progressBarNumLevels;
  final List<String>? _steps;
  final KeyStoreFileBloc? _keyStoreFileBloc;
  final KeyStoreFileBloc Function(
    Future<void> Function(KeyStoreWalletFile walletFile)? onWalletCreated,
  )?
  _keyStoreFileBlocFactory;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;
  final Future<void> Function(KeyStoreWalletFile walletFile)? _onWalletCreated;
  final bool _markBackedUp;
  final MobileAutoNodeConnector? _autoNodeConnector;
  final WidgetBuilder? _homeBuilder;
  final PlatformCapabilities? _capabilities;

  @override
  Widget build(BuildContext context) {
    final PlatformCapabilities caps = _capabilities ?? platformCapabilities;
    final bool isMobile = caps.isMobile;
    final KeyStoreFileBloc? injectedBloc = _keyStoreFileBloc;
    final MobileAutoNodeConnector? autoNodeConnector = isMobile
        ? (_autoNodeConnector ??
              DefaultMobileAutoNodeConnector(capabilities: caps))
        : null;
    final Widget view = _View(
      seed: _seed,
      password: _password,
      walletName: _walletName,
      progressBarNumLevels: _progressBarNumLevels,
      steps: _steps,
      nodeManagementBuilder: _nodeManagementBuilder,
      onWalletCreated: injectedBloc != null ? _onWalletCreated : null,
      markBackedUp: _markBackedUp,
      isMobile: isMobile,
      supportsEmbeddedNode: caps.supportsEmbeddedNode,
      shouldDispatchCreate: injectedBloc == null && isMobile,
      autoNodeConnector: autoNodeConnector,
      homeBuilder: _homeBuilder ?? defaultHomeBuilder,
    );
    if (injectedBloc != null) {
      return BlocProvider<KeyStoreFileBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<KeyStoreFileBloc>(
      create: (_) {
        final KeyStoreFileBloc bloc =
            _keyStoreFileBlocFactory?.call(_onWalletCreated) ??
            KeyStoreFileBloc(onWalletCreated: _onWalletCreated);
        if (!isMobile) {
          bloc.add(
            KeyStoreFileCreateRequested(
              mnemonic: _seed,
              password: _password,
              walletName: _walletName,
              markBackedUp: _markBackedUp,
            ),
          );
        }
        return bloc;
      },
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._seed,
    required this._password,
    required this._progressBarNumLevels,
    required this._markBackedUp,
    required this._isMobile,
    required this._supportsEmbeddedNode,
    required this._shouldDispatchCreate,
    required this._homeBuilder,
    this._walletName,
    this._steps,
    this._nodeManagementBuilder,
    this._onWalletCreated,
    this._autoNodeConnector,
  });

  final String _seed;
  final String _password;
  final String? _walletName;
  final int _progressBarNumLevels;
  final List<String>? _steps;
  final bool _markBackedUp;
  final bool _isMobile;
  final bool _supportsEmbeddedNode;
  final bool _shouldDispatchCreate;
  final WidgetBuilder _homeBuilder;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;
  final Future<void> Function(KeyStoreWalletFile walletFile)? _onWalletCreated;
  final MobileAutoNodeConnector? _autoNodeConnector;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  bool _navigatedToSuccess = false;
  bool _walletCreatedNotified = false;
  bool _mobileCompletionHandled = false;
  Future<void>? _ensureNodeFuture;

  @override
  void initState() {
    super.initState();
    if (widget._isMobile) {
      _ensureNodeFuture = _ensureDefaultNodeSelected();
      if (widget._shouldDispatchCreate) {
        unawaited(_dispatchCreateAfterNodeSelection());
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          final KeyStoreFileState currentState = context
              .read<KeyStoreFileBloc>()
              .state;
          if (currentState is KeyStoreFileSuccess) {
            unawaited(
              _completeMobileOnboarding(context, currentState.walletFile),
            );
          }
        });
      }
    }
  }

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

  Future<void> _ensureDefaultNodeSelected() async {
    final MobileAutoNodeConnector? connector = widget._autoNodeConnector;
    if (connector == null) {
      return;
    }
    try {
      await connector.ensureDefaultNodeSelected();
    } on Object catch (error, stackTrace) {
      Logger('CreateKeyStoreScreen').log(
        Level.WARNING,
        'ensureDefaultNodeSelected failed',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _dispatchCreateAfterNodeSelection() async {
    await _ensureNodeFuture;
    if (!mounted) {
      return;
    }
    context.read<KeyStoreFileBloc>().add(
      KeyStoreFileCreateRequested(
        mnemonic: widget._seed,
        password: widget._password,
        walletName: widget._walletName,
        markBackedUp: widget._markBackedUp,
      ),
    );
  }

  Future<void> _ensureDefaultNodePersisted() async {
    if (!widget._supportsEmbeddedNode) {
      return;
    }
    kCurrentNode ??= kEmbeddedNode;
    try {
      if (sharedPrefsService != null &&
          sharedPrefsService!.get(kSelectedNodeKey) == null) {
        await sharedPrefsService!.put(kSelectedNodeKey, kEmbeddedNode);
      }
    } on Object catch (_) {}
  }

  Future<void> _notifyWalletCreatedOnce(KeyStoreWalletFile walletFile) {
    final Future<void> Function(KeyStoreWalletFile walletFile)? callback =
        widget._onWalletCreated;
    if (callback == null || _walletCreatedNotified) {
      return Future<void>.value();
    }
    _walletCreatedNotified = true;
    return _invokeCallbackSafely(callback, walletFile);
  }

  Future<void> _invokeCallbackSafely(
    Future<void> Function(KeyStoreWalletFile walletFile) callback,
    KeyStoreWalletFile walletFile,
  ) async {
    try {
      await callback(walletFile);
    } on Object catch (error, stackTrace) {
      Logger('CreateKeyStoreScreen').log(
        Level.WARNING,
        'onWalletCreated callback failed',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _completeMobileOnboarding(
    BuildContext context,
    KeyStoreWalletFile walletFile,
  ) async {
    if (_mobileCompletionHandled) {
      return;
    }
    _mobileCompletionHandled = true;

    await _notifyWalletCreatedOnce(walletFile);
    await _ensureNodeFuture;

    final MobileAutoNodeConnector? connector = widget._autoNodeConnector;
    if (connector != null) {
      unawaited(connector.connectInBackground());
    }
    unawaited(HapticFeedback.mediumImpact());

    if (!context.mounted) {
      return;
    }
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: MainAppContainer.route),
        builder: widget._homeBuilder,
      ),
      (_) => false,
    );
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

    return BlocConsumer<KeyStoreFileBloc, KeyStoreFileState>(
      listener: (BuildContext context, KeyStoreFileState state) {
        if (state is KeyStoreFileSuccess) {
          if (widget._isMobile) {
            unawaited(_completeMobileOnboarding(context, state.walletFile));
          } else {
            unawaited(_notifyWalletCreatedOnce(state.walletFile));
            if (widget._nodeManagementBuilder == null) {
              unawaited(
                _ensureDefaultNodePersisted().then((_) {
                  if (context.mounted) {
                    _navigateToWalletReady(context);
                  }
                }),
              );
            }
          }
        }
      },
      builder: (BuildContext context, KeyStoreFileState state) {
        final bool canPop = !widget._isMobile || state is KeyStoreFileFailure;

        return PopScope(
          canPop: canPop,
          child: Scaffold(
            body: SyriusAmbientBackdrop(
              child: SafeArea(
                child:
                    state is KeyStoreFileSuccess &&
                        !widget._isMobile &&
                        widget._nodeManagementBuilder != null
                    ? _buildInjectedNodeStep(context, steps, activeStep)
                    : Center(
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
                                    KeyStoreFileFailure(:final Object error) =>
                                      _buildFailureBody(context, tokens, error),
                                    _ => _buildLoadingBody(context, tokens),
                                  },
                                ],
                              ),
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
                    markBackedUp: widget._markBackedUp,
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
