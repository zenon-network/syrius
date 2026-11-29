import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Creates an encrypted keystore file from a mnemonic and then prompts for
/// initial node configuration.
class CreateKeyStoreScreen extends StatelessWidget {
  /// Creates a [CreateKeyStoreScreen].
  const CreateKeyStoreScreen(
    this._seed,
    this._password, {
    this._progressBarNumLevels = 5,
    this._keyStoreFileBloc,
    this._nodeManagementBuilder,
    this._onWalletCreated,
    super.key,
  });

  final String _seed;
  final String _password;
  final int _progressBarNumLevels;
  final KeyStoreFileBloc? _keyStoreFileBloc;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;
  final Future<void> Function(KeyStoreWalletFile walletFile)? _onWalletCreated;

  @override
  Widget build(BuildContext context) {
    final KeyStoreFileBloc? injectedBloc = _keyStoreFileBloc;
    final Widget view = _View(
      progressBarNumLevels: _progressBarNumLevels,
      nodeManagementBuilder: _nodeManagementBuilder,
      onWalletCreated: injectedBloc != null ? _onWalletCreated : null,
    );
    if (injectedBloc != null) {
      return BlocProvider<KeyStoreFileBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<KeyStoreFileBloc>(
      create: (_) => KeyStoreFileBloc(onWalletCreated: _onWalletCreated)
        ..add(
          KeyStoreFileCreateRequested(mnemonic: _seed, password: _password),
        ),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._progressBarNumLevels,
    this._nodeManagementBuilder,
    this._onWalletCreated,
  });

  final int _progressBarNumLevels;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;
  final Future<void> Function(KeyStoreWalletFile walletFile)? _onWalletCreated;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  bool _walletCreatedNotified = false;

  void _notifyWalletCreatedOnce(KeyStoreWalletFile walletFile) {
    final Future<void> Function(KeyStoreWalletFile walletFile)? callback =
        widget._onWalletCreated;
    if (callback == null || _walletCreatedNotified) {
      return;
    }
    _walletCreatedNotified = true;
    unawaited(_invokeCallbackSafely(callback, walletFile));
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

  @override
  Widget build(BuildContext context) {
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: SafeArea(
        child: Container(
          padding: EdgeInsets.symmetric(vertical: isCompact ? 16 : 30),
          child: Center(
            child: BlocConsumer<KeyStoreFileBloc, KeyStoreFileState>(
              listener: (BuildContext context, KeyStoreFileState state) {
                if (state is KeyStoreFileSuccess) {
                  _notifyWalletCreatedOnce(state.walletFile);
                }
              },
              builder: (BuildContext context, KeyStoreFileState state) {
                return switch (state) {
                  KeyStoreFileSuccess() => _buildNodeManagement(
                    context,
                    isCompact: isCompact,
                  ),
                  KeyStoreFileFailure(:final Object error) => SyriusErrorWidget(
                    error,
                  ),
                  KeyStoreFileInitial() ||
                  KeyStoreFileLoading() => const SyriusLoadingWidget(),
                };
              },
            ),
          ),
        ),
      ),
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
