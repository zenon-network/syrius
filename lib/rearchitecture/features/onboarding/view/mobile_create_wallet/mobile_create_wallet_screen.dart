import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/bloc/key_store_file_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/view/mobile_create_wallet/mobile_auto_node_connector.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/view/mobile_create_wallet/wallet_backup_status_writer.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Streamlined mobile wallet creation screen (Password + Optional Biometrics)
/// that generates a BIP-39 mnemonic in memory with zero upfront seed wall,
/// auto-connects to a mobile default `wss://` community node, records
/// `isBackedUp: false`, and lands directly in [MainAppContainer].
class MobileCreateWalletScreen extends StatelessWidget {
  /// Creates a [MobileCreateWalletScreen].
  ///
  /// The optional [clearAddressesBox] parameter is retained for backwards
  /// compatibility; [ZenonAddressUtils.setAddresses] isolates and migrates
  /// addresses per wallet by base address on decryption so this screen does
  /// not eagerly clear `kAddressesBox` before wallet creation.
  const MobileCreateWalletScreen({
    this._keyStoreFileBloc,
    this._mobileAuthService,
    this._backupStatusWriter,
    this._autoNodeConnector,
    this._mnemonicGenerator,
    // Retained for backwards compatibility with existing callers/tests.
    // ignore: avoid_unused_constructor_parameters
    Future<void> Function()? clearAddressesBox,
    this._homeBuilder,
    this._capabilities,
    super.key,
  });

  /// Default destination builder landing directly on live home.
  static Widget defaultHomeBuilder(BuildContext context) {
    return const MainAppContainer(redirectedFromWalletSuccess: true);
  }

  final KeyStoreFileBloc? _keyStoreFileBloc;
  final MobileAuthService? _mobileAuthService;
  final OnboardingBackupStatusWriter? _backupStatusWriter;
  final MobileAutoNodeConnector? _autoNodeConnector;
  final String Function(int strength)? _mnemonicGenerator;
  final WidgetBuilder? _homeBuilder;
  final PlatformCapabilities? _capabilities;

  @override
  Widget build(BuildContext context) {
    final PlatformCapabilities caps = _capabilities ?? platformCapabilities;
    final Widget view = _View(
      mobileAuthService:
          _mobileAuthService ?? resolveMobileAuthService(capabilities: caps),
      backupStatusWriter:
          _backupStatusWriter ??
          const SharedPrefsOnboardingBackupStatusWriter(),
      autoNodeConnector:
          _autoNodeConnector ??
          DefaultMobileAutoNodeConnector(capabilities: caps),
      mnemonicGenerator: _mnemonicGenerator ?? Mnemonic.generateMnemonic,
      homeBuilder: _homeBuilder ?? defaultHomeBuilder,
      capabilities: caps,
    );

    final KeyStoreFileBloc? injectedBloc = _keyStoreFileBloc;
    if (injectedBloc != null) {
      return BlocProvider<KeyStoreFileBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<KeyStoreFileBloc>(
      create: (_) => KeyStoreFileBloc(),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._mobileAuthService,
    required this._backupStatusWriter,
    required this._autoNodeConnector,
    required this._mnemonicGenerator,
    required this._homeBuilder,
    required this._capabilities,
  });

  final MobileAuthService _mobileAuthService;
  final OnboardingBackupStatusWriter _backupStatusWriter;
  final MobileAutoNodeConnector _autoNodeConnector;
  final String Function(int strength) _mnemonicGenerator;
  final WidgetBuilder _homeBuilder;
  final PlatformCapabilities _capabilities;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  final GlobalKey<FormState> _passwordKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _confirmPasswordKey = GlobalKey<FormState>();

  bool _biometricAvailable = false;
  bool _enableBiometrics = false;
  bool _advancedExpanded = false;
  bool _use24Words = false;
  bool _isSubmitting = false;
  bool _completionHandled = false;
  String? _pendingPassword;
  Object? _creationError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBiometricAvailability());
  }

  Future<void> _loadBiometricAvailability() async {
    bool available = false;
    try {
      available = await widget._mobileAuthService.isBiometricAvailable();
    } on Object catch (error, stackTrace) {
      Logger(
        'MobileCreateWalletScreen',
      ).log(Level.WARNING, '_loadBiometricAvailability', error, stackTrace);
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _biometricAvailable = available;
      _enableBiometrics = available;
    });
  }

  bool _arePasswordsValid() {
    return InputValidators.validatePassword(_passwordController.text) == null &&
        InputValidators.checkPasswordMatch(
              _passwordController.text,
              _confirmPasswordController.text,
            ) ==
            null;
  }

  Future<void> _onCreatePressed(BuildContext context) async {
    if (_isSubmitting || !_arePasswordsValid()) {
      return;
    }
    final KeyStoreFileBloc bloc = context.read<KeyStoreFileBloc>();
    setState(() {
      _isSubmitting = true;
      _creationError = null;
    });

    try {
      try {
        await widget._autoNodeConnector.ensureDefaultNodeSelected();
      } on Object catch (error, stackTrace) {
        Logger('MobileCreateWalletScreen').log(
          Level.WARNING,
          'ensureDefaultNodeSelected failed',
          error,
          stackTrace,
        );
      }

      if (!mounted) {
        return;
      }

      final int entropyBits = _use24Words ? 256 : 128;
      final String generatedMnemonic = widget._mnemonicGenerator(entropyBits);
      final String password = _passwordController.text;
      _pendingPassword = password;

      bloc.add(
        KeyStoreFileCreateRequested(
          mnemonic: generatedMnemonic,
          password: password,
          markCreatedUnbacked: true,
        ),
      );
    } on Object catch (error, stackTrace) {
      Logger(
        'MobileCreateWalletScreen',
      ).log(Level.WARNING, '_onCreatePressed', error, stackTrace);
      _pendingPassword = null;
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _creationError = error;
        });
      }
    }
  }

  Future<void> _completeCreation(
    BuildContext context,
    KeyStoreWalletFile walletFile,
  ) async {
    if (_completionHandled) {
      return;
    }
    _completionHandled = true;

    final String? password = _pendingPassword;
    final String localizedReason = context.l10n.unlockYourSyriusWallet;
    final String readyMessage = context.l10n.walletReadyBackUpAnytime;
    final String biometricSkippedMessage =
        context.l10n.biometricSetupSkippedEnableInSettings;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    bool biometricSkipped = false;

    try {
      final String? walletPath = resolveWalletFilePath(walletFile);
      if (walletPath != null) {
        try {
          await widget._backupStatusWriter.markCreatedUnbacked(
            walletPath: walletPath,
          );
        } on Object catch (error, stackTrace) {
          Logger('MobileCreateWalletScreen').log(
            Level.WARNING,
            'markCreatedUnbacked failed during mobile onboarding',
            error,
            stackTrace,
          );
        }
      }

      if (_biometricAvailable &&
          _enableBiometrics &&
          password != null &&
          password.isNotEmpty) {
        try {
          final bool enrolled = await widget._mobileAuthService
              .enableBiometricUnlock(
                password: password,
                localizedReason: localizedReason,
              );
          if (!enrolled) {
            biometricSkipped = true;
          }
        } on Object catch (error, stackTrace) {
          Logger('MobileCreateWalletScreen').log(
            Level.WARNING,
            'enableBiometricUnlock failed during mobile onboarding',
            error,
            stackTrace,
          );
          biometricSkipped = true;
        }
      }
    } finally {
      _pendingPassword = null;
      _passwordController.clear();
      _confirmPasswordController.clear();
    }

    unawaited(widget._autoNodeConnector.connectInBackground());
    unawaited(HapticFeedback.mediumImpact());

    if (!context.mounted) {
      return;
    }

    Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: MainAppContainer.route),
        builder: widget._homeBuilder,
      ),
      (_) => false,
    );
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          biometricSkipped ? biometricSkippedMessage : readyMessage,
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  void dispose() {
    _pendingPassword = null;
    _confirmPasswordController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocConsumer<KeyStoreFileBloc, KeyStoreFileState>(
      listener: (BuildContext context, KeyStoreFileState state) {
        switch (state) {
          case KeyStoreFileSuccess(:final KeyStoreWalletFile walletFile):
            unawaited(_completeCreation(context, walletFile));
          case KeyStoreFileFailure(:final Object error):
            Logger(
              'MobileCreateWalletScreen',
            ).log(Level.WARNING, 'Wallet creation failed', error);
            _pendingPassword = null;
            unawaited(HapticFeedback.lightImpact());
            if (mounted) {
              setState(() {
                _isSubmitting = false;
                _creationError = error;
              });
            }
          case KeyStoreFileInitial() || KeyStoreFileLoading():
            break;
        }
      },
      builder: (BuildContext context, KeyStoreFileState state) {
        final bool isCreating =
            _isSubmitting ||
            state is KeyStoreFileLoading ||
            state is KeyStoreFileSuccess;

        return PopScope(
          canPop: !isCreating,
          child: Scaffold(
            body: SyriusAmbientBackdrop(
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      44,
                      16,
                      24 + MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: SyriusCard(
                        borderRadius: 14,
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _buildHeader(
                              context,
                              tokens,
                              isCreating: isCreating,
                            ),
                            const SizedBox(height: 20),
                            if (isCreating)
                              _buildCreatingState(context, tokens)
                            else ...<Widget>[
                              _buildPasswordFields(context),
                              const SizedBox(height: 14),
                              _buildPasswordGuidance(context, tokens),
                              if (_biometricAvailable) ...<Widget>[
                                const SizedBox(height: 14),
                                _buildBiometricToggle(context, tokens),
                              ],
                              const SizedBox(height: 12),
                              _buildAdvancedPhraseSection(context, tokens),
                              const SizedBox(height: 12),
                              _buildSecurityDisclosures(context, tokens),
                              if (_creationError != null) ...<Widget>[
                                const SizedBox(height: 14),
                                _buildErrorBanner(
                                  context,
                                  tokens,
                                  _creationError!,
                                ),
                              ],
                              const SizedBox(height: 20),
                              _buildActionButtons(
                                context,
                                isCreating: isCreating,
                              ),
                            ],
                          ],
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

  Widget _buildHeader(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isCreating,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        CompactStepProgressBar(currentLevel: isCreating ? 2 : 1, numLevels: 2),
        const SizedBox(height: 18),
        Text(
          context.l10n.protectYourWallet,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: tokens.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.setPasswordToEncryptWallet,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
      ],
    );
  }

  Widget _buildCreatingState(BuildContext context, SyriusThemeTokens tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox.square(
            dimension: 34,
            child: CircularProgressIndicator(
              strokeWidth: 2.6,
              valueColor: AlwaysStoppedAnimation<Color>(tokens.znnGreen),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            context.l10n.creatingYourWallet,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.connectingToCommunityNode,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordFields(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Form(
          key: _passwordKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: PasswordInputField(
            key: const Key('mobile_create_password_field'),
            hintText: context.l10n.password,
            controller: _passwordController,
            validator: (String? value) =>
                InputValidators.validatePassword(value, l10n: context.l10n),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => unawaited(_onCreatePressed(context)),
          ),
        ),
        const SizedBox(height: 12),
        Form(
          key: _confirmPasswordKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: PasswordInputField(
            key: const Key('mobile_create_confirm_password_field'),
            hintText: context.l10n.confirmPassword,
            controller: _confirmPasswordController,
            validator: (String? value) => InputValidators.checkPasswordMatch(
              _passwordController.text,
              value,
              l10n: context.l10n,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => unawaited(_onCreatePressed(context)),
          ),
        ),
        const SizedBox(height: 12),
        PasswordProgressBar(
          password: _passwordController.text,
          passwordKey: _passwordKey,
        ),
      ],
    );
  }

  Widget _buildPasswordGuidance(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.shield_outlined,
              size: 16,
              color: tokens.textMuted,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.useStrongPasswordRequirements,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBiometricToggle(BuildContext context, SyriusThemeTokens tokens) {
    final IconData icon = widget._capabilities.isIOS
        ? Icons.face_rounded
        : Icons.fingerprint_rounded;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 22, color: tokens.znnGreen),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.enableFaceIdOrBiometrics,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  context.l10n.biometricUnlockDescription,
                  style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch.adaptive(
            key: const Key('mobile_create_biometric_switch'),
            value: _enableBiometrics,
            activeTrackColor: tokens.znnGreen,
            onChanged: (bool value) {
              setState(() => _enableBiometrics = value);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAdvancedPhraseSection(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const Key('mobile_create_advanced_toggle'),
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() => _advancedExpanded = !_advancedExpanded);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.tune_rounded,
                    size: 16,
                    color: tokens.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.advancedTwentyFourWordPhrase,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  Icon(
                    _advancedExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_advancedExpanded) ...<Widget>[
            const SyriusDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.l10n.useTwentyFourWordRecoveryPhrase,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          context.l10n.standardTwelveWordPhraseUsedByDefault,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.3,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch.adaptive(
                    key: const Key('mobile_create_24_word_switch'),
                    value: _use24Words,
                    activeTrackColor: tokens.znnGreen,
                    onChanged: (bool value) {
                      setState(() => _use24Words = value);
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSecurityDisclosures(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      key: const Key('mobile_create_disclosures_card'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildDisclosureRow(
            tokens,
            icon: Icons.cloud_off_outlined,
            text: context.l10n.walletNotIncludedInCloudBackups,
          ),
          const SizedBox(height: 8),
          _buildDisclosureRow(
            tokens,
            icon: Icons.hub_outlined,
            text: context.l10n.connectsToCommunityNodeByDefault,
          ),
        ],
      ),
    );
  }

  Widget _buildDisclosureRow(
    SyriusThemeTokens tokens, {
    required IconData icon,
    required String text,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 15, color: tokens.textMuted),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.35,
              color: tokens.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  String _resolveErrorMessage(BuildContext context, Object error) {
    if (error is SyriusException) {
      final String localized = error.localizedMessage(context.l10n).trim();
      if (localized.isNotEmpty) {
        return localized;
      }
    }
    return context.l10n.somethingWentWrong;
  }

  Widget _buildErrorBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
    Object error,
  ) {
    final String message = _resolveErrorMessage(context, error);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.errorSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.errorBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 18, color: tokens.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, color: tokens.error),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context, {required bool isCreating}) {
    final bool canSubmit = _arePasswordsValid() && !isCreating;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SyriusGradientButton(
          key: const Key('mobile_create_wallet_submit_button'),
          label: _creationError != null
              ? context.l10n.retry
              : context.l10n.createWallet,
          height: 46,
          expanded: true,
          isLoading: isCreating,
          onPressed: canSubmit
              ? () => unawaited(_onCreatePressed(context))
              : null,
        ),
        const SizedBox(height: 10),
        SyriusPillButton(
          key: const Key('mobile_create_wallet_back_button'),
          label: context.l10n.goBack,
          height: 42,
          onPressed: isCreating ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
