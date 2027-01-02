part of '../settings_tab_child.dart';

// =============================================================================
// DIALOGS
// =============================================================================

class _EditAddressLabelDialog extends StatefulWidget {
  const _EditAddressLabelDialog({
    required this.address,
    required this.currentLabel,
    required this.existingLabels,
    required this.bloc,
  });

  final String address;
  final String currentLabel;
  final Map<String, String> existingLabels;
  final SettingsAddressesBloc bloc;

  @override
  State<_EditAddressLabelDialog> createState() =>
      _EditAddressLabelDialogState();
}

class _EditAddressLabelDialogState extends State<_EditAddressLabelDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentLabel);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(BuildContext context, String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return context.l10n.labelCannotBeEmpty;
    }
    if (trimmed.length > kAddressLabelMaxLength) {
      return context.l10n.labelHasTooManyCharacters(kAddressLabelMaxLength);
    }
    final bool duplicate = widget.existingLabels.entries.any(
      (MapEntry<String, String> e) =>
          e.key != widget.address && e.value == trimmed,
    );
    if (duplicate) {
      return context.l10n.labelAlreadyExists;
    }
    return null;
  }

  void _submit() {
    final String trimmed = _controller.text.trim();
    if (_validate(context, trimmed) != null) {
      return;
    }
    widget.bloc.add(
      SettingsAddressesLabelUpdated(address: widget.address, label: trimmed),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final String? error = _validate(context, _controller.text);
    final bool canSave = error == null;
    return SyriusModalShell(
      title: context.l10n.edit,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          label: context.l10n.confirm,
          height: 36,
          onPressed: canSave ? _submit : null,
        ),
      ],
      child: TextField(
        controller: _controller,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (canSave) {
            _submit();
          }
        },
        decoration: InputDecoration(
          hintText: context.l10n.addressLabel,
          errorText: error,
        ),
      ),
    );
  }
}

class _ContactEditorDialog extends StatefulWidget {
  const _ContactEditorDialog({
    required this.prefs,
    this.initialAddress,
    this.initialName,
  });

  final AppUiPreferencesNotifier prefs;
  final String? initialAddress;
  final String? initialName;

  @override
  State<_ContactEditorDialog> createState() => _ContactEditorDialogState();
}

class _ContactEditorDialogState extends State<_ContactEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _addrCtrl;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    _addrCtrl = TextEditingController(text: widget.initialAddress ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addrCtrl.dispose();
    super.dispose();
  }

  Future<void> _onConfirm(String addr, String name) async {
    if (_isSaving) {
      return;
    }
    setState(() => _isSaving = true);
    final bool saved = await widget.prefs.replaceContact(
      originalAddress: widget.initialAddress ?? '',
      newAddress: addr,
      name: name,
    );
    if (!mounted) {
      return;
    }
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isEditing = widget.initialAddress != null;
    final String addr = _addrCtrl.text.trim();
    final String name = _nameCtrl.text.trim();
    final String? formatError = addr.isEmpty
        ? null
        : InputValidators.checkAddress(addr, l10n: context.l10n);
    final bool isDuplicate =
        addr.isNotEmpty &&
        addr != widget.initialAddress &&
        widget.prefs.contacts.containsKey(addr);
    final String? addrError =
        formatError ??
        (isDuplicate ? context.l10n.addressAlreadyInContacts : null);
    final bool canSave =
        !_isSaving && addr.isNotEmpty && name.isNotEmpty && addrError == null;

    return SyriusModalShell(
      title: isEditing ? context.l10n.editContact : context.l10n.addContact,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          label: context.l10n.confirm,
          height: 36,
          isLoading: _isSaving,
          onPressed: canSave ? () => unawaited(_onConfirm(addr, name)) : null,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            controller: _nameCtrl,
            enabled: !_isSaving,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(hintText: context.l10n.name),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _addrCtrl,
            enabled: !_isSaving,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: context.l10n.enterNomAddress,
              errorText: addrError,
              suffixIcon: PasteContentButton(
                controller: _addrCtrl,
                onPasted: (_) => setState(() {}),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RenameWalletDialog extends StatefulWidget {
  const _RenameWalletDialog({required this.meta});

  final WalletFileMetadata meta;

  @override
  State<_RenameWalletDialog> createState() => _RenameWalletDialogState();
}

class _RenameWalletDialogState extends State<_RenameWalletDialog> {
  late final TextEditingController _nameCtrl;
  String? _errorText;
  bool _isSaving = false;
  String? _movedFilePath;
  WalletRenameMetadataSnapshot? _pendingMetadataSnapshot;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: p.basename(widget.meta.walletPath));
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  bool _isSameFile(String pathA, String pathB) {
    final bool Function(String, String)? override =
        debugWalletRenameIdenticalCheck;
    if (override != null) {
      return override(pathA, pathB);
    }
    try {
      return FileSystemEntity.identicalSync(pathA, pathB);
    } on FileSystemException {
      return false;
    }
  }

  String? _validateName(BuildContext context, String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return context.l10n.walletNameCannotBeEmpty;
    }
    if (WalletFile.validateWalletNameSyntax(trimmed) != null) {
      return context.l10n.walletNameInvalidCharacters;
    }
    return null;
  }

  Future<void> _submit() async {
    final String trimmed = _nameCtrl.text.trim();
    final String? err = _validateName(context, trimmed);
    if (err != null || _isSaving) {
      setState(() => _errorText = err);
      return;
    }
    final String oldPath = widget.meta.walletPath;
    final String currentFilePath = _movedFilePath ?? oldPath;
    final String dir = p.dirname(oldPath);
    final String targetName = trimmed;
    final String targetPath = p.join(dir, targetName);
    if (p.normalize(targetPath) == p.normalize(oldPath) &&
        _movedFilePath == null &&
        _pendingMetadataSnapshot == null) {
      Navigator.of(context).pop(false);
      return;
    }
    final bool needsFileMove =
        p.normalize(currentFilePath) != p.normalize(targetPath);
    if (needsFileMove) {
      // Reject if a distinct file/entry already exists at targetPath (including
      // case-only renames like `main` -> `Main` on case-sensitive filesystems).
      final bool targetExists =
          FileSystemEntity.typeSync(targetPath) !=
          FileSystemEntityType.notFound;
      if (targetExists && !_isSameFile(currentFilePath, targetPath)) {
        setState(() => _errorText = context.l10n.walletNameAlreadyExists);
        return;
      }
      final Directory walletDir = Directory(dir);
      if (walletDir.existsSync()) {
        final String targetLower = targetName.toLowerCase();
        try {
          await for (final FileSystemEntity entity in walletDir.list()) {
            if (p.basename(entity.path).toLowerCase() == targetLower &&
                !_isSameFile(currentFilePath, entity.path)) {
              if (mounted) {
                setState(
                  () => _errorText = context.l10n.walletNameAlreadyExists,
                );
              }
              return;
            }
          }
        } on FileSystemException {
          // Proceed to rename if directory listing fails.
        }
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    // Capture the original metadata snapshot before moving the keystore or
    // mutating preferences, and retain it across retries until either
    // migration completes or full metadata + file rollback succeeds.
    _pendingMetadataSnapshot ??= WalletUtils.snapshotRenameMetadata(oldPath);
    final String? previousMovedPath = _movedFilePath;
    bool movedInThisAttempt = false;
    bool metadataRollbackComplete = true;
    try {
      if (needsFileMove) {
        await File(currentFilePath).rename(targetPath);
        _movedFilePath = targetPath;
        movedInThisAttempt = true;
      }
      await WalletUtils.migrateFailedUnlockAttemptsOnRename(
        oldPath,
        targetPath,
        snapshot: _pendingMetadataSnapshot,
        onRollbackCompleted: ({required bool rollbackComplete}) {
          metadataRollbackComplete = rollbackComplete;
        },
      );
      if (previousMovedPath != null &&
          p.normalize(previousMovedPath) != p.normalize(targetPath) &&
          p.normalize(previousMovedPath) != p.normalize(oldPath)) {
        try {
          await WalletUtils.clearFailedUnlockAttemptsForWallet(
            previousMovedPath,
          );
        } on Object {
          // Best-effort cleanup of intermediate target metadata.
        }
      }
      _movedFilePath = null;
      _pendingMetadataSnapshot = null;
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      String errorMessage = e.toString();
      bool fileRollbackComplete = !movedInThisAttempt;
      if (movedInThisAttempt && metadataRollbackComplete) {
        // Use no-replace semantics for rollback: never overwrite a keystore
        // that appeared at currentFilePath while preference writes were
        // pending.
        final bool rollbackPathOccupied =
            FileSystemEntity.typeSync(currentFilePath, followLinks: false) !=
                FileSystemEntityType.notFound &&
            !_isSameFile(targetPath, currentFilePath);
        if (rollbackPathOccupied) {
          fileRollbackComplete = false;
          if (mounted) {
            errorMessage =
                '${context.l10n.walletNameAlreadyExists} ($errorMessage)';
          }
        } else {
          try {
            await File(targetPath).rename(currentFilePath);
            fileRollbackComplete = true;
            _movedFilePath =
                p.normalize(currentFilePath) == p.normalize(oldPath)
                ? null
                : currentFilePath;
          } on Object {
            fileRollbackComplete = false;
            // Leave _movedFilePath at targetPath so a retry resumes metadata
            // migration without failing on the missing source file.
          }
        }
      }
      if (metadataRollbackComplete &&
          fileRollbackComplete &&
          _movedFilePath == null) {
        _pendingMetadataSnapshot = null;
      }
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorText = errorMessage;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final String? validationError = _validateName(context, _nameCtrl.text);
    final bool canSave = !_isSaving && validationError == null;
    return SyriusModalShell(
      title: context.l10n.renameWallet,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: _isSaving
              ? null
              : () => Navigator.of(context).pop(_movedFilePath != null),
        ),
        SyriusGradientButton(
          label: context.l10n.confirm,
          height: 36,
          isLoading: _isSaving,
          onPressed: canSave ? () => unawaited(_submit()) : null,
        ),
      ],
      child: TextField(
        controller: _nameCtrl,
        autofocus: true,
        enabled: !_isSaving,
        onChanged: (_) => setState(() => _errorText = null),
        onSubmitted: (_) {
          if (canSave) {
            unawaited(_submit());
          }
        },
        decoration: InputDecoration(
          hintText: context.l10n.walletName,
          errorText: _errorText ?? validationError,
        ),
      ),
    );
  }
}

class _ConnectWalletLinkDialog extends StatefulWidget {
  const _ConnectWalletLinkDialog({required this.pairBloc});

  final WalletConnectPairBloc pairBloc;

  @override
  State<_ConnectWalletLinkDialog> createState() =>
      _ConnectWalletLinkDialogState();
}

class _ConnectWalletLinkDialogState extends State<_ConnectWalletLinkDialog> {
  late final TextEditingController _uriController;
  final ScreenCapturer _screenCapturer = ScreenCapturer.instance;
  bool _isScanning = false;
  String? _inlineError;
  late int _initialSuccessCount;
  late String _lastObservedText;
  int _inputRevision = 0;
  int? _submittedInputRevision;

  @override
  void initState() {
    super.initState();
    _initialSuccessCount = widget.pairBloc.state.successCount;
    final String? initialUri = kLastWalletConnectUriNotifier.value;
    _uriController = TextEditingController(text: initialUri ?? '');
    _lastObservedText = _uriController.text;
    if (initialUri != null && initialUri.isNotEmpty) {
      kLastWalletConnectUriNotifier.value = null;
    }
    _uriController.addListener(_onUriTextChanged);
    kLastWalletConnectUriNotifier.addListener(_onExternalUriChanged);
  }

  void _onUriTextChanged() {
    final String currentText = _uriController.text;
    if (currentText != _lastObservedText) {
      _lastObservedText = currentText;
      _inputRevision++;
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _onExternalUriChanged() {
    final String? incoming = kLastWalletConnectUriNotifier.value;
    if (incoming == null || incoming.isEmpty || !mounted) {
      return;
    }
    kLastWalletConnectUriNotifier.value = null;
    setState(() {
      _uriController.text = incoming;
      _inlineError = null;
    });
  }

  @override
  void dispose() {
    kLastWalletConnectUriNotifier.removeListener(_onExternalUriChanged);
    _uriController
      ..removeListener(_onUriTextChanged)
      ..dispose();
    super.dispose();
  }

  void _dispatchPair(String rawUri) {
    if (_submittedInputRevision != null ||
        widget.pairBloc.state.status == WalletConnectPairStatus.loading) {
      return;
    }
    _submittedInputRevision = _inputRevision;
    setState(() => _inlineError = null);
    widget.pairBloc.add(
      WalletConnectPairRequested(rawUri: rawUri, isWindows: Platform.isWindows),
    );
  }

  Future<void> _onScanScreenPressed() async {
    if (_isScanning) {
      return;
    }
    setState(() {
      _isScanning = true;
      _inlineError = null;
    });
    File? imageFile;
    bool windowMinimized = false;
    bool windowRestored = false;

    Future<void> ensureWindowVisible() async {
      if (!windowMinimized || windowRestored) {
        return;
      }
      windowRestored = true;
      try {
        await windowManager.restore();
      } on Object catch (_) {}
      try {
        await windowManager.show();
      } on Object catch (_) {}
    }

    try {
      if (Platform.isMacOS) {
        final bool allowed = await _screenCapturer.isAccessAllowed();
        if (!allowed) {
          await _screenCapturer.requestAccess();
          if (mounted) {
            setState(
              () =>
                  _inlineError = context.l10n.screenRecordingPermissionRequired,
            );
          }
          return;
        }
      }
      await windowManager.minimize();
      windowMinimized = true;

      final Directory wcDir = Directory(
        p.join(znnDefaultPaths.cache.path, walletConnectDirName),
      );
      if (!wcDir.existsSync()) {
        wcDir.createSync(recursive: true);
      }
      final String screenshotName =
          'screenshot-${DateTime.now().millisecondsSinceEpoch}.png';
      imageFile = await File(
        p.join(wcDir.absolute.path, screenshotName),
      ).create();

      final CapturedData? capturedData = await _screenCapturer.capture(
        imagePath: imageFile.absolute.path,
      );
      await ensureWindowVisible();
      if (!mounted) {
        return;
      }
      if (capturedData == null) {
        setState(() => _inlineError = context.l10n.userQrScanCanceled);
        return;
      }

      final String imagePath = imageFile.absolute.path;
      final String? decodedText = await decodeQrCodeFromPngFileInIsolate(
        imagePath,
      );
      if (!mounted) {
        return;
      }
      if (decodedText == null) {
        setState(
          () => _inlineError = context.l10n.pleaseScanValidWalletConnectQr,
        );
        return;
      }

      final String? wcUri = extractWalletConnectUri(
        decodedText,
        isWindows: Platform.isWindows,
      );
      if (wcUri == null) {
        setState(
          () => _inlineError = context.l10n.pleaseScanValidWalletConnectQr,
        );
        return;
      }
      _uriController.text = wcUri;
      _dispatchPair(wcUri);
    } on Object catch (e) {
      await ensureWindowVisible();
      if (mounted) {
        setState(() => _inlineError = e.toString());
      }
    } finally {
      await ensureWindowVisible();
      if (imageFile != null && imageFile.existsSync()) {
        try {
          imageFile.deleteSync();
        } on Object catch (_) {}
      }
      if (mounted) {
        setState(() => _isScanning = false);
      }
    }
  }

  Future<void> _onCameraScanPressed() async {
    final String? scannedUri = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const _SettingsCameraScannerPage(),
      ),
    );
    if (scannedUri == null || !mounted) {
      return;
    }
    setState(() {
      _uriController.text = scannedUri;
      _inlineError = null;
    });
    _dispatchPair(scannedUri);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocProvider<WalletConnectPairBloc>.value(
      value: widget.pairBloc,
      child: BlocConsumer<WalletConnectPairBloc, WalletConnectPairState>(
        listenWhen:
            (WalletConnectPairState previous, WalletConnectPairState current) =>
                previous.successCount != current.successCount ||
                (current.error != null &&
                    previous.errorCount != current.errorCount),
        listener: (BuildContext context, WalletConnectPairState state) {
          if (state.successCount > _initialSuccessCount && mounted) {
            final bool matchesSubmittedInput =
                _submittedInputRevision == _inputRevision;
            _submittedInputRevision = null;
            _initialSuccessCount = state.successCount;
            if (matchesSubmittedInput) {
              _uriController.clear();
              Navigator.of(context).pop();
            }
          } else if (state.status == WalletConnectPairStatus.failure) {
            _submittedInputRevision = null;
            if (state.error != null && mounted) {
              setState(() => _inlineError = state.error.toString());
            }
          }
        },
        builder: (BuildContext context, WalletConnectPairState state) {
          final bool isPairing =
              state.status == WalletConnectPairStatus.loading;
          final bool isBusy = isPairing || _isScanning;
          final bool valid =
              extractWalletConnectUri(
                _uriController.text,
                isWindows: Platform.isWindows,
              ) !=
              null;

          return SyriusModalShell(
            title: context.l10n.connectByLink,
            actions: <Widget>[
              SyriusPillButton(
                label: context.l10n.cancel,
                onPressed: isBusy ? null : () => Navigator.of(context).pop(),
              ),
              SyriusGradientButton(
                label: context.l10n.connect,
                height: 36,
                isLoading: isPairing,
                onPressed: valid && !isBusy
                    ? () => _dispatchPair(_uriController.text)
                    : null,
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  controller: _uriController,
                  autofocus: true,
                  enabled: !isBusy,
                  onChanged: (_) => setState(() => _inlineError = null),
                  onSubmitted: (_) {
                    if (valid && !isBusy) {
                      _dispatchPair(_uriController.text);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: context.l10n.walletConnectUri,
                    suffixIcon: PasteContentButton(
                      controller: _uriController,
                      onPasted: (_) => setState(() => _inlineError = null),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    SyriusPillButton(
                      label: context.l10n.scanQr,
                      icon: Icons.qr_code_scanner_rounded,
                      compact: true,
                      isLoading: _isScanning,
                      onPressed: isBusy
                          ? null
                          : () => unawaited(_onScanScreenPressed()),
                    ),
                    if (Platform.isMacOS)
                      SyriusPillButton(
                        label: context.l10n.cameraQrScanner,
                        icon: Icons.camera_alt_outlined,
                        compact: true,
                        onPressed: isBusy
                            ? null
                            : () => unawaited(_onCameraScanPressed()),
                      ),
                  ],
                ),
                if (_inlineError != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.errorSurface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: tokens.errorBorder),
                    ),
                    child: Text(
                      _inlineError!,
                      style: TextStyle(fontSize: 12, color: tokens.error),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SettingsCameraScannerPage extends StatefulWidget {
  const _SettingsCameraScannerPage();

  @override
  State<_SettingsCameraScannerPage> createState() =>
      _SettingsCameraScannerPageState();
}

class _SettingsCameraScannerPageState
    extends State<_SettingsCameraScannerPage> {
  final AiBarcodeScannerController _controller = AiBarcodeScannerController(
    facing: CameraFacing.front,
  );
  bool _detected = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _extractFromCapture(BarcodeCapture capture) {
    return extractWalletConnectUriFromBarcodes(
      capture.barcodes.map(
        (Barcode barcode) => barcode.rawValue ?? barcode.displayValue,
      ),
      isWindows: Platform.isWindows,
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return AiBarcodeScanner(
      controller: _controller,
      validator: (BarcodeCapture capture) =>
          _extractFromCapture(capture) != null,
      onDetect: (BarcodeCapture capture) {
        if (_detected) {
          return;
        }
        final String? wcUri = _extractFromCapture(capture);
        if (wcUri == null) {
          return;
        }
        _detected = true;
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop(wcUri);
        }
      },
      errorBuilder: (BuildContext errorContext, MobileScannerException error) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(Icons.videocam_off_outlined, size: 32, color: tokens.error),
              const SizedBox(height: 12),
              Text(
                error.errorCode.localizedMessage(errorContext.l10n),
                style: TextStyle(fontSize: 13, color: tokens.textPrimary),
              ),
            ],
          ),
        );
      },
    );
  }
}
