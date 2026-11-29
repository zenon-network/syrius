import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/export_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/cubit/wallet_backup_status_cubit.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/view/wallet_backup_reauth.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

/// Injectable native capture-protection and screenshot-warning seam for
/// [GuidedWalletBackupScreen].
///
/// Defaults to safe no-op hooks so the flow can be tested in isolation and
/// trivially wired to `MobilePrivacyScreenService.setSecureCaptureProtection`
/// and `MobilePrivacyScreenService.onScreenshotDetected`.
class WalletBackupSecurityHooks {
  /// Creates [WalletBackupSecurityHooks].
  const WalletBackupSecurityHooks({
    this._setSecureCaptureProtection,
    this._onScreenshotDetected,
  });

  final Future<void> Function({required bool enabled})?
  _setSecureCaptureProtection;
  final Stream<void>? _onScreenshotDetected;

  /// Enables or disables native capture protection while seed words are shown.
  Future<void> setSecureCaptureProtection({required bool enabled}) async {
    final Future<void> Function({required bool enabled})? callback =
        _setSecureCaptureProtection;
    if (callback == null) {
      return;
    }
    try {
      await callback(enabled: enabled);
    } on MissingPluginException {
      // Expected in unit/widget tests without a native mobile channel handler.
    } on Object {
      // Best-effort capture protection hook; never crash reveal teardown.
    }
  }

  /// Broadcast stream emitting whenever the host OS reports a screenshot while
  /// seed words are visible.
  Stream<void> get onScreenshotDetected =>
      _onScreenshotDetected ?? const Stream<void>.empty();
}

/// Optional integration seam for rendering the 3-word recovery phrase
/// confirmation quiz (for example `NewWalletConfirmSeedScreen` with an
/// `onVerified` callback).
typedef SeedSpotCheckQuizBuilder =
    Widget Function(
      BuildContext context,
      List<String> seedWords,
      VoidCallback onVerified,
    );

/// Optional override for building the encrypted Seed Vault export flow step.
typedef ExportSeedVaultBuilder =
    Widget Function(
      BuildContext context,
      String seed,
      FutureOr<void> Function() onExportSuccess,
    );

/// Initial stage for opening [GuidedWalletBackupScreen].
enum GuidedWalletBackupInitialStage {
  /// Starts on the backup method choice screen (recovery phrase or Seed Vault).
  choice,

  /// Starts on the concise 1-screen security reminder before reveal.
  reminder,

  /// Starts directly on the protected reveal screen (with `"•••••"`
  /// placeholders until fresh re-authentication succeeds).
  reveal,
}

/// Launches [GuidedWalletBackupScreen] and returns `true` when the user
/// completes either backup path.
Future<bool> openGuidedWalletBackup({
  required BuildContext context,
  WalletBackupStatusCubit? backupStatusCubit,
  WalletBackupStore? backupStore,
  WalletFile? walletFile,
  String? Function()? walletPathProvider,
  MobileAuthService? mobileAuthService,
  WalletBackupDecryptor? decryptWalletFile,
  WalletBackupSecurityHooks? securityHooks,
  SeedSpotCheckQuizBuilder? confirmSeedBuilder,
  ExportSeedVaultBuilder? exportVaultBuilder,
  GuidedWalletBackupInitialStage initialStage =
      GuidedWalletBackupInitialStage.choice,
}) async {
  final WalletBackupStatusCubit? resolvedCubit =
      backupStatusCubit ?? _tryReadBackupStatusCubit(context);
  final bool? completed = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => GuidedWalletBackupScreen(
        backupStatusCubit: resolvedCubit,
        backupStore: backupStore,
        walletFile: walletFile,
        walletPathProvider: walletPathProvider,
        mobileAuthService: mobileAuthService,
        decryptWalletFile: decryptWalletFile,
        securityHooks: securityHooks,
        confirmSeedBuilder: confirmSeedBuilder,
        exportVaultBuilder: exportVaultBuilder,
        initialStage: initialStage,
      ),
    ),
  );
  return completed ?? false;
}

WalletBackupStatusCubit? _tryReadBackupStatusCubit(BuildContext context) {
  try {
    return context.read<WalletBackupStatusCubit>();
  } on Object {
    return null;
  }
}

/// Frictionless guided deferred backup flow offering both paper recovery phrase
/// verification (Option A) and encrypted Seed Vault export (Option B) behind a
/// fresh biometric/password re-authentication gate.
class GuidedWalletBackupScreen extends StatefulWidget {
  /// Creates a [GuidedWalletBackupScreen].
  const GuidedWalletBackupScreen({
    this._backupStatusCubit,
    this._backupStore,
    this._walletFile,
    this._walletPathProvider,
    this._mobileAuthService,
    this._decryptWalletFile,
    this._securityHooks,
    this._confirmSeedBuilder,
    this._exportVaultBuilder,
    this._spotCheckIndexes,
    this._authenticateAndLoadMnemonic,
    this._initialStage = GuidedWalletBackupInitialStage.choice,
    super.key,
  });

  final WalletBackupStatusCubit? _backupStatusCubit;
  final WalletBackupStore? _backupStore;
  final WalletFile? _walletFile;
  final String? Function()? _walletPathProvider;
  final MobileAuthService? _mobileAuthService;
  final WalletBackupDecryptor? _decryptWalletFile;
  final WalletBackupSecurityHooks? _securityHooks;
  final SeedSpotCheckQuizBuilder? _confirmSeedBuilder;
  final ExportSeedVaultBuilder? _exportVaultBuilder;
  final List<int>? _spotCheckIndexes;
  final Future<String?> Function(BuildContext context)?
  _authenticateAndLoadMnemonic;
  final GuidedWalletBackupInitialStage _initialStage;

  @override
  State<GuidedWalletBackupScreen> createState() =>
      _GuidedWalletBackupScreenState();
}

enum _BackupStage { choice, reminder, reveal, verify, success }

class _GuidedWalletBackupScreenState extends State<GuidedWalletBackupScreen>
    with WidgetsBindingObserver {
  static const List<String> _kMaskedPlaceholders = <String>[
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
    '•••••',
  ];

  late _BackupStage _stage = switch (widget._initialStage) {
    GuidedWalletBackupInitialStage.choice => _BackupStage.choice,
    GuidedWalletBackupInitialStage.reminder => _BackupStage.reminder,
    GuidedWalletBackupInitialStage.reveal => _BackupStage.reveal,
  };

  late final WalletBackupSecurityHooks _securityHooks =
      widget._securityHooks ?? const WalletBackupSecurityHooks();

  List<String>? _revealedSeedWords;
  bool _isAuthenticating = false;
  bool _clearedByLifecycle = false;
  bool _screenshotWarningVisible = false;
  bool _captureProtectionActive = false;
  int _lifecycleGeneration = 0;
  StreamSubscription<void>? _screenshotSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _wipeRevealedSeedWordsSync();
    unawaited(_screenshotSubscription?.cancel());
    if (_captureProtectionActive) {
      _captureProtectionActive = false;
      unawaited(_securityHooks.setSecureCaptureProtection(enabled: false));
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _lifecycleGeneration += 1;
      _clearSensitiveRevealOnLifecycle();
    }
  }

  void _wipeRevealedSeedWordsSync() {
    final List<String>? words = _revealedSeedWords;
    if (words != null) {
      for (int i = 0; i < words.length; i++) {
        words[i] = '';
      }
      _revealedSeedWords = null;
    }
  }

  void _clearSensitiveRevealOnLifecycle() {
    final bool hadSeed = _revealedSeedWords != null;
    if (!hadSeed && !_captureProtectionActive) {
      return;
    }
    _wipeRevealedSeedWordsSync();
    _disableProtectionAndListeners();
    if (!mounted) {
      return;
    }
    setState(() {
      _clearedByLifecycle = hadSeed;
      _screenshotWarningVisible = false;
      if (_stage == _BackupStage.verify) {
        _stage = _BackupStage.reveal;
      }
    });
  }

  Future<void> _enableProtectionAndListeners(int generation) async {
    if (!_captureProtectionActive) {
      _captureProtectionActive = true;
      await _securityHooks.setSecureCaptureProtection(enabled: true);
    }
    if (!mounted || _lifecycleGeneration != generation) {
      return;
    }
    final StreamSubscription<void>? existingSub = _screenshotSubscription;
    _screenshotSubscription = null;
    if (existingSub != null) {
      unawaited(existingSub.cancel());
    }
    _screenshotSubscription = _securityHooks.onScreenshotDetected.listen((_) {
      if (!mounted || _revealedSeedWords == null) {
        return;
      }
      unawaited(HapticFeedback.heavyImpact());
      setState(() => _screenshotWarningVisible = true);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(context.l10n.screenshotDetectedDeleteImmediately),
        ),
      );
    });
  }

  void _disableProtectionAndListeners() {
    final StreamSubscription<void>? sub = _screenshotSubscription;
    _screenshotSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (_captureProtectionActive) {
      _captureProtectionActive = false;
      unawaited(_securityHooks.setSecureCaptureProtection(enabled: false));
    }
  }

  Future<String?> _runFreshReauth(BuildContext context) {
    final Future<String?> Function(BuildContext)? override =
        widget._authenticateAndLoadMnemonic;
    if (override != null) {
      return override(context);
    }
    return authenticateAndLoadBackupMnemonic(
      context: context,
      walletFile: widget._walletFile,
      walletPathProvider: widget._walletPathProvider,
      mobileAuthService: widget._mobileAuthService,
      decryptWalletFile: widget._decryptWalletFile,
    );
  }

  Future<void> _authenticateAndRevealPhrase(BuildContext context) async {
    if (_isAuthenticating) {
      return;
    }
    setState(() => _isAuthenticating = true);
    try {
      final String? mnemonic = await _runFreshReauth(context);
      if (!mounted) {
        return;
      }
      if (mnemonic == null || mnemonic.trim().isEmpty) {
        setState(() => _isAuthenticating = false);
        return;
      }
      final List<String> words = mnemonic
          .trim()
          .split(RegExp(r'\s+'))
          .where((String w) => w.isNotEmpty)
          .toList(growable: false);
      if (words.isEmpty) {
        setState(() => _isAuthenticating = false);
        return;
      }
      // Capture generation after fresh re-auth completes so Face ID's own
      // system sheet inactive transition does not abort reveal, while any
      // subsequent backgrounding during capture-protection setup does.
      final int generation = _lifecycleGeneration;
      await _enableProtectionAndListeners(generation);
      if (!mounted || _lifecycleGeneration != generation) {
        _wipeRevealedSeedWordsSync();
        _disableProtectionAndListeners();
        if (mounted) {
          setState(() {
            _isAuthenticating = false;
            _clearedByLifecycle = true;
            _screenshotWarningVisible = false;
            _stage = _BackupStage.reveal;
          });
        }
        return;
      }
      setState(() {
        _isAuthenticating = false;
        _clearedByLifecycle = false;
        _screenshotWarningVisible = false;
        _revealedSeedWords = List<String>.of(words);
        _stage = _BackupStage.reveal;
      });
    } on Object {
      if (mounted) {
        setState(() => _isAuthenticating = false);
      }
    }
  }

  Future<void> _authenticateAndExportSeedVault(BuildContext context) async {
    if (_isAuthenticating) {
      return;
    }
    setState(() => _isAuthenticating = true);
    try {
      final String? mnemonic = await _runFreshReauth(context);
      if (!mounted || !context.mounted) {
        return;
      }
      setState(() => _isAuthenticating = false);
      if (mnemonic == null || mnemonic.trim().isEmpty) {
        return;
      }
      final ExportSeedVaultBuilder? customBuilder = widget._exportVaultBuilder;
      final Widget target = customBuilder != null
          ? customBuilder(context, mnemonic, _onBackupCompleted)
          : ExportWalletInfoScreen(
              mnemonic,
              backupWalletFlow: true,
              onExportSuccess: _onBackupCompleted,
            );
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute<void>(builder: (_) => target));
    } on Object {
      if (mounted) {
        setState(() => _isAuthenticating = false);
      }
    }
  }

  Future<void> _onBackupCompleted() async {
    final WalletBackupStatusCubit? cubit =
        widget._backupStatusCubit ??
        (mounted ? _tryReadBackupStatusCubit(context) : null);
    _wipeRevealedSeedWordsSync();
    _disableProtectionAndListeners();
    if (cubit != null) {
      await cubit.markBackedUp();
    } else {
      await (widget._backupStore ?? WalletBackupStore()).markBackedUp();
    }
    unawaited(HapticFeedback.mediumImpact());
    if (mounted) {
      setState(() {
        _screenshotWarningVisible = false;
        _clearedByLifecycle = false;
        _stage = _BackupStage.success;
      });
    }
  }

  bool _resolveIsBackedUp(BuildContext context) {
    final WalletBackupStatusCubit? cubit =
        widget._backupStatusCubit ?? _tryReadBackupStatusCubit(context);
    if (cubit != null) {
      return cubit.state.isBackedUp;
    }
    return (widget._backupStore ?? WalletBackupStore()).read()?.isBackedUp ??
        true;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    if (_stage == _BackupStage.verify &&
        _revealedSeedWords != null &&
        widget._confirmSeedBuilder != null) {
      return widget._confirmSeedBuilder!(
        context,
        List<String>.unmodifiable(_revealedSeedWords!),
        () => unawaited(_onBackupCompleted()),
      );
    }

    return Scaffold(
      backgroundColor: tokens.shellBackground,
      appBar: AppBar(
        backgroundColor: tokens.shellBackground,
        elevation: 0,
        automaticallyImplyLeading: _stage != _BackupStage.success,
        title: Text(
          _stageTitle(context),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: switch (_stage) {
                _BackupStage.choice => _buildChoiceStep(context, tokens),
                _BackupStage.reminder => _buildReminderStep(context, tokens),
                _BackupStage.reveal => _buildRevealStep(context, tokens),
                _BackupStage.verify => _buildVerifyStep(context, tokens),
                _BackupStage.success => _buildSuccessStep(context, tokens),
              },
            ),
          ),
        ),
      ),
    );
  }

  String _stageTitle(BuildContext context) => switch (_stage) {
    _BackupStage.choice => context.l10n.backUpYourWallet,
    _BackupStage.reminder => context.l10n.backUpRecoveryPhrase,
    _BackupStage.reveal => context.l10n.recoveryPhrase,
    _BackupStage.verify => context.l10n.verifyRecoveryPhrase,
    _BackupStage.success => context.l10n.walletBackedUp,
  };

  Widget _buildChoiceStep(BuildContext context, SyriusThemeTokens tokens) {
    final bool isBackedUp = _resolveIsBackedUp(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                context.l10n.chooseHowToBackUp,
                style: TextStyle(
                  fontSize: 13.5,
                  color: tokens.textSecondary,
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(width: 10),
            SyriusStatusBadge(
              key: const Key('guided_backup_status_badge'),
              label: isBackedUp
                  ? context.l10n.backedUp
                  : context.l10n.notBackedUp,
              tone: isBackedUp
                  ? SyriusBadgeTone.success
                  : SyriusBadgeTone.warning,
              icon: isBackedUp
                  ? Icons.check_circle_outline_rounded
                  : Icons.warning_amber_rounded,
            ),
          ],
        ),
        const SizedBox(height: 18),
        _buildOptionCard(
          tokens,
          key: const Key('guided_backup_option_phrase'),
          icon: Icons.edit_note_rounded,
          accent: tokens.znnGreen,
          title: context.l10n.writeDownRecoveryPhrase,
          subtitle: context.l10n.writeWordsOnPaperAndVerify,
          onTap: _isAuthenticating
              ? null
              : () => setState(() => _stage = _BackupStage.reminder),
        ),
        const SizedBox(height: 12),
        _buildOptionCard(
          tokens,
          key: const Key('guided_backup_option_vault'),
          icon: Icons.upload_file_rounded,
          accent: tokens.qsrBlue,
          title: context.l10n.exportEncryptedSeedVault,
          subtitle: context.l10n.createPasswordEncryptedBackupFile,
          onTap: _isAuthenticating
              ? null
              : () => unawaited(_authenticateAndExportSeedVault(context)),
        ),
      ],
    );
  }

  Widget _buildOptionCard(
    SyriusThemeTokens tokens, {
    required Key key,
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
  }) {
    return SyriusCard(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: accent.withValues(alpha: 0.4)),
                  ),
                  child: Icon(icon, size: 20, color: accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReminderStep(BuildContext context, SyriusThemeTokens tokens) {
    return SyriusCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.beforeYouRevealRecoveryPhrase,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          _buildSecurityPoint(
            tokens,
            icon: Icons.edit_outlined,
            text: context.l10n.writeDownOnPaperStoreOffline,
          ),
          const SizedBox(height: 12),
          _buildSecurityPoint(
            tokens,
            icon: Icons.no_photography_outlined,
            text: context.l10n.neverShareOrScreenshotRecoveryPhrase,
          ),
          const SizedBox(height: 12),
          _buildSecurityPoint(
            tokens,
            icon: Icons.shield_outlined,
            text: context.l10n.anyoneWithRecoveryPhraseControlsFunds,
          ),
          const SizedBox(height: 22),
          SyriusGradientButton(
            key: const Key('guided_backup_reveal_cta'),
            label: context.l10n.revealRecoveryPhrase,
            icon: Icons.visibility_outlined,
            height: 46,
            expanded: true,
            isLoading: _isAuthenticating,
            onPressed: _isAuthenticating
                ? null
                : () => unawaited(_authenticateAndRevealPhrase(context)),
          ),
          const SizedBox(height: 10),
          Center(
            child: SyriusGhostButton(
              label: context.l10n.back,
              onPressed: _isAuthenticating
                  ? null
                  : () => setState(() => _stage = _BackupStage.choice),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityPoint(
    SyriusThemeTokens tokens, {
    required IconData icon,
    required String text,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 18, color: tokens.znnGreen),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              color: tokens.textSecondary,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRevealStep(BuildContext context, SyriusThemeTokens tokens) {
    final List<String>? words = _revealedSeedWords;
    final bool isRevealed = words != null && words.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_screenshotWarningVisible) ...<Widget>[
          _buildWarningBanner(
            tokens,
            key: const Key('guided_backup_screenshot_warning'),
            message: context.l10n.screenshotDetectedDeleteImmediately,
            isError: true,
          ),
          const SizedBox(height: 12),
        ],
        if (_clearedByLifecycle && !isRevealed) ...<Widget>[
          _buildWarningBanner(
            tokens,
            key: const Key('guided_backup_lifecycle_cleared_notice'),
            message: context.l10n.recoveryPhraseHiddenForSecurity,
            isError: false,
          ),
          const SizedBox(height: 12),
        ],
        SyriusCard(
          padding: const EdgeInsets.all(14),
          child: CompactSeedWordsGrid(
            key: const Key('guided_backup_seed_words_grid'),
            seedWords: isRevealed ? words : _kMaskedPlaceholders,
          ),
        ),
        const SizedBox(height: 18),
        if (isRevealed)
          SyriusGradientButton(
            key: const Key('guided_backup_written_down_button'),
            label: context.l10n.iHaveWrittenItDown,
            icon: Icons.check_rounded,
            height: 46,
            expanded: true,
            onPressed: () => setState(() => _stage = _BackupStage.verify),
          )
        else
          SyriusGradientButton(
            key: const Key('guided_backup_reauth_button'),
            label: context.l10n.revealRecoveryPhrase,
            icon: Icons.lock_open_rounded,
            height: 46,
            expanded: true,
            isLoading: _isAuthenticating,
            onPressed: _isAuthenticating
                ? null
                : () => unawaited(_authenticateAndRevealPhrase(context)),
          ),
        const SizedBox(height: 10),
        Center(
          child: SyriusGhostButton(
            label: context.l10n.back,
            onPressed: () {
              _wipeRevealedSeedWordsSync();
              _disableProtectionAndListeners();
              setState(() {
                _clearedByLifecycle = false;
                _screenshotWarningVisible = false;
                _stage = _BackupStage.reminder;
              });
            },
          ),
        ),
      ],
    );
  }

  Widget _buildVerifyStep(BuildContext context, SyriusThemeTokens tokens) {
    final List<String>? words = _revealedSeedWords;
    if (words == null || words.isEmpty) {
      return _buildRevealStep(context, tokens);
    }
    return _DeferredSeedSpotCheckView(
      seedWords: words,
      randomIndexes: widget._spotCheckIndexes,
      onVerified: () => unawaited(_onBackupCompleted()),
      onBack: () => setState(() => _stage = _BackupStage.reveal),
    );
  }

  Widget _buildSuccessStep(BuildContext context, SyriusThemeTokens tokens) {
    return SyriusCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: tokens.successSurface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.check_circle_rounded,
                size: 32,
                color: tokens.successForeground,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.walletBackedUp,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.recoveryPhraseVerifiedStoreOffline,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: tokens.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 22),
          SyriusGradientButton(
            key: const Key('guided_backup_done_button'),
            label: context.l10n.done,
            height: 46,
            expanded: true,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }

  Widget _buildWarningBanner(
    SyriusThemeTokens tokens, {
    required Key key,
    required String message,
    required bool isError,
  }) {
    final Color bg = isError ? tokens.errorSurface : tokens.warningSurface;
    final Color border = isError ? tokens.errorBorder : tokens.warningBorder;
    final Color fg = isError ? tokens.error : tokens.warning;
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            isError ? Icons.warning_rounded : Icons.visibility_off_outlined,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, color: fg, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeferredSeedSpotCheckView extends StatefulWidget {
  const _DeferredSeedSpotCheckView({
    required this._seedWords,
    required this._onVerified,
    required this._onBack,
    this._randomIndexes,
  });

  final List<String> _seedWords;
  final VoidCallback _onVerified;
  final VoidCallback _onBack;
  final List<int>? _randomIndexes;

  @override
  State<_DeferredSeedSpotCheckView> createState() =>
      _DeferredSeedSpotCheckViewState();
}

class _DeferredSeedSpotCheckViewState
    extends State<_DeferredSeedSpotCheckView> {
  final List<int> _targetIndexes = <int>[];
  final Map<int, List<String>> _choicesByIndex = <int, List<String>>{};
  final Map<int, String> _selectedWords = <int, String>{};
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    final Random secureRandom = Random.secure();
    _initIndexes(secureRandom);
    _initChoices(secureRandom);
  }

  void _initIndexes(Random random) {
    final List<int>? injected = widget._randomIndexes;
    if (injected != null && injected.isNotEmpty) {
      for (final int idx in injected) {
        if (idx >= 0 &&
            idx < widget._seedWords.length &&
            !_targetIndexes.contains(idx)) {
          _targetIndexes.add(idx);
        }
      }
      if (_targetIndexes.isNotEmpty) {
        return;
      }
    }
    final int targetCount = min(3, widget._seedWords.length);
    while (_targetIndexes.length < targetCount) {
      final int pick = random.nextInt(widget._seedWords.length);
      if (!_targetIndexes.contains(pick)) {
        _targetIndexes.add(pick);
      }
    }
    _targetIndexes.sort();
  }

  void _initChoices(Random random) {
    for (final int idx in _targetIndexes) {
      final String correct = widget._seedWords[idx];
      final Set<String> options = <String>{correct};
      final List<String> pool = List<String>.of(widget._seedWords)
        ..shuffle(random);
      for (final String word in pool) {
        if (options.length >= 4) {
          break;
        }
        options.add(word);
      }
      final List<String> shuffled = options.toList()..shuffle(random);
      _choicesByIndex[idx] = shuffled;
    }
  }

  void _verifySelection() {
    for (final int idx in _targetIndexes) {
      if (_selectedWords[idx] != widget._seedWords[idx]) {
        unawaited(HapticFeedback.heavyImpact());
        setState(() {
          _hasError = true;
          _selectedWords.clear();
        });
        return;
      }
    }
    widget._onVerified();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool allSelected = _selectedWords.length == _targetIndexes.length;

    return SyriusCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.selectMatchingWordsToConfirm,
            style: TextStyle(
              fontSize: 13,
              color: tokens.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          for (int i = 0; i < _targetIndexes.length; i++) ...<Widget>[
            if (i > 0) Divider(height: 1, color: tokens.border),
            _buildQuizRow(context, tokens, _targetIndexes[i]),
          ],
          const SizedBox(height: 16),
          Text(
            _hasError
                ? context.l10n.selectedWordsDidNotMatch
                : context.l10n.wordsConfirmedCount(
                    _selectedWords.length,
                    _targetIndexes.length,
                  ),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: _hasError ? tokens.error : tokens.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          SyriusGradientButton(
            key: const Key('guided_backup_verify_button'),
            label: context.l10n.verify,
            height: 46,
            expanded: true,
            onPressed: allSelected ? _verifySelection : null,
          ),
          const SizedBox(height: 10),
          Center(
            child: SyriusGhostButton(
              label: context.l10n.back,
              onPressed: widget._onBack,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuizRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    int wordIndex,
  ) {
    final String? chosen = _selectedWords[wordIndex];
    final List<String> options = _choicesByIndex[wordIndex] ?? const <String>[];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            context.l10n.wordNumber(wordIndex + 1),
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: options
                .map((String word) {
                  final bool selected = chosen == word;
                  return InkWell(
                    key: Key('guided_backup_quiz_${wordIndex}_$word'),
                    borderRadius: BorderRadius.circular(999),
                    onTap: () {
                      setState(() {
                        _hasError = false;
                        _selectedWords[wordIndex] = word;
                      });
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? tokens.surfaceElevated
                            : tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: selected ? tokens.znnGreen : tokens.border,
                        ),
                      ),
                      child: Text(
                        word,
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: selected
                              ? tokens.textPrimary
                              : tokens.textSecondary,
                        ),
                      ),
                    ),
                  );
                })
                .toList(growable: false),
          ),
        ],
      ),
    );
  }
}
