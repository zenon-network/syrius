part of '../settings_tab_child.dart';

// =============================================================================
// 3. SECURITY (Screen 31)
// =============================================================================

class _SecuritySettingsPane extends StatefulWidget {
  const _SecuritySettingsPane({
    required this.onChangeAutoLockTime,
    required this.onStepperNotificationSeeMorePressed,
  });

  final VoidCallback onChangeAutoLockTime;
  final VoidCallback onStepperNotificationSeeMorePressed;

  @override
  State<_SecuritySettingsPane> createState() => _SecuritySettingsPaneState();
}

class _SecuritySettingsPaneState extends State<_SecuritySettingsPane> {
  final TextEditingController _signMsgController = TextEditingController();
  final TextEditingController _verifyMsgController = TextEditingController();
  final TextEditingController _verifySigController = TextEditingController();
  final TextEditingController _verifyPubKeyController = TextEditingController();
  final TextEditingController _verifyFileHashController =
      TextEditingController();
  final TextEditingController _verifyFilePubKeyController =
      TextEditingController();
  final GlobalKey<SelectFileWidgetState> _signFileKey =
      GlobalKey<SelectFileWidgetState>();
  final GlobalKey<SelectFileWidgetState> _verifyFileKey =
      GlobalKey<SelectFileWidgetState>();
  String? _signFilePath;
  String? _verifyFilePath;

  @override
  void dispose() {
    _signMsgController.dispose();
    _verifyMsgController.dispose();
    _verifySigController.dispose();
    _verifyPubKeyController.dispose();
    _verifyFileHashController.dispose();
    _verifyFilePubKeyController.dispose();
    super.dispose();
  }

  List<SyriusSegmentOption<int>> _buildLockOptions(
    BuildContext context,
    int activeMinutes,
  ) {
    final int normalized = activeMinutes <= 0 ? 0 : activeMinutes;
    final List<int> positiveValues = <int>[5, 15, 60];
    if (normalized > 0 && !positiveValues.contains(normalized)) {
      positiveValues
        ..add(normalized)
        ..sort();
    }
    return <SyriusSegmentOption<int>>[
      for (final int m in positiveValues)
        SyriusSegmentOption<int>(
          value: m,
          label: m % 60 == 0
              ? context.l10n.hoursCount(m ~/ 60)
              : context.l10n.minutesCount(m),
        ),
      SyriusSegmentOption<int>(value: 0, label: context.l10n.onClose),
    ];
  }

  List<SyriusSegmentOption<int>> _buildEraseOptions(
    BuildContext context,
    double activeAttempts,
  ) {
    final int rounded = activeAttempts.round();
    final int normalized = rounded <= 0 ? 0 : rounded;
    final List<int> positiveValues = <int>[3, 5, 10];
    if (normalized > 0 && !positiveValues.contains(normalized)) {
      positiveValues
        ..add(normalized)
        ..sort();
    }
    return <SyriusSegmentOption<int>>[
      SyriusSegmentOption<int>(value: 0, label: context.l10n.off),
      for (final int attempts in positiveValues)
        SyriusSegmentOption<int>(value: attempts, label: '$attempts'),
    ];
  }

  String _biometricsTitle(BuildContext context) {
    if (Platform.isMacOS) {
      return context.l10n.unlockWithTouchId;
    }
    if (Platform.isWindows) {
      return context.l10n.unlockWithWindowsHello;
    }
    return context.l10n.unlockWithBiometrics;
  }

  Widget _buildPasteField({
    required TextEditingController controller,
    required String hintText,
  }) {
    return TextField(
      controller: controller,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: hintText,
        suffixIcon: PasteContentButton(
          controller: controller,
          onPasted: (_) {
            if (mounted) {
              setState(() {});
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.autoLockConfirmedNonce != curr.autoLockConfirmedNonce,
          listener: (_, _) => widget.onChangeAutoLockTime(),
        ),
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.messageVerifiedNonce != curr.messageVerifiedNonce,
          listener: (_, _) {
            setState(() {
              _verifyMsgController.clear();
              _verifySigController.clear();
              _verifyPubKeyController.clear();
            });
          },
        ),
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.fileSignedNonce != curr.fileSignedNonce,
          listener: (_, _) {
            setState(() {
              _signFilePath = null;
              _signFileKey.currentState?.resetMessageToUser();
            });
          },
        ),
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.fileVerifiedNonce != curr.fileVerifiedNonce,
          listener: (_, _) {
            setState(() {
              _verifyFilePath = null;
              _verifyFileKey.currentState?.resetMessageToUser();
              _verifyFileHashController.clear();
              _verifyFilePubKeyController.clear();
            });
          },
        ),
        BlocListener<SettingsBackupCubit, SettingsBackupState>(
          listener: (BuildContext context, SettingsBackupState state) {
            if (state case SettingsBackupSeedLoaded(:final String seed)) {
              NavigationUtils.push(
                context,
                ExportWalletInfoScreen(seed, backupWalletFlow: true),
              );
            } else if (state case SettingsBackupFailure(:final Object error)) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  error,
                  context.l10n.errorAccessingWalletForBackup,
                ),
              );
            }
          },
        ),
      ],
      child: BlocBuilder<SettingsSecurityBloc, SettingsSecurityState>(
        builder: (BuildContext context, SettingsSecurityState state) {
          final SettingsSecurityBloc secBloc = context
              .read<SettingsSecurityBloc>();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SyriusCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: <Widget>[
                    _SettingsRow(
                      title: context.l10n.lockAfter,
                      subtitle: context.l10n.ofInactivity,
                      trailing: SyriusSegmentedControl<int>(
                        selected: state.autoLockMinutes <= 0
                            ? 0
                            : state.autoLockMinutes,
                        enabled: !state.isConfirmingAutoLock,
                        onChanged: (int minutes) {
                          secBloc
                            ..add(
                              SettingsSecurityAutoLockChanged(minutes: minutes),
                            )
                            ..add(
                              SettingsSecurityAutoLockConfirmed(
                                errorTitle: context
                                    .l10n
                                    .errorConfirmingAutoLockInterval,
                              ),
                            );
                        },
                        options: _buildLockOptions(
                          context,
                          state.autoLockMinutes,
                        ),
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),
                    _SettingsRow(
                      title: _biometricsTitle(context),
                      subtitle: context.l10n.passwordStillWorksLater,
                      trailing: const Opacity(
                        opacity: 0.55,
                        child: Switch(value: false, onChanged: null),
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),
                    _SettingsRow(
                      title: context.l10n.removeWalletAfterWrongPasswords,
                      subtitle: context.l10n.onByDefaultWalletDeletedAfterLimit,
                      trailing: SyriusSegmentedControl<int>(
                        selected: state.autoEraseAttempts.round() <= 0
                            ? 0
                            : state.autoEraseAttempts.round(),
                        enabled: !state.isConfirmingAutoErase,
                        onChanged: (int attempts) {
                          final double val = attempts.toDouble();
                          secBloc
                            ..add(
                              SettingsSecurityAutoEraseChanged(attempts: val),
                            )
                            ..add(
                              SettingsSecurityAutoEraseConfirmed(
                                attempts: val,
                                notificationTitle:
                                    context.l10n.autoEraseLimitChanged,
                                notificationDetails: attempts == 0
                                    ? context.l10n.off
                                    : context.l10n.autoEraseLimitNowAttempts(
                                        attempts.toString(),
                                      ),
                                errorTitle:
                                    context.l10n.errorConfirmingAutoEraseLimit,
                              ),
                            );
                        },
                        options: _buildEraseOptions(
                          context,
                          state.autoEraseAttempts,
                        ),
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),
                    _SettingsRow(
                      title: context.l10n.password,
                      trailing: SyriusPillButton(
                        label: context.l10n.change,
                        compact: true,
                        onPressed: () {
                          NavigationUtils.push(
                            context,
                            ChangeWalletPasswordScreen(
                              onStepperNotificationSeeMorePressed:
                                  widget.onStepperNotificationSeeMorePressed,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              BlocBuilder<SettingsBackupCubit, SettingsBackupState>(
                builder: (BuildContext context, SettingsBackupState bState) {
                  final bool canBackup =
                      bState.canBackup && bState is! SettingsBackupLoading;
                  return SyriusCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 13, 18, 12),
                          child: Text(
                            context.l10n.backup,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        Divider(height: 1, color: tokens.border),
                        _SettingsRow(
                          title: context.l10n.seedPhrase,
                          subtitle: context.l10n.shownOnScreenInClear,
                          trailing: SyriusPillButton(
                            label: context.l10n.show,
                            icon: Icons.visibility_outlined,
                            compact: true,
                            onPressed: bState.canBackup
                                ? () => NavigationUtils.push(
                                    context,
                                    const DumpMnemonicScreen(),
                                  )
                                : null,
                          ),
                        ),
                        Divider(height: 1, color: tokens.border),
                        _SettingsRow(
                          title: context.l10n.seedVault,
                          subtitle: context.l10n.encryptedFileOfSeed,
                          trailing: SyriusPillButton(
                            label: context.l10n.export,
                            icon: Icons.download_outlined,
                            compact: true,
                            isLoading: bState is SettingsBackupLoading,
                            onPressed: canBackup
                                ? () => unawaited(
                                    context
                                        .read<SettingsBackupCubit>()
                                        .requestBackupSeed(),
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 14),
              _SettingsCollapsibleCard(
                title: context.l10n.signAMessage,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildPasteField(
                      controller: _signMsgController,
                      hintText: context.l10n.enterText,
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SyriusPillButton(
                        label: context.l10n.sign,
                        isLoading: state.isSigningMessage,
                        onPressed: _signMsgController.text.isNotEmpty
                            ? () {
                                secBloc.add(
                                  SettingsSecuritySignMessageRequested(
                                    message: _signMsgController.text,
                                    errorTitle:
                                        context.l10n.errorSigningMessage,
                                  ),
                                );
                              }
                            : null,
                      ),
                    ),
                    if (state.signedMessageSignature.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      SyriusKeyValueRow(
                        label: context.l10n.signature,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedMessageSignature,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedMessageSignature),
                          ],
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: context.l10n.publicKey,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedMessagePublicKey,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedMessagePublicKey),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.verifyASignature,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildPasteField(
                      controller: _verifyMsgController,
                      hintText: context.l10n.enterMessage,
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifySigController,
                      hintText: context.l10n.enterSignature,
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifyPubKeyController,
                      hintText: context.l10n.enterPublicKey,
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SyriusPillButton(
                        label: context.l10n.verify,
                        isLoading: state.isVerifyingMessage,
                        onPressed:
                            _verifyMsgController.text.isNotEmpty &&
                                _verifySigController.text.isNotEmpty &&
                                _verifyPubKeyController.text.isNotEmpty
                            ? () {
                                secBloc.add(
                                  SettingsSecurityVerifyMessageRequested(
                                    message: _verifyMsgController.text,
                                    signature: _verifySigController.text,
                                    publicKey: _verifyPubKeyController.text,
                                    successTitle: context
                                        .l10n
                                        .messageVerifiedSuccessfully,
                                    successDetails: context.l10n
                                        .messageVerifiedWithSignature(
                                          _verifyMsgController.text,
                                          _verifySigController.text,
                                        ),
                                    invalidMessage:
                                        context.l10n.messageOrSignatureInvalid,
                                    errorTitle:
                                        context.l10n.errorVerifyingMessage,
                                  ),
                                );
                              }
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.signFile,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SelectFileWidget(
                      key: _signFileKey,
                      onPathFoundCallback: (String path) {
                        setState(() => _signFilePath = path);
                      },
                      textStyle: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                    if (_signFilePath != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SyriusPillButton(
                          label: context.l10n.signFile,
                          isLoading: state.isSigningFile,
                          onPressed: () {
                            secBloc.add(
                              SettingsSecuritySignFileRequested(
                                filePath: _signFilePath!,
                                errorTitle: context.l10n.errorSigningMessage,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (state.signedFileHash.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      SyriusKeyValueRow(
                        label: context.l10n.signedHash,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedFileHash,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedFileHash),
                          ],
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: context.l10n.publicKey,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedFilePublicKey,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedFilePublicKey),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.verifyFile,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SelectFileWidget(
                      key: _verifyFileKey,
                      onPathFoundCallback: (String path) {
                        setState(() => _verifyFilePath = path);
                      },
                      textStyle: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifyFileHashController,
                      hintText: context.l10n.enterSignedHash,
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifyFilePubKeyController,
                      hintText: context.l10n.enterPublicKey,
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SyriusPillButton(
                        label: context.l10n.verifyFile,
                        isLoading: state.isVerifyingFile,
                        onPressed:
                            _verifyFilePath != null &&
                                _verifyFileHashController.text.isNotEmpty &&
                                _verifyFilePubKeyController.text.isNotEmpty
                            ? () {
                                final String signedHash =
                                    _verifyFileHashController.text;
                                secBloc.add(
                                  SettingsSecurityVerifyFileRequested(
                                    filePath: _verifyFilePath!,
                                    signedHash: signedHash,
                                    publicKey: _verifyFilePubKeyController.text,
                                    successTitle: context
                                        .l10n
                                        .fileHashVerifiedSuccessfully,
                                    successDetails: context.l10n
                                        .fileHashVerifiedWithSignedHash(
                                          signedHash,
                                        ),
                                    invalidMessage:
                                        context.l10n.hashOrPublicKeyInvalid,
                                    errorTitle:
                                        context.l10n.errorVerifyingFileHash,
                                  ),
                                );
                              }
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.removeWallet,
                trailingSummary: context.l10n.needsSeedOrSeedVault,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      context.l10n.eraseWalletFilesMakeSureBackup,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SyriusPillButton(
                      label: context.l10n.removeWallet,
                      destructive: true,
                      onPressed: () => NavigationUtils.push(
                        context,
                        const ResetWalletScreen(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
