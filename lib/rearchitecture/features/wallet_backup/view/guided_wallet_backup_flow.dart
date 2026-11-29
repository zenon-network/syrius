import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/export_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/view/new_wallet/new_wallet_confirm_seed_screen.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/cubit/wallet_backup_status_cubit.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/data/wallet_backup_store.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/view/wallet_backup_reauth.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

/// Injectable native capture-protection and screenshot-warning seam for
/// [GuidedWalletBackupScreen].
///
/// By default, [WalletBackupSecurityHooks.fromPrivacyService] delegates to
/// [resolveMobilePrivacyScreenService] so mobile devices automatically get iOS
/// secure capture blanking + screenshot warnings and Android `FLAG_SECURE`
/// while preserving direct constructor injection for unit/widget tests.
class WalletBackupSecurityHooks {
  /// Creates [WalletBackupSecurityHooks].
  const WalletBackupSecurityHooks({
    this._setSecureCaptureProtection,
    this._onScreenshotDetected,
  });

  /// Creates [WalletBackupSecurityHooks] wired to [privacyService] (or
  /// [resolveMobilePrivacyScreenService] when omitted).
  factory WalletBackupSecurityHooks.fromPrivacyService([
    MobilePrivacyScreenService? privacyService,
  ]) {
    final MobilePrivacyScreenService resolved =
        privacyService ?? resolveMobilePrivacyScreenService();
    return WalletBackupSecurityHooks(
      setSecureCaptureProtection: _wrapSecureCaptureProtectionCallback(
        resolved.setSecureCaptureProtection,
      ),
      onScreenshotDetected: resolved.onScreenshotDetected,
    );
  }

  static Future<bool> Function({required bool enabled})
  _wrapSecureCaptureProtectionCallback(
    FutureOr<Object?> Function({required bool enabled}) callback,
  ) {
    return ({required bool enabled}) async {
      final Object? result = await callback(enabled: enabled);
      if (result is bool) {
        return result;
      }
      return true;
    };
  }

  final FutureOr<bool> Function({required bool enabled})?
  _setSecureCaptureProtection;
  final Stream<void>? _onScreenshotDetected;

  /// Enables or disables native capture protection while seed words are shown.
  ///
  /// Returns `true` when protection succeeded (or when no native hook is
  /// configured / a `MissingPluginException` occurs in unit tests), and `false`
  /// when enabling protection explicitly fails so callers abort plaintext
  /// reveal rather than displaying unprotected seed words.
  Future<bool> setSecureCaptureProtection({required bool enabled}) async {
    final FutureOr<bool> Function({required bool enabled})? callback =
        _setSecureCaptureProtection;
    if (callback == null) {
      return true;
    }
    try {
      return await callback(enabled: enabled);
    } on MissingPluginException {
      // Expected in unit/widget tests without a native mobile channel handler.
      return true;
    } on Object {
      // Enabling protection fails closed; teardown remains best-effort.
      return !enabled;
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
  bool? allowBiometrics,
  GuidedWalletBackupInitialStage initialStage =
      GuidedWalletBackupInitialStage.choice,
}) async {
  final WalletBackupStatusCubit? resolvedCubit =
      backupStatusCubit ?? _tryReadBackupStatusCubit(context);
  final WalletBackupSecurityHooks resolvedSecurityHooks =
      securityHooks ?? WalletBackupSecurityHooks.fromPrivacyService();
  final bool? completed = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => GuidedWalletBackupScreen(
        backupStatusCubit: resolvedCubit,
        backupStore: backupStore,
        walletFile: walletFile,
        walletPathProvider: walletPathProvider,
        mobileAuthService: mobileAuthService,
        decryptWalletFile: decryptWalletFile,
        securityHooks: resolvedSecurityHooks,
        confirmSeedBuilder: confirmSeedBuilder,
        exportVaultBuilder: exportVaultBuilder,
        allowBiometrics: allowBiometrics,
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
    this._allowBiometrics,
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
  final bool? _allowBiometrics;
  final GuidedWalletBackupInitialStage _initialStage;

  @override
  State<GuidedWalletBackupScreen> createState() =>
      _GuidedWalletBackupScreenState();
}

enum _BackupStage { choice, reminder, reveal, verify, success }

enum _CompletedBackupMethod { recoveryPhrase, seedVault }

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
      widget._securityHooks ?? WalletBackupSecurityHooks.fromPrivacyService();

  static const Duration _kBiometricResumeGracePeriod = Duration(
    milliseconds: 600,
  );

  List<String>? _revealedSeedWords;
  bool _isAuthenticating = false;
  bool _isSavingBackupStatus = false;
  bool _backgroundedDuringReauth = false;
  bool _clearedByLifecycle = false;
  bool _screenshotWarningVisible = false;
  bool _captureProtectionActive = false;
  String? _revealError;
  String? _saveStatusError;
  _CompletedBackupMethod _completedMethod =
      _CompletedBackupMethod.recoveryPhrase;
  _CompletedBackupMethod? _pendingSaveFailureMethod;
  int _lifecycleGeneration = 0;
  int _revealRequestGeneration = 0;
  Completer<bool>? _resumeWaiter;
  Timer? _resumeWaitTimer;
  StreamSubscription<void>? _screenshotSubscription;

  static bool _isBackgroundedState(AppLifecycleState? state) {
    return state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revealRequestGeneration += 1;
    _lifecycleGeneration += 1;
    _completeResumeWaiter(resumed: false);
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
    if (state == AppLifecycleState.resumed) {
      _completeResumeWaiter(resumed: true);
      return;
    }
    if (_isBackgroundedState(state)) {
      if (_isAuthenticating) {
        _backgroundedDuringReauth = true;
      }
      _completeResumeWaiter(resumed: false);
    }
    if (state == AppLifecycleState.inactive || _isBackgroundedState(state)) {
      _lifecycleGeneration += 1;
      _clearSensitiveRevealOnLifecycle();
    }
  }

  void _completeResumeWaiter({required bool resumed}) {
    _resumeWaitTimer?.cancel();
    _resumeWaitTimer = null;
    final Completer<bool>? waiter = _resumeWaiter;
    _resumeWaiter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(resumed);
    }
  }

  Future<bool> _waitForResumeAfterInactive() {
    final AppLifecycleState? currentState =
        WidgetsBinding.instance.lifecycleState;
    if (currentState == AppLifecycleState.resumed) {
      return Future<bool>.value(true);
    }
    if (_isBackgroundedState(currentState) || _backgroundedDuringReauth) {
      return Future<bool>.value(false);
    }
    _completeResumeWaiter(resumed: false);
    final Completer<bool> completer = Completer<bool>();
    _resumeWaiter = completer;
    _resumeWaitTimer = Timer(_kBiometricResumeGracePeriod, () {
      _completeResumeWaiter(
        resumed:
            mounted &&
            !_backgroundedDuringReauth &&
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      );
    });
    return completer.future;
  }

  void _abortRevealDueToLifecycle() {
    _completeResumeWaiter(resumed: false);
    _wipeRevealedSeedWordsSync();
    _disableProtectionAndListeners();
    if (!mounted) {
      return;
    }
    setState(() {
      _isAuthenticating = false;
      _clearedByLifecycle = true;
      _screenshotWarningVisible = false;
      _stage = _BackupStage.reveal;
    });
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

  void _cancelPendingReveal() {
    _revealRequestGeneration += 1;
    _lifecycleGeneration += 1;
    _completeResumeWaiter(resumed: false);
    _wipeRevealedSeedWordsSync();
    _disableProtectionAndListeners();
    _isAuthenticating = false;
  }

  Future<bool> _enableProtectionAndListeners(int generation) async {
    if (!_captureProtectionActive) {
      final bool enabled = await _securityHooks.setSecureCaptureProtection(
        enabled: true,
      );
      if (!enabled) {
        return false;
      }
      _captureProtectionActive = true;
    }
    if (!mounted || _lifecycleGeneration != generation) {
      _disableProtectionAndListeners();
      return false;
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
    return true;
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

  bool _resolveAllowBiometrics(BuildContext context) {
    return widget._allowBiometrics ?? !_resolveIsBackedUp(context);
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
      allowBiometrics: _resolveAllowBiometrics(context),
    );
  }

  Future<void> _authenticateAndRevealPhrase(BuildContext context) async {
    if (_isAuthenticating) {
      return;
    }
    final int revealRequest = ++_revealRequestGeneration;
    _backgroundedDuringReauth = _isBackgroundedState(
      WidgetsBinding.instance.lifecycleState,
    );
    setState(() {
      _isAuthenticating = true;
      _revealError = null;
      _saveStatusError = null;
      _pendingSaveFailureMethod = null;
    });
    try {
      final String? mnemonic = await _runFreshReauth(context);
      if (!mounted || _revealRequestGeneration != revealRequest) {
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
      final AppLifecycleState? lifecycleState =
          WidgetsBinding.instance.lifecycleState;
      if (_backgroundedDuringReauth || _isBackgroundedState(lifecycleState)) {
        _abortRevealDueToLifecycle();
        return;
      }
      if (lifecycleState == AppLifecycleState.inactive) {
        final bool resumed = await _waitForResumeAfterInactive();
        if (!mounted || _revealRequestGeneration != revealRequest) {
          return;
        }
        if (!resumed ||
            _backgroundedDuringReauth ||
            _isBackgroundedState(WidgetsBinding.instance.lifecycleState) ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.inactive) {
          _abortRevealDueToLifecycle();
          return;
        }
      }
      // Capture generation after fresh re-auth completes and foreground state
      // is confirmed so any subsequent backgrounding during capture-protection
      // setup aborts reveal without displaying plaintext.
      final int generation = _lifecycleGeneration;
      final bool protectionEnabled = await _enableProtectionAndListeners(
        generation,
      );
      if (!mounted || _revealRequestGeneration != revealRequest) {
        _disableProtectionAndListeners();
        return;
      }
      if (_lifecycleGeneration != generation ||
          _backgroundedDuringReauth ||
          _isBackgroundedState(WidgetsBinding.instance.lifecycleState) ||
          WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.inactive) {
        _abortRevealDueToLifecycle();
        return;
      }
      if (!protectionEnabled) {
        _wipeRevealedSeedWordsSync();
        _disableProtectionAndListeners();
        unawaited(HapticFeedback.heavyImpact());
        setState(() {
          _isAuthenticating = false;
          _clearedByLifecycle = false;
          _screenshotWarningVisible = false;
          _revealError = context.l10n.couldNotEnableScreenProtection;
          _stage = _BackupStage.reveal;
        });
        return;
      }
      setState(() {
        _isAuthenticating = false;
        _clearedByLifecycle = false;
        _screenshotWarningVisible = false;
        _revealError = null;
        _revealedSeedWords = List<String>.of(words);
        _stage = _BackupStage.reveal;
      });
    } on Object {
      if (mounted && _revealRequestGeneration == revealRequest) {
        setState(() => _isAuthenticating = false);
      }
    }
  }

  Future<void> _authenticateAndExportSeedVault(BuildContext context) async {
    if (_isAuthenticating) {
      return;
    }
    setState(() {
      _isAuthenticating = true;
      _saveStatusError = null;
      _pendingSaveFailureMethod = null;
    });
    try {
      final String? mnemonic = await _runFreshReauth(context);
      if (!mounted || !context.mounted) {
        return;
      }
      setState(() => _isAuthenticating = false);
      if (mnemonic == null || mnemonic.trim().isEmpty) {
        return;
      }
      Future<void> onVaultExported() =>
          _onBackupCompleted(method: _CompletedBackupMethod.seedVault);
      final ExportSeedVaultBuilder? customBuilder = widget._exportVaultBuilder;
      final Widget target = customBuilder != null
          ? customBuilder(context, mnemonic, onVaultExported)
          : ExportWalletInfoScreen(
              mnemonic,
              backupWalletFlow: true,
              onExportSuccess: onVaultExported,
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

  Future<void> _onBackupCompleted({
    required _CompletedBackupMethod method,
    bool triggerHaptic = true,
  }) async {
    final WalletBackupStatusCubit? cubit =
        widget._backupStatusCubit ??
        (mounted ? _tryReadBackupStatusCubit(context) : null);
    _wipeRevealedSeedWordsSync();
    _disableProtectionAndListeners();
    if (mounted) {
      setState(() {
        _isSavingBackupStatus = true;
        _saveStatusError = null;
      });
    }
    try {
      if (cubit != null) {
        await cubit.markBackedUp();
      } else {
        await (widget._backupStore ?? WalletBackupStore()).markBackedUp();
      }
    } on Object catch (error, stackTrace) {
      Logger('GuidedWalletBackupScreen').log(
        Level.WARNING,
        'Failed to persist wallet backup status',
        error,
        stackTrace,
      );
      if (triggerHaptic) {
        unawaited(HapticFeedback.heavyImpact());
      }
      if (mounted) {
        final String message = context.l10n.couldNotSaveBackupStatus;
        setState(() {
          _isSavingBackupStatus = false;
          _pendingSaveFailureMethod = method;
          _saveStatusError = message;
          _screenshotWarningVisible = false;
          _clearedByLifecycle = false;
          if (_stage == _BackupStage.verify) {
            _stage = _BackupStage.reveal;
          }
        });
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(message)));
      }
      return;
    }
    if (triggerHaptic) {
      unawaited(HapticFeedback.mediumImpact());
    }
    if (mounted) {
      setState(() {
        _isSavingBackupStatus = false;
        _completedMethod = method;
        _pendingSaveFailureMethod = null;
        _saveStatusError = null;
        _screenshotWarningVisible = false;
        _clearedByLifecycle = false;
        _stage = _BackupStage.success;
      });
    }
  }

  Future<void> _retrySaveBackupStatus() async {
    final _CompletedBackupMethod? method = _pendingSaveFailureMethod;
    if (_isSavingBackupStatus || method == null) {
      return;
    }
    await _onBackupCompleted(method: method);
  }

  bool _resolveIsBackedUp(BuildContext context) {
    final WalletBackupStatusCubit? cubit =
        widget._backupStatusCubit ?? _tryReadBackupStatusCubit(context);
    if (cubit != null) {
      return cubit.state.isBackedUp;
    }
    return (widget._backupStore ?? WalletBackupStore()).isBackedUpSync();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    if (_stage == _BackupStage.verify &&
        _revealedSeedWords != null &&
        _revealedSeedWords!.isNotEmpty) {
      final List<String> words = List<String>.unmodifiable(_revealedSeedWords!);
      final SeedSpotCheckQuizBuilder? customBuilder =
          widget._confirmSeedBuilder;
      final Widget verifyScreen = customBuilder != null
          ? customBuilder(
              context,
              words,
              () => unawaited(
                _onBackupCompleted(
                  method: _CompletedBackupMethod.recoveryPhrase,
                ),
              ),
            )
          : NewWalletConfirmSeedScreen(
              words,
              randomIndexes: widget._spotCheckIndexes,
              onVerified: () => unawaited(
                _onBackupCompleted(
                  method: _CompletedBackupMethod.recoveryPhrase,
                  triggerHaptic: !platformCapabilities.isMobile,
                ),
              ),
              onBack: () => setState(() => _stage = _BackupStage.reveal),
            );
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (bool didPop, Object? _) {
          if (!didPop && mounted) {
            setState(() => _stage = _BackupStage.reveal);
          }
        },
        child: verifyScreen,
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
                _BackupStage.reveal ||
                _BackupStage.verify => _buildRevealStep(context, tokens),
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
        if (_saveStatusError != null) ...<Widget>[
          _buildSaveStatusErrorBanner(context, tokens),
          const SizedBox(height: 12),
        ],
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
        if (_saveStatusError != null) ...<Widget>[
          _buildSaveStatusErrorBanner(context, tokens),
          const SizedBox(height: 12),
        ],
        if (_revealError != null && !isRevealed) ...<Widget>[
          _buildWarningBanner(
            tokens,
            key: const Key('guided_backup_reveal_error_banner'),
            message: _revealError!,
            isError: true,
          ),
          const SizedBox(height: 12),
        ],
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
            key: const Key('guided_backup_reveal_back_button'),
            label: context.l10n.back,
            onPressed: () {
              _cancelPendingReveal();
              setState(() {
                _clearedByLifecycle = false;
                _screenshotWarningVisible = false;
                _revealError = null;
                _stage = _BackupStage.reminder;
              });
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSaveStatusErrorBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      key: const Key('guided_backup_save_error_banner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.errorSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.errorBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.error_outline_rounded, size: 18, color: tokens.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _saveStatusError!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: tokens.error,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          if (_pendingSaveFailureMethod != null) ...<Widget>[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: SyriusPillButton(
                key: const Key('guided_backup_save_retry_button'),
                label: context.l10n.retry,
                compact: true,
                isLoading: _isSavingBackupStatus,
                onPressed: _isSavingBackupStatus
                    ? null
                    : () => unawaited(_retrySaveBackupStatus()),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSuccessStep(BuildContext context, SyriusThemeTokens tokens) {
    final String summaryText = switch (_completedMethod) {
      _CompletedBackupMethod.recoveryPhrase =>
        context.l10n.recoveryPhraseVerifiedStoreOffline,
      _CompletedBackupMethod.seedVault =>
        context.l10n.seedVaultExportedStoreSafely,
    };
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
            summaryText,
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
