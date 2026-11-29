import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/dump_mnemonic/dump_mnemonic.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Prompts for the wallet password (or mobile biometrics when enabled) and
/// reveals the mnemonic phrase on screen with capture blanking, screenshot
/// alerts, and automatic clearing when the app goes inactive.
class DumpMnemonicScreen extends StatelessWidget {
  /// Creates a [DumpMnemonicScreen].
  const DumpMnemonicScreen({
    super.key,
    this._bloc,
    this._privacyScreenService,
    this._mobileAuthService,
    this._capabilities,
  });

  final DumpMnemonicBloc? _bloc;
  final MobilePrivacyScreenService? _privacyScreenService;
  final MobileAuthService? _mobileAuthService;
  final PlatformCapabilities? _capabilities;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(
      privacyScreenService: _privacyScreenService,
      mobileAuthService: _mobileAuthService,
      capabilities: _capabilities,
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
  });

  final MobilePrivacyScreenService? _privacyScreenService;
  final MobileAuthService? _mobileAuthService;
  final PlatformCapabilities? _capabilities;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> with WidgetsBindingObserver {
  final TextEditingController _passwordController = TextEditingController();
  final GlobalKey<LoadingButtonState> _continueButtonKey =
      GlobalKey<LoadingButtonState>();

  late final PlatformCapabilities _caps =
      widget._capabilities ?? platformCapabilities;
  late final MobilePrivacyScreenService _privacyScreenService =
      widget._privacyScreenService ??
      resolveMobilePrivacyScreenService(capabilities: _caps);
  late final MobileAuthService _mobileAuthService =
      widget._mobileAuthService ??
      resolveMobileAuthService(capabilities: _caps);

  bool _biometricEnabled = false;
  bool _biometricInProgress = false;
  String? _biometricNotice;
  bool _secureCaptureActive = false;
  bool _screenshotWarningVisible = false;
  StreamSubscription<void>? _screenshotSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadBiometricAvailability());
    if (context.read<DumpMnemonicBloc>().state is DumpMnemonicUnlocked) {
      _enableSeedRevealProtection();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
        if (_caps.isMobile) {
          _clearRevealedSeedOnBackground();
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _clearRevealedSeedOnBackground();
      case AppLifecycleState.resumed:
        break;
    }
  }

  Future<void> _loadBiometricAvailability() async {
    if (!_caps.isMobile) {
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

  void _clearRevealedSeedOnBackground() {
    if (!mounted) {
      return;
    }
    final DumpMnemonicBloc bloc = context.read<DumpMnemonicBloc>();
    final DumpMnemonicState currentState = bloc.state;
    if (currentState is DumpMnemonicUnlocked ||
        currentState is DumpMnemonicLoading) {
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

  void _enableSeedRevealProtection() {
    if (!_secureCaptureActive) {
      _secureCaptureActive = true;
      unawaited(
        _privacyScreenService.setSecureCaptureProtection(enabled: true),
      );
    }
    _screenshotSubscription ??= _privacyScreenService.onScreenshotDetected
        .listen((_) => _handleScreenshotDetected());
  }

  void _disableSeedRevealProtection() {
    unawaited(_screenshotSubscription?.cancel());
    _screenshotSubscription = null;
    if (_secureCaptureActive) {
      _secureCaptureActive = false;
      unawaited(
        _privacyScreenService.setSecureCaptureProtection(enabled: false),
      );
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
    if (_biometricInProgress || isLoading) {
      return;
    }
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
      if (mounted) {
        setState(() {
          _biometricInProgress = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: BlocConsumer<DumpMnemonicBloc, DumpMnemonicState>(
        listener: (BuildContext context, DumpMnemonicState state) {
          if (state is DumpMnemonicLoading) {
            _continueButtonKey.currentState?.animateForward();
          } else {
            _continueButtonKey.currentState?.animateReverse();
          }
          switch (state) {
            case DumpMnemonicUnlocked():
              _passwordController.clear();
              _biometricNotice = null;
              _enableSeedRevealProtection();
              if (_caps.isMobile) {
                unawaited(HapticFeedback.mediumImpact());
              }
            case DumpMnemonicIncorrectPassword():
            case DumpMnemonicFailure():
              _disableSeedRevealProtection();
              if (_caps.isMobile) {
                unawaited(HapticFeedback.heavyImpact());
              }
            case DumpMnemonicInitial():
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
          final bool isLoading = state is DumpMnemonicLoading;
          final bool canSubmit =
              !isLoading && _passwordController.text.isNotEmpty;
          final List<String>? seedWords = state is DumpMnemonicUnlocked
              ? state.seedWords
              : null;
          final String? passwordError = switch (state) {
            DumpMnemonicIncorrectPassword() => context.l10n.incorrectPassword,
            DumpMnemonicFailure(:final String errorMessage) => errorMessage,
            _ => null,
          };

          return SafeArea(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                if (isCompact) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 20,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: 480,
                          minHeight: (constraints.maxHeight - 48).clamp(
                            0.0,
                            double.infinity,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (seedWords == null) ...<Widget>[
                              Text(
                                context.l10n.enterWalletPasswordToDumpMnemonic,
                                textAlign: TextAlign.center,
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineLarge,
                              ),
                              const SizedBox(height: 24),
                              Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 420,
                                  ),
                                  child: PasswordInputField(
                                    controller: _passwordController,
                                    hintText: context.l10n.currentPassword,
                                    onSubmitted: (String value) {
                                      if (canSubmit) {
                                        _submit(context);
                                      }
                                    },
                                    onChanged: (String value) {
                                      if (passwordError != null) {
                                        context.read<DumpMnemonicBloc>().add(
                                          const DumpMnemonicErrorCleared(),
                                        );
                                      }
                                      setState(() {});
                                    },
                                    errorText: passwordError,
                                  ),
                                ),
                              ),
                              if (_biometricNotice != null) ...<Widget>[
                                const SizedBox(height: 12),
                                _buildBiometricNotice(context),
                              ],
                            ] else
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  if (_screenshotWarningVisible) ...<Widget>[
                                    _buildScreenshotWarningBanner(context),
                                    const SizedBox(height: 16),
                                  ],
                                  CompactSeedWordsGrid(seedWords: seedWords),
                                ],
                              ),
                            const SizedBox(height: 24),
                            _buildActionButtons(
                              context,
                              seedWords: seedWords,
                              canSubmit: canSubmit,
                              isLoading: isLoading,
                              isCompact: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 24,
                    horizontal: 20,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Visibility(
                        visible: seedWords == null,
                        child: Text(
                          context.l10n.enterWalletPasswordToDumpMnemonic,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                      ),
                      Visibility(
                        visible: seedWords == null,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              PasswordInputField(
                                controller: _passwordController,
                                hintText: context.l10n.currentPassword,
                                onSubmitted: (String value) {
                                  if (canSubmit) {
                                    _submit(context);
                                  }
                                },
                                onChanged: (String value) {
                                  if (passwordError != null) {
                                    context.read<DumpMnemonicBloc>().add(
                                      const DumpMnemonicErrorCleared(),
                                    );
                                  }
                                  setState(() {});
                                },
                                errorText: passwordError,
                              ),
                              if (_biometricNotice != null) ...<Widget>[
                                const SizedBox(height: 12),
                                _buildBiometricNotice(context),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (seedWords != null)
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              children: <Widget>[
                                if (_screenshotWarningVisible) ...<Widget>[
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 640,
                                    ),
                                    child: _buildScreenshotWarningBanner(
                                      context,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                Container(
                                  alignment: Alignment.center,
                                  child: SeedGrid(
                                    seedWords,
                                    enableSeedInputFields: false,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      _buildActionButtons(
                        context,
                        seedWords: seedWords,
                        canSubmit: canSubmit,
                        isLoading: isLoading,
                        isCompact: false,
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildScreenshotWarningBanner(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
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

  Widget _buildBiometricNotice(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Text(
      _biometricNotice!,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 12.5, color: tokens.warning),
    );
  }

  Widget _buildBiometricButton(
    BuildContext context, {
    required bool isLoading,
  }) {
    return OutlinedButton.icon(
      key: const Key('dump_mnemonic_biometric_button'),
      onPressed: isLoading || _biometricInProgress
          ? null
          : () => unawaited(_onBiometricUnlockPressed(context, isLoading)),
      icon: const Icon(Icons.fingerprint_rounded, size: 20),
      label: Text(context.l10n.unlockWithBiometrics),
    );
  }

  Widget _buildActionButtons(
    BuildContext context, {
    required List<String>? seedWords,
    required bool canSubmit,
    required bool isLoading,
    required bool isCompact,
  }) {
    final Widget backOrLockButton = OnboardingButton(
      onPressed: () {
        if (seedWords != null) {
          context.read<DumpMnemonicBloc>().add(const DumpMnemonicCleared());
          _disableSeedRevealProtection();
        }
        Navigator.of(context).pop();
      },
      text: seedWords != null ? context.l10n.lock : context.l10n.goBack,
    );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (seedWords == null) ...<Widget>[
            Center(
              child: LoadingButton(
                key: _continueButtonKey,
                minimumSize: const Size(220, 44),
                onPressed: canSubmit ? () => _submit(context) : null,
                text: context.l10n.continueText,
              ),
            ),
            if (_biometricEnabled) ...<Widget>[
              const SizedBox(height: 10),
              _buildBiometricButton(context, isLoading: isLoading),
            ],
            const SizedBox(height: 12),
          ],
          backOrLockButton,
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        backOrLockButton,
        Visibility(
          visible: seedWords == null,
          child: Row(
            children: <Widget>[
              kSpacingBetweenActionButtons,
              LoadingButton.onboarding(
                onPressed: canSubmit ? () => _submit(context) : null,
                text: context.l10n.continueText,
                key: _continueButtonKey,
              ),
              if (_biometricEnabled) ...<Widget>[
                const SizedBox(width: 12),
                _buildBiometricButton(context, isLoading: isLoading),
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _submit(BuildContext context) {
    context.read<DumpMnemonicBloc>().add(
      DumpMnemonicSubmitted(password: _passwordController.text),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disableSeedRevealProtection();
    _passwordController.dispose();
    super.dispose();
  }
}
