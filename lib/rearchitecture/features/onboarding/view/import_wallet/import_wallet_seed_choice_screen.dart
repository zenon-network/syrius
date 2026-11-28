import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Redesigned wallet import screen matching mockup Screen 44 (`#import`).
class ImportWalletSeedChoiceScreen extends StatelessWidget {
  /// Creates an [ImportWalletSeedChoiceScreen].
  const ImportWalletSeedChoiceScreen({
    this._findExistingWalletByAddress,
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
    final List<String> words = _enteredWords;
    final bool hasFullSeed = words.length == _expectedWordCount;
    final bool hasFile = _walletFilePath != null;
    final bool canContinue = hasFullSeed || hasFile;
    final bool overLimit = words.length > _expectedWordCount;

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: SyriusCard(
                bordered: true,
                borderRadius: 12,
                padding: const EdgeInsets.fromLTRB(28, 24, 28, 26),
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
                        Text(
                          context.l10n.importYourWallet,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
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
                      title: context.l10n.typeSeedOrDropWalletFile,
                      subtitle: context.l10n.anyFileNameAcceptedAsSyriusKeyfile,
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
                    Row(
                      children: <Widget>[
                        SyriusSegmentedControl<bool>(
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
                        ),
                        const Spacer(),
                        SyriusGradientButton(
                          key: const Key('import_wallet_continue_button'),
                          label: context.l10n.continueText,
                          isLoading: _isCheckingDuplicate,
                          onPressed: canContinue && !_isCheckingDuplicate
                              ? () => unawaited(_onContinuePressed(context))
                              : null,
                        ),
                      ],
                    ),
                  ],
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
          _inlineError = context.l10n.walletAlreadyOnThisComputer(existingName);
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
      final KeyStore keyStore = KeyStore.fromMnemonic(mnemonic);
      final Address baseAddress = await (await keyStore.getAccount())
          .getAddress();
      existing = await _findExistingWallet(baseAddress.toString());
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
        _inlineError = context.l10n.walletAlreadyOnThisComputer(existingName);
      });
      return;
    }
    setState(() => _isCheckingDuplicate = false);
    NavigationUtils.push(context, ImportWalletPasswordScreen(mnemonic));
  }
}
