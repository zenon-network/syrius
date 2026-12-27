import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/dump_mnemonic/dump_mnemonic.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/wallet_backup.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Prompts for the wallet password (or mobile biometrics when allowed before
/// initial backup completion) and reveals the mnemonic phrase on screen with
/// capture blanking, screenshot alerts, and automatic clearing when the app
/// goes inactive.
class DumpMnemonicScreen extends StatelessWidget {
  /// Creates a [DumpMnemonicScreen].
  const DumpMnemonicScreen({
    super.key,
    this._bloc,
    this._privacyScreenService,
    this._mobileAuthService,
    this._capabilities,
    this._allowBiometrics,
    this._backupStore,
  });

  final DumpMnemonicBloc? _bloc;
  final MobilePrivacyScreenService? _privacyScreenService;
  final MobileAuthService? _mobileAuthService;
  final PlatformCapabilities? _capabilities;
  final bool? _allowBiometrics;
  final WalletBackupStore? _backupStore;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(
      privacyScreenService: _privacyScreenService,
      mobileAuthService: _mobileAuthService,
      capabilities: _capabilities,
      allowBiometrics: _allowBiometrics,
      backupStore: _backupStore,
    );
    final DumpMnemonicBloc? injected = _bloc;
    if (injected != null) {
      return BlocProvider<DumpMnemonicBloc>.value(value: injected, child: view);
    }

    return BlocProvider<DumpMnemonicBloc>(
      create: (_) => DumpMnemonicBloc(),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    this._privacyScreenService,
    this._mobileAuthService,
    this._capabilities,
    this._allowBiometrics,
    this._backupStore,
  });

  final MobilePrivacyScreenService? _privacyScreenService;
  final MobileAuthService? _mobileAuthService;
  final PlatformCapabilities? _capabilities;
  final bool? _allowBiometrics;
  final WalletBackupStore? _backupStore;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> with WidgetsBindingObserver {
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;

  late final PlatformCapabilities _caps =
      widget._capabilities ?? platformCapabilities;
  late final MobilePrivacyScreenService _privacyScreenService =
      widget._privacyScreenService ??
      resolveMobilePrivacyScreenService(capabilities: _caps);
  late final MobileAuthService _mobileAuthService =
      widget._mobileAuthService ??
      resolveMobileAuthService(capabilities: _caps);

  static const Duration _kBiometricResumeGracePeriod = Duration(
    milliseconds: 600,
  );

  bool _biometricEnabled = false;
  bool _biometricInProgress = false;
  bool _backgroundedDuringBiometric = false;
  String? _biometricNotice;
  bool _secureCaptureActive = false;
  bool _captureProtectionVerified = false;
  bool _screenshotWarningVisible = false;
  int _revealGeneration = 0;
  Completer<bool>? _resumeWaiter;
  Timer? _resumeWaitTimer;
  StreamSubscription<void>? _screenshotSubscription;

  static bool _isBackgroundedState(AppLifecycleState? state) {
    return state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
  }

  bool _isForegroundReadyForReveal(AppLifecycleState? state) {
    if (state == null || state == AppLifecycleState.resumed) {
      return true;
    }
    if (state == AppLifecycleState.inactive) {
      return !_caps.isMobile;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadBiometricAvailability());
    if (context.read<DumpMnemonicBloc>().state is DumpMnemonicUnlocked) {
      unawaited(_activateSeedRevealProtection(context));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _completeResumeWaiter(resumed: true);
      case AppLifecycleState.inactive:
        if (_caps.isMobile) {
          _clearRevealedSeedOnBackground(
            clearLoading: !_biometricInProgress,
          );
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        if (_biometricInProgress) {
          _backgroundedDuringBiometric = true;
        }
        _completeResumeWaiter(resumed: false);
        _clearRevealedSeedOnBackground();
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
    if (_isForegroundReadyForReveal(currentState)) {
      return Future<bool>.value(true);
    }
    if (_isBackgroundedState(currentState) || _backgroundedDuringBiometric) {
      return Future<bool>.value(false);
    }
    _completeResumeWaiter(resumed: false);
    final Completer<bool> completer = Completer<bool>();
    _resumeWaiter = completer;
    _resumeWaitTimer = Timer(_kBiometricResumeGracePeriod, () {
      _completeResumeWaiter(
        resumed:
            mounted &&
            !_backgroundedDuringBiometric &&
            _isForegroundReadyForReveal(
              WidgetsBinding.instance.lifecycleState,
            ),
      );
    });
    return completer.future;
  }

  Future<bool> _resolveAllowBiometrics() async {
    final bool? explicit = widget._allowBiometrics;
    if (explicit != null) {
      return explicit;
    }
    WalletBackupStatusCubit? cubit;
    try {
      cubit = context.read<WalletBackupStatusCubit>();
    } on Object {
      cubit = null;
    }
    if (cubit != null) {
      return !cubit.state.isBackedUp;
    }
    final WalletBackupStore store = widget._backupStore ?? WalletBackupStore();
    return !(await store.isWalletBackedUp());
  }

  Future<void> _loadBiometricAvailability() async {
    if (!_caps.isMobile) {
      return;
    }
    final bool allowBiometrics = await _resolveAllowBiometrics();
    if (!mounted) {
      return;
    }
    if (!allowBiometrics) {
      if (_biometricEnabled) {
        setState(() {
          _biometricEnabled = false;
        });
      }
      return;
    }
    final bool enabled = await _mobileAuthService.isBiometricUnlockEnabled();
    if (!mounted) {
      return;
    }
    setState(() {
      _biometricEnabled = enabled;
    });
  }

  void _clearRevealedSeedOnBackground({bool clearLoading = true}) {
    if (!mounted) {
      return;
    }
    final DumpMnemonicBloc bloc = context.read<DumpMnemonicBloc>();
    final DumpMnemonicState currentState = bloc.state;
    if (currentState is DumpMnemonicUnlocked ||
        (clearLoading && currentState is DumpMnemonicLoading)) {
      _revealGeneration += 1;
      _captureProtectionVerified = false;
      bloc.add(const DumpMnemonicCleared());
      _passwordController.clear();
      _disableSeedRevealProtection();
      if (_screenshotWarningVisible) {
        setState(() {
          _screenshotWarningVisible = false;
        });
      }
    }
  }

  Object? _activeSecureCaptureOwner;

  Future<void> _activateSeedRevealProtection(BuildContext context) async {
    final int generation = ++_revealGeneration;
    if (!_caps.isMobile) {
      if (mounted && !_captureProtectionVerified) {
        setState(() => _captureProtectionVerified = true);
      }
      _screenshotSubscription ??= _privacyScreenService.onScreenshotDetected
          .listen((_) => _handleScreenshotDetected());
      return;
    }

    final Object? previousOwner = _activeSecureCaptureOwner;
    final Object captureOwner = Object();
    _activeSecureCaptureOwner = captureOwner;
    _secureCaptureActive = true;
    final Future<bool> acquireFuture = _privacyScreenService
        .acquireSecureCaptureProtection(captureOwner);
    if (previousOwner != null) {
      unawaited(
        _privacyScreenService.releaseSecureCaptureProtection(previousOwner),
      );
    }
    final bool protected = await acquireFuture;
    if (!mounted ||
        generation != _revealGeneration ||
        !identical(_activeSecureCaptureOwner, captureOwner)) {
      if (identical(_activeSecureCaptureOwner, captureOwner)) {
        _activeSecureCaptureOwner = null;
        _secureCaptureActive = false;
      }
      if (protected) {
        unawaited(
          _privacyScreenService.releaseSecureCaptureProtection(captureOwner),
        );
      }
      return;
    }
    if (!protected ||
        !_isForegroundReadyForReveal(WidgetsBinding.instance.lifecycleState)) {
      _captureProtectionVerified = false;
      _disableSeedRevealProtection();
      if (context.mounted) {
        context.read<DumpMnemonicBloc>().add(const DumpMnemonicCleared());
      }
      _passwordController.clear();
      if (!protected && context.mounted) {
        unawaited(HapticFeedback.heavyImpact());
        setState(() {
          _biometricNotice = context.l10n.couldNotEnableScreenProtection;
        });
      }
      return;
    }

    _screenshotSubscription ??= _privacyScreenService.onScreenshotDetected
        .listen((_) => _handleScreenshotDetected());
    setState(() {
      _captureProtectionVerified = true;
    });
    unawaited(HapticFeedback.mediumImpact());
  }

  void _disableSeedRevealProtection() {
    _captureProtectionVerified = false;
    unawaited(_screenshotSubscription?.cancel());
    _screenshotSubscription = null;
    final Object? owner = _activeSecureCaptureOwner;
    _activeSecureCaptureOwner = null;
    if (_secureCaptureActive || owner != null) {
      _secureCaptureActive = false;
      if (owner != null) {
<<<<<<< HEAD
        unawaited(_privacyScreenService.releaseSecureCaptureProtection(owner));
=======
        unawaited(
          _privacyScreenService.releaseSecureCaptureProtection(owner),
        );
>>>>>>> 80b9d7beb (fix(mobile): address CodeRabbit review feedback on v1 parity and safety)
      }
    }
  }

  void _handleScreenshotDetected() {
    if (!mounted) {
      return;
    }
    if (context.read<DumpMnemonicBloc>().state is! DumpMnemonicUnlocked) {
      return;
    }
    if (_caps.isMobile) {
      unawaited(HapticFeedback.heavyImpact());
    }
    setState(() {
      _screenshotWarningVisible = true;
    });
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    if (messenger != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: context.syriusTheme.error,
            behavior: SnackBarBehavior.floating,
            content: Text(
              context.l10n.screenshotDetectedDeleteImmediately,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
    }
  }

  Future<void> _onBiometricUnlockPressed(
    BuildContext context,
    bool isLoading,
  ) async {
    if (_biometricInProgress || isLoading || !_biometricEnabled) {
      return;
    }
    _backgroundedDuringBiometric = _isBackgroundedState(
      WidgetsBinding.instance.lifecycleState,
    );
    setState(() {
      _biometricInProgress = true;
      _biometricNotice = null;
    });
    try {
      final BiometricAuthResult result = await _mobileAuthService
          .authenticateAndRetrievePassword(
            localizedReason: context.l10n.authenticateToViewRecoveryPhrase,
          );
      if (!context.mounted) {
        return;
      }
      switch (result) {
        case BiometricAuthSuccess(:final String password):
          final bool resumed = _caps.isMobile
              ? await _waitForResumeAfterInactive()
              : _isForegroundReadyForReveal(
                  WidgetsBinding.instance.lifecycleState,
                );
          if (!context.mounted) {
            return;
          }
          if (_backgroundedDuringBiometric) {
            return;
          }
          if (!resumed ||
              !_isForegroundReadyForReveal(
                WidgetsBinding.instance.lifecycleState,
              )) {
            if (_caps.isMobile) {
              unawaited(HapticFeedback.heavyImpact());
            }
            setState(() {
              _biometricNotice = context.l10n.biometricAuthenticationFailed;
            });
            return;
          }
          context.read<DumpMnemonicBloc>().add(
            DumpMnemonicSubmitted(password: password),
          );
        case BiometricAuthCancelled():
          break;
        case BiometricAuthInvalidated():
          if (_caps.isMobile) {
            unawaited(HapticFeedback.heavyImpact());
          }
          setState(() {
            _biometricEnabled = false;
            _biometricNotice =
                context.l10n.biometricCredentialsInvalidatedEnterPassword;
          });
        case BiometricAuthFailure():
          if (_caps.isMobile) {
            unawaited(HapticFeedback.heavyImpact());
          }
          setState(() {
            _biometricNotice = context.l10n.biometricAuthenticationFailed;
          });
      }
    } finally {
      _backgroundedDuringBiometric = false;
      if (mounted) {
        setState(() {
          _biometricInProgress = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revealGeneration += 1;
    _completeResumeWaiter(resumed: false);
    _disableSeedRevealProtection();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);

    return BlocConsumer<DumpMnemonicBloc, DumpMnemonicState>(
      listener: (BuildContext context, DumpMnemonicState state) {
        switch (state) {
          case DumpMnemonicUnlocked():
            if (!_isForegroundReadyForReveal(
              WidgetsBinding.instance.lifecycleState,
            )) {
              context.read<DumpMnemonicBloc>().add(const DumpMnemonicCleared());
              _passwordController.clear();
              _disableSeedRevealProtection();
              return;
            }
            _passwordController.clear();
            _biometricNotice = null;
            unawaited(_activateSeedRevealProtection(context));
          case DumpMnemonicIncorrectPassword():
          case DumpMnemonicFailure():
            _revealGeneration += 1;
            _disableSeedRevealProtection();
            if (_caps.isMobile) {
              unawaited(HapticFeedback.heavyImpact());
            }
          case DumpMnemonicInitial():
            _revealGeneration += 1;
            _disableSeedRevealProtection();
            if (_screenshotWarningVisible) {
              setState(() {
                _screenshotWarningVisible = false;
              });
            }
          case DumpMnemonicLoading():
            break;
        }
      },
      builder: (BuildContext context, DumpMnemonicState state) {
        final bool isLoading =
            state is DumpMnemonicLoading ||
            (state is DumpMnemonicUnlocked &&
                _caps.isMobile &&
                !_captureProtectionVerified);
        final bool canSubmit =
            !isLoading && _passwordController.text.isNotEmpty;
        final List<String>? seedWords =
            state is DumpMnemonicUnlocked &&
                (!_caps.isMobile || _captureProtectionVerified)
            ? state.seedWords
            : null;
        final String? passwordError = switch (state) {
          DumpMnemonicIncorrectPassword() => context.l10n.incorrectPassword,
          DumpMnemonicFailure(:final String errorMessage) => errorMessage,
          _ => null,
        };

        return PopScope(
          canPop: !isLoading,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SyriusAmbientBackdrop(
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(isCompact ? 16 : 24),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: seedWords == null ? 460 : 640,
                      ),
                      child: SyriusCard(
                        padding: EdgeInsets.all(isCompact ? 20 : 28),
                        child: seedWords == null
                            ? _buildLockedContent(
                                context,
                                tokens,
                                isLoading: isLoading,
                                canSubmit: canSubmit,
                                passwordError: passwordError,
                                isCompact: isCompact,
                              )
                            : _buildUnlockedContent(
                                context,
                                tokens,
                                seedWords: seedWords,
                                isCompact: isCompact,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLockedContent(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isLoading,
    required bool canSubmit,
    required String? passwordError,
    required bool isCompact,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: SyriusGhostButton(
            label: context.l10n.back,
            icon: Icons.arrow_back_rounded,
            onPressed: isLoading ? null : () => Navigator.of(context).pop(),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          context.l10n.seedPhrase,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.enterWalletPasswordToDumpMnemonic,
          style: TextStyle(
            fontSize: 13,
            color: tokens.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          context.l10n.currentPassword.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          enabled: !isLoading,
          autofocus: true,
          style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
          onFieldSubmitted: (_) {
            if (canSubmit) {
              _submit(context);
            }
          },
          onChanged: (_) {
            if (passwordError != null) {
              context.read<DumpMnemonicBloc>().add(
                const DumpMnemonicErrorCleared(),
              );
            }
            setState(() {});
          },
          decoration: InputDecoration(
            hintText: context.l10n.currentPassword,
            errorText: passwordError,
            suffixIcon: IconButton(
              splashRadius: 16,
              iconSize: 17,
              color: tokens.textMuted,
              onPressed: isLoading
                  ? null
                  : () => setState(() => _obscurePassword = !_obscurePassword),
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        if (_biometricNotice != null) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            _biometricNotice!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: tokens.warning),
          ),
        ],
        if (_biometricEnabled) ...<Widget>[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('dump_mnemonic_biometric_button'),
            onPressed: isLoading || _biometricInProgress
                ? null
                : () =>
                      unawaited(_onBiometricUnlockPressed(context, isLoading)),
            icon: const Icon(Icons.fingerprint_rounded, size: 20),
            label: Text(context.l10n.unlockWithBiometrics),
          ),
        ],
        const SizedBox(height: 24),
        if (isCompact)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SyriusGradientButton(
                label: context.l10n.continueText,
                height: 44,
                expanded: true,
                isLoading: isLoading,
                onPressed: canSubmit ? () => _submit(context) : null,
              ),
              const SizedBox(height: 10),
              SyriusPillButton(
                label: context.l10n.cancel,
                height: 44,
                onPressed: isLoading ? null : () => Navigator.of(context).pop(),
              ),
            ],
          )
        else
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              SyriusPillButton(
                label: context.l10n.cancel,
                onPressed: isLoading ? null : () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: 10),
              SyriusGradientButton(
                label: context.l10n.continueText,
                height: 38,
                isLoading: isLoading,
                onPressed: canSubmit ? () => _submit(context) : null,
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildUnlockedContent(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required List<String> seedWords,
    required bool isCompact,
  }) {
    final int columns = seedWords.length <= 12 ? 3 : 4;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              context.l10n.seedPhrase,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            SyriusStatusBadge(label: context.l10n.wordsCount(seedWords.length)),
          ],
        ),
        const SizedBox(height: 14),
        if (_screenshotWarningVisible) ...<Widget>[
          _buildScreenshotWarningBanner(context, tokens),
          const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: tokens.warningSurface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: tokens.warningBorder),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: tokens.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.shownInClearAnyoneCanAccessFunds,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (isCompact)
          CompactSeedWordsGrid(seedWords: seedWords)
        else
          _buildSeedGrid(tokens, seedWords: seedWords, columns: columns),
        const SizedBox(height: 22),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            SyriusGradientButton(
              label: context.l10n.lock,
              icon: Icons.lock_outline_rounded,
              height: 38,
              onPressed: () {
                context.read<DumpMnemonicBloc>().add(
                  const DumpMnemonicCleared(),
                );
                _disableSeedRevealProtection();
                Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildScreenshotWarningBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      key: const Key('dump_mnemonic_screenshot_warning'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: tokens.error.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.error),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, color: tokens.error, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.screenshotDetectedDeleteImmediately,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.error,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeedGrid(
    SyriusThemeTokens tokens, {
    required List<String> seedWords,
    required int columns,
  }) {
    final int rowCount = (seedWords.length + columns - 1) ~/ columns;
    return Column(
      children: List<Widget>.generate(rowCount, (int row) {
        return Padding(
          padding: EdgeInsets.only(bottom: row < rowCount - 1 ? 8 : 0),
          child: Row(
            children: List<Widget>.generate(columns, (int col) {
              final int index = row * columns + col;
              if (index >= seedWords.length) {
                return const Expanded(child: SizedBox.shrink());
              }
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: col < columns - 1 ? 8 : 0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 22,
                          child: Text(
                            '${index + 1}.',
                            style: tokens.monoStyle(
                              fontSize: 11.5,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            seedWords[index],
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontWeight: FontWeight.w500,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        );
      }),
    );
  }

  void _submit(BuildContext context) {
    context.read<DumpMnemonicBloc>().add(
      DumpMnemonicSubmitted(password: _passwordController.text),
    );
  }
}
