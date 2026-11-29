import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Creates an encrypted keystore file from a mnemonic and then either prompts
/// for initial node configuration on desktop or auto-connects and enters
/// [MainAppContainer] directly on mobile.
class CreateKeyStoreScreen extends StatelessWidget {
  /// Creates a [CreateKeyStoreScreen].
  const CreateKeyStoreScreen(
    this._seed,
    this._password, {
    this._progressBarNumLevels = 5,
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
  final int _progressBarNumLevels;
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
      progressBarNumLevels: _progressBarNumLevels,
      nodeManagementBuilder: _nodeManagementBuilder,
      onWalletCreated: injectedBloc != null ? _onWalletCreated : null,
      markBackedUp: _markBackedUp,
      isMobile: isMobile,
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
    required this._shouldDispatchCreate,
    required this._homeBuilder,
    this._nodeManagementBuilder,
    this._onWalletCreated,
    this._autoNodeConnector,
  });

  final String _seed;
  final String _password;
  final int _progressBarNumLevels;
  final bool _markBackedUp;
  final bool _isMobile;
  final bool _shouldDispatchCreate;
  final WidgetBuilder _homeBuilder;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;
  final Future<void> Function(KeyStoreWalletFile walletFile)? _onWalletCreated;
  final MobileAutoNodeConnector? _autoNodeConnector;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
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
        markBackedUp: widget._markBackedUp,
      ),
    );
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
    Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: MainAppContainer.route),
        builder: widget._homeBuilder,
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isCompact = isCompactOnboardingViewport(context);

    return BlocConsumer<KeyStoreFileBloc, KeyStoreFileState>(
      listener: (BuildContext context, KeyStoreFileState state) {
        if (state is KeyStoreFileSuccess) {
          if (widget._isMobile) {
            unawaited(_completeMobileOnboarding(context, state.walletFile));
          } else {
            unawaited(_notifyWalletCreatedOnce(state.walletFile));
          }
        }
      },
      builder: (BuildContext context, KeyStoreFileState state) {
        final bool canPop = !widget._isMobile || state is KeyStoreFileFailure;

        return PopScope(
          canPop: canPop,
          child: Scaffold(
            body: SafeArea(
              child: Container(
                padding: EdgeInsets.symmetric(vertical: isCompact ? 16 : 30),
                child: Center(
                  child: switch (state) {
                    KeyStoreFileSuccess() =>
                      widget._isMobile
                          ? const SyriusLoadingWidget()
                          : _buildNodeManagement(context, isCompact: isCompact),
                    KeyStoreFileFailure(:final Object error) =>
                      SyriusErrorWidget(error),
                    KeyStoreFileInitial() ||
                    KeyStoreFileLoading() => const SyriusLoadingWidget(),
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildNodeManagement(BuildContext context, {required bool isCompact}) {
    void onConfirmed() {
      NavigationUtils.push(
        context,
        WalletSuccessScreen(progressBarNumLevels: widget._progressBarNumLevels),
      );
    }

    return Column(
      children: <Widget>[
        if (isCompact)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: CompactStepProgressBar(
              currentLevel: widget._progressBarNumLevels - 1,
              numLevels: widget._progressBarNumLevels,
            ),
          )
        else
          ProgressBar(
            currentLevel: widget._progressBarNumLevels - 1,
            numLevels: widget._progressBarNumLevels,
          ),
        Expanded(
          child: widget._nodeManagementBuilder != null
              ? widget._nodeManagementBuilder!(onConfirmed)
              : NodeManagementScreen(nodeConfirmationCallback: onConfirmed),
        ),
      ],
    );
  }
}
