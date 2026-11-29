import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Screen prompting for the Seed Vault Key to decrypt an imported keystore.
class ImportWalletDecryptScreen extends StatelessWidget {
  /// Creates an [ImportWalletDecryptScreen].
  const ImportWalletDecryptScreen(this._path, {this._decryptBloc, super.key});

  final String _path;
  final DecryptWalletFileBloc? _decryptBloc;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(path: _path);
    final DecryptWalletFileBloc? injectedBloc = _decryptBloc;
    if (injectedBloc != null) {
      return BlocProvider<DecryptWalletFileBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<DecryptWalletFileBloc>(
      create: (_) => DecryptWalletFileBloc(),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({required this._path});

  final String _path;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  String? _passwordErrorText;

  final TextEditingController _passwordController = TextEditingController();
  final GlobalKey<LoadingButtonState> _loadingButtonKey =
      GlobalKey<LoadingButtonState>();

  @override
  Widget build(BuildContext context) {
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: SafeArea(
        child: BlocConsumer<DecryptWalletFileBloc, DecryptWalletFileState>(
          listener: _onDecryptStateChanged,
          builder: (BuildContext context, DecryptWalletFileState state) {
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
                        constraints: BoxConstraints(
                          maxWidth: 480,
                          minHeight: (constraints.maxHeight - 40).clamp(
                            0.0,
                            double.infinity,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _buildHeader(context, isCompact: true),
                            const SizedBox(height: 24),
                            Center(
                              child: PasswordInputField(
                                hintText: context.l10n.password,
                                controller: _passwordController,
                                onChanged: (_) => setState(() {}),
                                errorText: _passwordErrorText,
                                onSubmitted: (_) =>
                                    _onSubmitPressed(context, state),
                              ),
                            ),
                            const SizedBox(height: 24),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                _buildGoBackButton(context),
                                const SizedBox(height: 12),
                                Center(
                                  child: _buildContinueButton(
                                    context,
                                    state,
                                    isCompact: true,
                                  ),
                                ),
                              ],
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
                        _buildHeader(context, isCompact: false),
                        const SizedBox(height: 24),
                        PasswordInputField(
                          hintText: context.l10n.password,
                          controller: _passwordController,
                          onChanged: (_) => setState(() {}),
                          errorText: _passwordErrorText,
                          onSubmitted: (_) => _onSubmitPressed(context, state),
                        ),
                        const SizedBox(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            _buildGoBackButton(context),
                            kSpacingBetweenActionButtons,
                            _buildContinueButton(
                              context,
                              state,
                              isCompact: false,
                            ),
                          ],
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

  Widget _buildHeader(BuildContext context, {required bool isCompact}) {
    return Column(
      children: <Widget>[
        if (isCompact)
          const CompactStepProgressBar(currentLevel: 2)
        else
          const ProgressBar(currentLevel: 2),
        SizedBox(height: isCompact ? 24 : 30),
        Text(
          context.l10n.unlockYourSeedVault,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        kVerticalSpacing,
        Text(
          context.l10n.inputSeedVaultKeyToContinue,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      ],
    );
  }

  Widget _buildGoBackButton(BuildContext context) {
    return OnboardingButton(
      onPressed: () => Navigator.pop(context),
      text: context.l10n.goBack,
    );
  }

  Widget _buildContinueButton(
    BuildContext context,
    DecryptWalletFileState state, {
    required bool isCompact,
  }) {
    final VoidCallback? onPressed = _passwordController.text.isNotEmpty
        ? () => _onSubmitPressed(context, state)
        : null;
    if (isCompact) {
      return LoadingButton(
        key: _loadingButtonKey,
        minimumSize: const Size(220, 44),
        onPressed: onPressed,
        text: context.l10n.continueText,
      );
    }

    return LoadingButton.onboarding(
      key: _loadingButtonKey,
      onPressed: onPressed,
      text: context.l10n.continueText,
    );
  }

  void _onSubmitPressed(BuildContext context, DecryptWalletFileState state) {
    if (_passwordController.text.isEmpty ||
        state is DecryptWalletFileLoading ||
        _loadingButtonKey.currentState?.btnState == ButtonState.busy) {
      return;
    }

    context.read<DecryptWalletFileBloc>().add(
      DecryptWalletFileRequested(
        path: widget._path,
        password: _passwordController.text,
      ),
    );
  }

  void _onDecryptStateChanged(
    BuildContext context,
    DecryptWalletFileState state,
  ) {
    switch (state) {
      case DecryptWalletFileLoading():
        _loadingButtonKey.currentState?.animateForward();
      case DecryptWalletFileSuccess(:final WalletFile walletFile):
        unawaited(_handleDecryptedWallet(context, walletFile));
      case DecryptWalletFileFailure():
        _loadingButtonKey.currentState?.animateReverse();
        setState(() {
          _passwordErrorText = _localizedDecryptError(context, state);
        });
      case DecryptWalletFileInitial():
        break;
    }
  }

  String _localizedDecryptError(
    BuildContext context,
    DecryptWalletFileFailure state,
  ) {
    return switch (state.reason) {
      DecryptWalletFileFailureReason.incorrectPassword =>
        context.l10n.incorrectPassword,
      DecryptWalletFileFailureReason.invalidKeystoreFormat =>
        context.l10n.notAValidKeystoreFile,
      DecryptWalletFileFailureReason.fileNotFound =>
        context.l10n.walletFileDoesNotExist,
      DecryptWalletFileFailureReason.notRegularFile =>
        context.l10n.walletPathNotRegularFile,
      DecryptWalletFileFailureReason.fileTooLarge =>
        context.l10n.walletFileTooLarge,
      DecryptWalletFileFailureReason.unsupportedWalletType =>
        context.l10n.unsupportedWalletFileType,
      DecryptWalletFileFailureReason.hardwareWalletNotSupportedOnMobile =>
        context.l10n.hardwareWalletsNotSupportedOnMobile,
      DecryptWalletFileFailureReason.unknown =>
        state.isIncorrectPassword
            ? context.l10n.incorrectPassword
            : state.error is FormatException
            ? context.l10n.notAValidKeystoreFile
            : state.error is SyriusException
            ? (state.error as SyriusException).localizedMessage(context.l10n)
            : state.error.toString(),
    };
  }

  Future<void> _handleDecryptedWallet(
    BuildContext context,
    WalletFile walletFile,
  ) async {
    String? mnemonic;
    try {
      if (walletFile is! KeyStoreWalletFile) {
        _loadingButtonKey.currentState?.animateReverse();
        if (!mounted) {
          return;
        }
        setState(() {
          _passwordErrorText = context.l10n.unsupportedWalletFileType;
        });
        return;
      }

      mnemonic = await walletFile.access<String>(
        (Wallet wallet) => Future<String>.value((wallet as KeyStore).mnemonic!),
      );
    } on Object catch (error) {
      _loadingButtonKey.currentState?.animateReverse();
      if (!mounted) {
        return;
      }
      setState(() {
        _passwordErrorText = error.toString();
      });
      return;
    } finally {
      try {
        await walletFile.close();
      } on Object catch (_) {
        // Best-effort cleanup of the temporary decrypted keystore handle.
      }
    }

    _loadingButtonKey.currentState?.animateReverse();
    if (!context.mounted) {
      return;
    }
    setState(() {
      _passwordErrorText = null;
    });
    NavigationUtils.push(context, ImportWalletPasswordScreen(mnemonic));
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }
}
