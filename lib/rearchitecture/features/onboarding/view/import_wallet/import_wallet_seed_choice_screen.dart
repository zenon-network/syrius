import 'dart:async';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Redesigned wallet import screen matching mockup Screen 44 (`#import`).
class ImportWalletSeedChoiceScreen extends StatelessWidget {
  /// Creates an [ImportWalletSeedChoiceScreen].
  ///
  /// The optional [clearAddressesBox] parameter is retained for backwards
  /// compatibility; [ZenonAddressUtils.setAddresses] isolates addresses per
  /// wallet on decryption so this screen does not eagerly clear
  /// `kAddressesBox` when mounted.
  const ImportWalletSeedChoiceScreen({
    this._findExistingWalletByAddress,
    // Retained for backwards compatibility with existing callers/tests.
    // ignore: avoid_unused_constructor_parameters
    Future<void> Function()? clearAddressesBox,
    super.key,
  });

  final Future<WalletFileMetadata?> Function(String baseAddress)?
  _findExistingWalletByAddress;

  @override
  Widget build(BuildContext context) {
    return _View(findExistingWalletByAddress: _findExistingWalletByAddress);
  }
}

class _View extends StatefulWidget {
  const _View({this._findExistingWalletByAddress});

  final Future<WalletFileMetadata?> Function(String baseAddress)?
  _findExistingWalletByAddress;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  bool _isSeed12Selected = true;
  bool _isCheckingDuplicate = false;
  String? _walletFilePath;
  String? _inlineError;
  final TextEditingController _seedController = TextEditingController();
  final GlobalKey<SelectFileWidgetState> _selectFileKey =
      GlobalKey<SelectFileWidgetState>();

  int get _expectedWordCount => _isSeed12Selected ? 12 : 24;

  List<String> get _enteredWords => _seedController.text
      .trim()
      .split(RegExp(r'\s+'))
      .where((String w) => w.isNotEmpty)
      .map((String w) => w.toLowerCase())
      .toList();

  @override
  void dispose() {
    _seedController.dispose();
    super.dispose();
  }

  void _onSeedChanged(String value) {
    final List<String> words = value
        .trim()
        .split(RegExp(r'\s+'))
        .where((String w) => w.isNotEmpty)
        .toList();
    setState(() {
      _inlineError = null;
      if (words.isNotEmpty && _walletFilePath != null) {
        _walletFilePath = null;
        _selectFileKey.currentState?.resetMessageToUser();
      }
      if (words.length > 12 && _isSeed12Selected) {
        _isSeed12Selected = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final List<String> words = _enteredWords;
    final bool hasFullSeed = words.length == _expectedWordCount;
    final bool hasFile = _walletFilePath != null;
    final bool canContinue = hasFullSeed || hasFile;
    final bool overLimit = words.length > _expectedWordCount;

    final Widget wordCountToggle = SyriusSegmentedControl<bool>(
      selected: _isSeed12Selected,
      onChanged: (bool is12) {
        setState(() {
          _isSeed12Selected = is12;
          _inlineError = null;
        });
      },
      options: <SyriusSegmentOption<bool>>[
        SyriusSegmentOption<bool>(
          value: true,
          label: context.l10n.wordsCount(12),
        ),
        SyriusSegmentOption<bool>(
          value: false,
          label: context.l10n.wordsCount(24),
        ),
      ],
    );

    final Widget continueButton = SyriusGradientButton(
      key: const Key('import_wallet_continue_button'),
      label: context.l10n.continueText,
      isLoading: _isCheckingDuplicate,
      expanded: isCompact,
      onPressed: canContinue && !_isCheckingDuplicate
          ? () => unawaited(_onContinuePressed(context))
          : null,
    );

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: isCompact
                  ? const EdgeInsets.fromLTRB(16, 44, 16, 24)
                  : const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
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
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              context.l10n.importYourWallet,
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
                      SelectFileWidget(
                        key: _selectFileKey,
                        title: platformCapabilities.isMobile
                            ? context.l10n.typeSeedOrSelectWalletFile
                            : context.l10n.typeSeedOrDropWalletFile,
                        subtitle:
                            context.l10n.anyFileNameAcceptedAsSyriusKeyfile,
                        onPathFoundCallback: (String path) {
                          setState(() {
                            _walletFilePath = path;
                            _inlineError = null;
                          });
                        },
                        onClearedCallback: () {
                          setState(() {
                            _walletFilePath = null;
                            _inlineError = null;
                          });
                        },
                      ),
                      const SizedBox(height: 14),
                      Stack(
                        children: <Widget>[
                          TextField(
                            key: const Key('import_seed_text_field'),
                            controller: _seedController,
                            maxLines: 3,
                            onChanged: _onSeedChanged,
                            style: tokens.monoStyle(
                              fontSize: 13.5,
                              color: tokens.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: context.l10n.inputSeedOrImportSeedVault,
                              contentPadding: const EdgeInsets.fromLTRB(
                                14,
                                12,
                                14,
                                30,
                              ),
                              enabledBorder: _inlineError != null
                                  ? OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: tokens.error,
                                        width: 1.5,
                                      ),
                                    )
                                  : null,
                              focusedBorder: _inlineError != null
                                  ? OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: tokens.error,
                                        width: 1.5,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                          Positioned(
                            right: 12,
                            bottom: 8,
                            child: Text(
                              context.l10n.countOfTotal(
                                words.length,
                                _expectedWordCount,
                              ),
                              style: tokens.monoStyle(
                                fontSize: 11.5,
                                color: overLimit || _inlineError != null
                                    ? tokens.error
                                    : hasFullSeed
                                    ? tokens.znnGreen
                                    : tokens.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_inlineError != null) ...<Widget>[
                        const SizedBox(height: 8),
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 15,
                              color: tokens.error,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _inlineError!,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: tokens.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 18),
                      if (isCompact)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Center(child: wordCountToggle),
                            const SizedBox(height: 14),
                            continueButton,
                          ],
                        )
                      else
                        Row(
                          children: <Widget>[
                            wordCountToggle,
                            const Spacer(),
                            continueButton,
                          ],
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
  }

  Future<WalletFileMetadata?> _findExistingWallet(String baseAddress) async {
    final Future<WalletFileMetadata?> Function(String)? injected =
        widget._findExistingWalletByAddress;
    if (injected != null) {
      return await injected(baseAddress);
    }
    if (WidgetsBinding.instance is! WidgetsFlutterBinding) {
      return null;
    }
    return await WalletFile.findExistingWalletWithBaseAddress(baseAddress);
  }

  Future<void> _onContinuePressed(BuildContext context) async {
    if (_isCheckingDuplicate) {
      return;
    }
    if (_walletFilePath != null) {
      final String selectedPath = _walletFilePath!;
      setState(() => _isCheckingDuplicate = true);
      WalletFileMetadata? existing;
      try {
        final WalletFileMetadata? droppedMeta =
            WidgetsBinding.instance is WidgetsFlutterBinding ||
                widget._findExistingWalletByAddress != null
            ? await WalletFile.peekMetadata(selectedPath)
            : null;
        final String? droppedBaseAddress = droppedMeta?.baseAddress;
        if (droppedBaseAddress != null && droppedBaseAddress.isNotEmpty) {
          existing = await _findExistingWallet(droppedBaseAddress);
        }
      } on Object catch (_) {
        existing = null;
      }
      if (!context.mounted) {
        return;
      }
      if (existing != null) {
        final String existingName = existing.displayName;
        setState(() {
          _isCheckingDuplicate = false;
          _inlineError = platformCapabilities.isMobile
              ? context.l10n.walletAlreadyOnThisDevice(existingName)
              : context.l10n.walletAlreadyOnThisComputer(existingName);
        });
        return;
      }
      setState(() => _isCheckingDuplicate = false);
      NavigationUtils.push(
        context,
        ImportWalletDecryptScreen(
          selectedPath,
          findExistingWalletByAddress: widget._findExistingWalletByAddress,
        ),
      );
      return;
    }

    final List<String> words = _enteredWords;
    if (!Mnemonic.validateMnemonic(words)) {
      setState(() {
        _inlineError = context.l10n.mnemonicIsNotValid;
      });
      return;
    }

    final String mnemonic = words.join(' ');
    setState(() => _isCheckingDuplicate = true);
    WalletFileMetadata? existing;
    try {
      final String baseAddress = await deriveSeedChoiceBaseAddressInIsolate(
        mnemonic,
      );
      existing = await _findExistingWallet(baseAddress);
    } on Exception catch (error, stackTrace) {
      Logger('ImportWalletSeedChoiceScreen').log(
        Level.WARNING,
        'Duplicate wallet lookup failed during mnemonic import',
        error,
        stackTrace,
      );
      existing = null;
    }
    if (!context.mounted) {
      return;
    }
    if (existing != null) {
      final String existingName = existing.displayName;
      setState(() {
        _isCheckingDuplicate = false;
        _inlineError = platformCapabilities.isMobile
            ? context.l10n.walletAlreadyOnThisDevice(existingName)
            : context.l10n.walletAlreadyOnThisComputer(existingName);
      });
      return;
    }
    setState(() => _isCheckingDuplicate = false);
    NavigationUtils.push(context, ImportWalletPasswordScreen(mnemonic));
  }
}

/// Derives the base Bech32 address for [mnemonic] on a worker isolate.
///
/// Kept as a top-level function so the `Isolate.run` closure cannot capture a
/// widget `State` (`this`).
@visibleForTesting
Future<String> deriveSeedChoiceBaseAddressInIsolate(String mnemonic) {
  return Isolate.run<String>(() => _deriveSeedChoiceBaseAddress(mnemonic));
}

Future<String> _deriveSeedChoiceBaseAddress(String mnemonic) async {
  final KeyStore keyStore = KeyStore.fromMnemonic(mnemonic);
  return (await (await keyStore.getAccount()).getAddress()).toString();
}
