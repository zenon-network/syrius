import 'dart:async';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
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
  const ImportWalletDecryptScreen(
    this._path, {
    this._decryptBloc,
    this._findExistingWalletByAddress,
    super.key,
  });

  final String _path;
  final DecryptWalletFileBloc? _decryptBloc;
  final Future<WalletFileMetadata?> Function(String baseAddress)?
  _findExistingWalletByAddress;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(
      path: _path,
      findExistingWalletByAddress: _findExistingWalletByAddress,
    );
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
  const _View({required this._path, this._findExistingWalletByAddress});

  final String _path;
  final Future<WalletFileMetadata?> Function(String baseAddress)?
  _findExistingWalletByAddress;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  String? _passwordErrorText;
  bool _isExtractingMnemonic = false;

  final TextEditingController _passwordController = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final String fileName = p.basename(widget._path);

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: BlocConsumer<DecryptWalletFileBloc, DecryptWalletFileState>(
            listener: _onDecryptStateChanged,
            builder: (BuildContext context, DecryptWalletFileState state) {
              final bool isLoading =
                  state is DecryptWalletFileLoading || _isExtractingMnemonic;
              final bool canContinue =
                  _passwordController.text.isNotEmpty && !isLoading;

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
                                  context.l10n.unlockYourSeedVault,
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
                              context.l10n.seedOrFile,
                              context.l10n.password,
                              context.l10n.ready,
                            ],
                            currentStep: 0,
                          ),
                          const SizedBox(height: 18),
                          Tooltip(
                            message: widget._path,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.surfaceSubtle,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: tokens.border),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Icon(
                                    Icons.description_outlined,
                                    size: 16,
                                    color: tokens.znnGreen,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      fileName,
                                      overflow: TextOverflow.ellipsis,
                                      style: tokens.monoStyle(
                                        fontSize: 12.5,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            context.l10n.inputSeedVaultKeyToContinue,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            context.l10n.password.toUpperCase(),
                            style: tokens.microLabelStyle(),
                          ),
                          const SizedBox(height: 6),
                          PasswordInputField(
                            controller: _passwordController,
                            expand: true,
                            autofocus: true,
                            hasError: _passwordErrorText != null,
                            hintText: context.l10n.password,
                            errorText: _passwordErrorText,
                            onChanged: (_) {
                              setState(() {
                                _passwordErrorText = null;
                              });
                            },
                            onSubmitted: (_) =>
                                _onSubmitPressed(context, state),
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
                              SyriusGradientButton(
                                key: const Key(
                                  'import_decrypt_continue_button',
                                ),
                                label: context.l10n.continueText,
                                isLoading: isLoading,
                                onPressed: canContinue
                                    ? () => _onSubmitPressed(context, state)
                                    : null,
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

  void _onSubmitPressed(BuildContext context, DecryptWalletFileState state) {
    if (_passwordController.text.isEmpty ||
        state is DecryptWalletFileLoading ||
        _isExtractingMnemonic) {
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
        break;
      case DecryptWalletFileSuccess(:final WalletFile walletFile):
        unawaited(_handleDecryptedWallet(context, walletFile));
      case DecryptWalletFileFailure():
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
    setState(() => _isExtractingMnemonic = true);
    String? mnemonic;
    try {
      if (walletFile is! KeyStoreWalletFile) {
        if (!mounted) {
          return;
        }
        setState(() {
          _isExtractingMnemonic = false;
          _passwordErrorText = context.l10n.unsupportedWalletFileType;
        });
        return;
      }

      mnemonic = await walletFile.access<String?>(
        (Wallet wallet) => Future<String?>.value((wallet as KeyStore).mnemonic),
      );
      if (mnemonic == null || mnemonic.trim().isEmpty) {
        if (!context.mounted) {
          return;
        }
        setState(() {
          _isExtractingMnemonic = false;
          _passwordErrorText =
              context.l10n.keystoreDoesNotContainRecoveryPhrase;
        });
        return;
      }
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isExtractingMnemonic = false;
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

    if (!context.mounted) {
      return;
    }

    WalletFileMetadata? existingWallet;
    try {
      final String trimmedMnemonic = mnemonic.trim();
      final List<String> words = trimmedMnemonic
          .split(RegExp(r'\s+'))
          .where((String w) => w.isNotEmpty)
          .toList();
      if (Mnemonic.validateMnemonic(words)) {
        final String baseAddress = await deriveDecryptBaseAddressInIsolate(
          trimmedMnemonic,
        );
        final Future<WalletFileMetadata?> Function(String)? injected =
            widget._findExistingWalletByAddress;
        if (injected != null) {
          existingWallet = await injected(baseAddress);
        } else if (WidgetsBinding.instance is WidgetsFlutterBinding) {
          existingWallet = await WalletFile.findExistingWalletWithBaseAddress(
            baseAddress,
          );
        }
      }
    } on Exception catch (error, stackTrace) {
      Logger('ImportWalletDecryptScreen').log(
        Level.WARNING,
        'Duplicate wallet lookup failed during keystore import',
        error,
        stackTrace,
      );
      existingWallet = null;
    }
    if (!context.mounted) {
      return;
    }
    if (existingWallet != null) {
      final String existingName = existingWallet.displayName;
      setState(() {
        _isExtractingMnemonic = false;
        _passwordErrorText = platformCapabilities.isMobile
            ? context.l10n.walletAlreadyOnThisDevice(existingName)
            : context.l10n.walletAlreadyOnThisComputer(existingName);
      });
      return;
    }

    setState(() {
      _isExtractingMnemonic = false;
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

/// Derives the base Bech32 address for [mnemonic] on a worker isolate.
///
/// Kept as a top-level function so the `Isolate.run` closure cannot capture a
/// widget `State` (`this`).
@visibleForTesting
Future<String> deriveDecryptBaseAddressInIsolate(String mnemonic) {
  return Isolate.run<String>(() => _deriveDecryptBaseAddress(mnemonic));
}

Future<String> _deriveDecryptBaseAddress(String mnemonic) async {
  final KeyStore keyStore = KeyStore.fromMnemonic(mnemonic);
  return (await (await keyStore.getAccount()).getAddress()).toString();
}
