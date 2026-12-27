import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/reset_wallet/reset_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/splash/splash.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Confirmation screen before permanently erasing wallet files, cache, and
/// P2P HTLC swaps via [SplashScreen].
///
/// When a software keystore wallet is unlocked (e.g. entered from
/// Settings -> Security -> Remove wallet, Screen 31), enforces a 3-word seed
/// confirmation check before enabling the destructive Reset action. Fails
/// closed if the seed cannot be loaded (falling back to wallet password
/// verification when available, or keeping Reset disabled).
class ResetWalletScreen extends StatelessWidget {
  /// Creates a [ResetWalletScreen].
  const ResetWalletScreen({
    super.key,
    this._cubit,
    this._onNavigateToResetSplash,
    this._requireSeedCheck,
    this._loadSeedWords,
    this._seedCheckIndexes,
    this._walletPath,
    this._walletDisplayName,
    this._hasOtherWallets,
    this._discoverWallets,
    this._verifyFallbackPassword,
  });

  final ResetWalletCubit? _cubit;
  final VoidCallback? _onNavigateToResetSplash;
  final bool? _requireSeedCheck;
  final Future<List<String>?> Function()? _loadSeedWords;
  final List<int>? _seedCheckIndexes;
  final String? _walletPath;
  final String? _walletDisplayName;
  final bool? _hasOtherWallets;
  final Future<List<WalletFileMetadata>> Function()? _discoverWallets;
  final Future<bool> Function(String password)? _verifyFallbackPassword;

  @override
  Widget build(BuildContext context) {
    final ResetWalletCubit? injected = _cubit;
    final Widget view = _View(
      onNavigateToResetSplash: _onNavigateToResetSplash,
      requireSeedCheck: _requireSeedCheck,
      loadSeedWords: _loadSeedWords,
      seedCheckIndexes: _seedCheckIndexes,
      walletPath: _walletPath,
      walletDisplayName: _walletDisplayName,
      hasOtherWallets: _hasOtherWallets,
      discoverWallets: _discoverWallets,
      verifyFallbackPassword: _verifyFallbackPassword,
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
    this._walletPath,
    this._walletDisplayName,
    this._hasOtherWallets,
    this._discoverWallets,
    this._verifyFallbackPassword,
  });

  final VoidCallback? _onNavigateToResetSplash;
  final bool? _requireSeedCheck;
  final Future<List<String>?> Function()? _loadSeedWords;
  final List<int>? _seedCheckIndexes;
  final String? _walletPath;
  final String? _walletDisplayName;
  final bool? _hasOtherWallets;
  final Future<List<WalletFileMetadata>> Function()? _discoverWallets;
  final Future<bool> Function(String password)? _verifyFallbackPassword;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  List<String>? _seedWords;
  List<int> _checkIndexes = const <int>[];
  final Map<int, TextEditingController> _wordControllers =
      <int, TextEditingController>{};
  final TextEditingController _fallbackPasswordController =
      TextEditingController();
  bool _loadingSeed = false;
  bool _seedLoadFailed = false;
  bool _verifyingFallbackPassword = false;
  String? _fallbackPasswordError;
  bool? _hasOtherWallets;

  String? get _effectiveWalletPath {
    final String? path = widget._walletPath ?? kWalletPath;
    return path != null && path.isNotEmpty ? path : null;
  }

  String? get _resolvedWalletDisplayName {
    final String? explicit = widget._walletDisplayName?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    final String? path = _effectiveWalletPath;
    if (path == null) {
      return null;
    }
    final String base = p.basenameWithoutExtension(path);
    final String raw = base.isNotEmpty ? base : p.basename(path);
    return WalletFileMetadata.formatDisplayName(raw);
  }

  bool get _hasPasswordFallback =>
      widget._verifyFallbackPassword != null || _effectiveWalletPath != null;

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
    _hasOtherWallets = widget._hasOtherWallets;
    if (_hasOtherWallets == null && _effectiveWalletPath != null) {
      unawaited(_detectOtherWallets());
    }
    if (_shouldRequireSeedCheck) {
      unawaited(_initSeedCheck());
    }
  }

  @override
  void didUpdateWidget(covariant _View oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget._hasOtherWallets != oldWidget._hasOtherWallets ||
        widget._walletPath != oldWidget._walletPath) {
      _hasOtherWallets = widget._hasOtherWallets;
      if (_hasOtherWallets == null && _effectiveWalletPath != null) {
        unawaited(_detectOtherWallets());
      }
    }
  }

  Future<void> _detectOtherWallets() async {
    final String? targetPath = _effectiveWalletPath;
    if (targetPath == null) {
      return;
    }
    try {
      final List<WalletFileMetadata> wallets = widget._discoverWallets != null
          ? await widget._discoverWallets!()
          : await WalletUtils.discoverWallets(includeActiveWalletPath: false);
      if (!mounted) {
        return;
      }
      final String normalizedTarget = p.normalize(targetPath);
      final bool othersExist = wallets.any(
        (WalletFileMetadata meta) =>
            p.normalize(meta.walletPath) != normalizedTarget,
      );
      setState(() {
        _hasOtherWallets = othersExist;
      });
    } on Object catch (_) {
      // Fall back to full-reset warning when wallet discovery fails.
    }
  }

  Future<void> _initSeedCheck() async {
    setState(() {
      _loadingSeed = true;
      _seedLoadFailed = false;
    });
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
          _seedLoadFailed = true;
        });
        return;
      }
      final List<int> indexes = _pickCheckIndexes(words.length);
      if (indexes.isEmpty) {
        setState(() {
          _loadingSeed = false;
          _seedWords = null;
          _seedLoadFailed = true;
        });
        return;
      }
      for (final int idx in indexes) {
        _wordControllers[idx] = TextEditingController();
      }
      setState(() {
        _seedWords = words;
        _checkIndexes = indexes;
        _loadingSeed = false;
        _seedLoadFailed = false;
      });
    } on Object catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loadingSeed = false;
        _seedWords = null;
        _seedLoadFailed = true;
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

  bool get _isVerificationReady {
    if (!_shouldRequireSeedCheck) {
      return true;
    }
    if (_loadingSeed || _verifyingFallbackPassword) {
      return false;
    }
    if (_seedLoadFailed || _seedWords == null || _checkIndexes.isEmpty) {
      // Fail closed: never allow reset when seed loading failed unless the
      // user supplies a password to verify via fallback.
      return _hasPasswordFallback &&
          _fallbackPasswordController.text.isNotEmpty;
    }
    final List<String> words = _seedWords!;
    for (final int idx in _checkIndexes) {
      final String entered =
          _wordControllers[idx]?.text.trim().toLowerCase() ?? '';
      if (entered != words[idx].trim().toLowerCase()) {
        return false;
      }
    }
    return true;
  }

  Future<void> _onResetPressed(BuildContext context) async {
    if (!_isVerificationReady) {
      return;
    }
    if (_shouldRequireSeedCheck &&
        (_seedLoadFailed || _seedWords == null || _checkIndexes.isEmpty)) {
      if (!_hasPasswordFallback) {
        return;
      }
      setState(() {
        _verifyingFallbackPassword = true;
        _fallbackPasswordError = null;
      });
      bool verified = false;
      try {
        final String password = _fallbackPasswordController.text;
        if (widget._verifyFallbackPassword != null) {
          verified = await widget._verifyFallbackPassword!(password);
        } else {
          final WalletFile opened = await WalletUtils.decryptWalletFile(
            _effectiveWalletPath!,
            password,
          );
          await opened.close();
          verified = true;
        }
      } on Object catch (_) {
        verified = false;
      }
      if (!mounted) {
        return;
      }
      if (!verified) {
        setState(() {
          _verifyingFallbackPassword = false;
          _fallbackPasswordError = context.l10n.incorrectPassword;
        });
        return;
      }
      setState(() {
        _verifyingFallbackPassword = false;
      });
    }
    if (!context.mounted) {
      return;
    }
    unawaited(context.read<ResetWalletCubit>().confirmReset());
  }

  @override
  void dispose() {
    for (final TextEditingController controller in _wordControllers.values) {
      controller.dispose();
    }
    _fallbackPasswordController.dispose();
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
            final bool isResetting =
                state is ResetWalletInProgress || _verifyingFallbackPassword;
            final bool canReset = !isResetting && _isVerificationReady;
            final bool singleWalletRemoval = _hasOtherWallets == true;
            final String? walletDisplayName = _resolvedWalletDisplayName;
            final bool isCompact = MediaQuery.sizeOf(context).width < 560;
            final String warningMessage = singleWalletRemoval
                ? (platformCapabilities.isMobile
                      ? context.l10n.deletesEncryptedWalletFileFromDevice
                      : context.l10n.deletesEncryptedWalletFileFromComputer)
                : context.l10n.allWalletDataErasedPermanently;

            return SafeArea(
              child: Center(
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
                                singleWalletRemoval
                                    ? context.l10n.removeWallet
                                    : context.l10n.resetWallet,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (walletDisplayName != null) ...<Widget>[
                          const SizedBox(height: 16),
                          Container(
                            key: const Key('reset_wallet_target_banner'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.surfaceElevated,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: tokens.border),
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  kWalletFile?.isHardwareWallet == true
                                      ? Icons.usb_rounded
                                      : Icons.key_rounded,
                                  size: 16,
                                  color: tokens.textSecondary,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${context.l10n.wallet}:',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    walletDisplayName,
                                    key: const Key('reset_wallet_target_name'),
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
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
                                  warningMessage,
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
                          _buildSeedCheckSection(
                            context,
                            tokens,
                            isCompact: isCompact,
                          ),
                        ] else if (_shouldRequireSeedCheck &&
                            _seedLoadFailed) ...<Widget>[
                          const SizedBox(height: 18),
                          _buildFallbackVerificationSection(context, tokens),
                        ],
                        const SizedBox(height: 22),
                        if (isCompact)
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 10,
                            runSpacing: 10,
                            children: <Widget>[
                              SyriusPillButton(
                                label: context.l10n.cancel,
                                onPressed: isResetting
                                    ? null
                                    : () => Navigator.of(context).pop(),
                              ),
                              SyriusPillButton(
                                key: const Key('reset_wallet_confirm_button'),
                                label: singleWalletRemoval
                                    ? context.l10n.removeWallet
                                    : context.l10n.reset,
                                destructive: true,
                                isLoading: isResetting,
                                onPressed: canReset
                                    ? () => unawaited(_onResetPressed(context))
                                    : null,
                              ),
                            ],
                          )
                        else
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
                                label: singleWalletRemoval
                                    ? context.l10n.removeWallet
                                    : context.l10n.reset,
                                destructive: true,
                                isLoading: isResetting,
                                onPressed: canReset
                                    ? () => unawaited(_onResetPressed(context))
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
            );
          },
        ),
      ),
    );
  }

  Widget _buildFallbackVerificationSection(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    if (!_hasPasswordFallback) {
      return Text(
        context.l10n.unableToVerifySeedPhrase,
        style: TextStyle(fontSize: 13, color: tokens.error),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          context.l10n.enterPasswordToAccessWallet,
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
        const SizedBox(height: 10),
        PasswordInputField(
          key: const Key('reset_fallback_password_field'),
          controller: _fallbackPasswordController,
          expand: true,
          hasError: _fallbackPasswordError != null,
          hintText: context.l10n.password,
          errorText: _fallbackPasswordError,
          onChanged: (_) {
            setState(() {
              _fallbackPasswordError = null;
            });
          },
          onSubmitted: (_) => unawaited(_onResetPressed(context)),
        ),
      ],
    );
  }

  Widget _buildSeedCheckSection(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isCompact,
  }) {
    final List<String> words = _seedWords!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          context.l10n.confirmSeedWordsToContinue,
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
        const SizedBox(height: 12),
        if (isCompact)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = 0; i < _checkIndexes.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 10),
                _buildSeedWordInput(
                  context,
                  tokens: tokens,
                  wordIndex: _checkIndexes[i],
                  expectedWord: words[_checkIndexes[i]],
                ),
              ],
            ],
          )
        else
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
