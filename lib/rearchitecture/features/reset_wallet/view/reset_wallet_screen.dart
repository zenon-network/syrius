import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/reset_wallet/reset_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/splash/splash.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Confirmation screen before permanently erasing wallet files, cache, and
/// P2P HTLC swaps via [SplashScreen].
///
/// When a software keystore wallet is unlocked (e.g. entered from
/// Settings -> Security -> Remove wallet, Screen 31), enforces a 3-word seed
/// confirmation check before enabling the destructive Reset action.
class ResetWalletScreen extends StatelessWidget {
  /// Creates a [ResetWalletScreen].
  const ResetWalletScreen({
    super.key,
    this._cubit,
    this._onNavigateToResetSplash,
    this._requireSeedCheck,
    this._loadSeedWords,
    this._seedCheckIndexes,
  });

  final ResetWalletCubit? _cubit;
  final VoidCallback? _onNavigateToResetSplash;
  final bool? _requireSeedCheck;
  final Future<List<String>?> Function()? _loadSeedWords;
  final List<int>? _seedCheckIndexes;

  @override
  Widget build(BuildContext context) {
    final ResetWalletCubit? injected = _cubit;
    final Widget view = _View(
      onNavigateToResetSplash: _onNavigateToResetSplash,
      requireSeedCheck: _requireSeedCheck,
      loadSeedWords: _loadSeedWords,
      seedCheckIndexes: _seedCheckIndexes,
    );
    if (injected != null) {
      return BlocProvider<ResetWalletCubit>.value(value: injected, child: view);
    }

    return BlocProvider<ResetWalletCubit>(
      create: (_) => ResetWalletCubit(),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    this._onNavigateToResetSplash,
    this._requireSeedCheck,
    this._loadSeedWords,
    this._seedCheckIndexes,
  });

  final VoidCallback? _onNavigateToResetSplash;
  final bool? _requireSeedCheck;
  final Future<List<String>?> Function()? _loadSeedWords;
  final List<int>? _seedCheckIndexes;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  List<String>? _seedWords;
  List<int> _checkIndexes = const <int>[];
  final Map<int, TextEditingController> _wordControllers =
      <int, TextEditingController>{};
  bool _loadingSeed = false;

  bool get _shouldRequireSeedCheck {
    final bool? explicit = widget._requireSeedCheck;
    if (explicit != null) {
      return explicit;
    }
    return widget._loadSeedWords != null || kWalletFile is KeyStoreWalletFile;
  }

  @override
  void initState() {
    super.initState();
    if (_shouldRequireSeedCheck) {
      unawaited(_initSeedCheck());
    }
  }

  Future<void> _initSeedCheck() async {
    setState(() => _loadingSeed = true);
    try {
      final List<String>? words = widget._loadSeedWords != null
          ? await widget._loadSeedWords!()
          : await _defaultLoadSeedWords();
      if (!mounted) {
        return;
      }
      if (words == null || words.isEmpty) {
        setState(() {
          _loadingSeed = false;
          _seedWords = null;
        });
        return;
      }
      final List<int> indexes = _pickCheckIndexes(words.length);
      for (final int idx in indexes) {
        _wordControllers[idx] = TextEditingController();
      }
      setState(() {
        _seedWords = words;
        _checkIndexes = indexes;
        _loadingSeed = false;
      });
    } on Object catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loadingSeed = false;
        _seedWords = null;
      });
    }
  }

  Future<List<String>?> _defaultLoadSeedWords() async {
    final WalletFile? walletFile = kWalletFile;
    if (walletFile is! KeyStoreWalletFile) {
      return null;
    }
    final String? mnemonic = await walletFile.access<String?>(
      (Wallet wallet) async => (wallet as KeyStore).mnemonic,
    );
    if (mnemonic == null || mnemonic.trim().isEmpty) {
      return null;
    }
    return mnemonic.trim().split(RegExp(r'\s+'));
  }

  List<int> _pickCheckIndexes(int length) {
    final List<int>? injected = widget._seedCheckIndexes;
    if (injected != null && injected.isNotEmpty) {
      return injected.where((int i) => i >= 0 && i < length).toList();
    }
    final Random random = Random.secure();
    final int target = min(3, length);
    final List<int> picks = <int>[];
    while (picks.length < target) {
      final int idx = random.nextInt(length);
      if (!picks.contains(idx)) {
        picks.add(idx);
      }
    }
    picks.sort();
    return picks;
  }

  bool get _isSeedCheckSatisfied {
    if (_loadingSeed) {
      return false;
    }
    final List<String>? words = _seedWords;
    if (words == null || _checkIndexes.isEmpty) {
      return true;
    }
    for (final int idx in _checkIndexes) {
      final String entered =
          _wordControllers[idx]?.text.trim().toLowerCase() ?? '';
      if (entered != words[idx].trim().toLowerCase()) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    for (final TextEditingController controller in _wordControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: BlocConsumer<ResetWalletCubit, ResetWalletState>(
          listener: (BuildContext context, ResetWalletState state) {
            if (state is ResetWalletReadyToNavigate) {
              final VoidCallback? override = widget._onNavigateToResetSplash;
              if (override != null) {
                override();
                return;
              }
              Navigator.of(context).pushAndRemoveUntil<void>(
                MaterialPageRoute<void>(
                  builder: (_) => const SplashScreen(resetWalletFlow: true),
                ),
                (Route<dynamic> route) => false,
              );
            }
          },
          builder: (BuildContext context, ResetWalletState state) {
            final bool isResetting = state is ResetWalletInProgress;
            final bool canReset = !isResetting && _isSeedCheckSatisfied;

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
                        Row(
                          children: <Widget>[
                            SyriusGhostButton(
                              label: context.l10n.back,
                              icon: Icons.chevron_left,
                              onPressed: isResetting
                                  ? null
                                  : () => Navigator.of(context).pop(),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                context.l10n.resetWallet,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: tokens.errorSurface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: tokens.errorBorder),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 22,
                                color: tokens.error,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  context.l10n.allWalletDataErasedPermanently,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.45,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_loadingSeed) ...<Widget>[
                          const SizedBox(height: 18),
                          Center(
                            child: SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tokens.znnGreen,
                              ),
                            ),
                          ),
                        ] else if (_seedWords != null &&
                            _checkIndexes.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 18),
                          _buildSeedCheckSection(context, tokens),
                        ],
                        const SizedBox(height: 22),
                        Row(
                          children: <Widget>[
                            SyriusPillButton(
                              label: context.l10n.cancel,
                              onPressed: isResetting
                                  ? null
                                  : () => Navigator.of(context).pop(),
                            ),
                            const Spacer(),
                            SyriusPillButton(
                              key: const Key('reset_wallet_confirm_button'),
                              label: context.l10n.reset,
                              destructive: true,
                              isLoading: isResetting,
                              onPressed: canReset
                                  ? () {
                                      unawaited(
                                        context
                                            .read<ResetWalletCubit>()
                                            .confirmReset(),
                                      );
                                    }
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
    );
  }

  Widget _buildSeedCheckSection(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    final List<String> words = _seedWords!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          context.l10n.confirmSeedWordsToContinue,
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            for (int i = 0; i < _checkIndexes.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: _buildSeedWordInput(
                  context,
                  tokens: tokens,
                  wordIndex: _checkIndexes[i],
                  expectedWord: words[_checkIndexes[i]],
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildSeedWordInput(
    BuildContext context, {
    required SyriusThemeTokens tokens,
    required int wordIndex,
    required String expectedWord,
  }) {
    final TextEditingController controller = _wordControllers[wordIndex]!;
    final String entered = controller.text.trim().toLowerCase();
    final bool matched =
        entered.isNotEmpty && entered == expectedWord.trim().toLowerCase();
    final String wordLabel = context.l10n.wordNumber(wordIndex + 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              wordLabel.toUpperCase(),
              style: tokens.microLabelStyle(
                color: matched ? tokens.znnGreen : tokens.textMuted,
              ),
            ),
            if (matched) ...<Widget>[
              const SizedBox(width: 4),
              Icon(Icons.check_rounded, size: 13, color: tokens.znnGreen),
            ],
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          key: Key('reset_seed_word_${wordIndex + 1}'),
          controller: controller,
          onChanged: (_) => setState(() {}),
          style: tokens.monoStyle(color: tokens.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            hintText: wordLabel,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(
                color: matched ? tokens.znnGreen : tokens.border,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(
                color: matched ? tokens.znnGreen : tokens.borderStrong,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
