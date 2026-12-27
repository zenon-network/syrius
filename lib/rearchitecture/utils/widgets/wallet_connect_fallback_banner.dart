import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';

/// Displays a warning banner whenever WalletConnect's secure store has fallen
/// back to plaintext storage, with an action to retry migrating keys back to
/// the OS keychain.
class WalletConnectFallbackBanner extends StatefulWidget {
  /// Creates a [WalletConnectFallbackBanner].
  const WalletConnectFallbackBanner({this.service, super.key});

  /// Optional WalletConnect service override (defaults to
  /// `sl<IWeb3WalletService>()`).
  final IWeb3WalletService? service;

  @override
  State<WalletConnectFallbackBanner> createState() =>
      _WalletConnectFallbackBannerState();
}

enum _BannerMode {
  hidden,
  plaintextFallback,
  pendingKeychainCleanup,
  pausedLegacyKeychainImport,
}

class _WalletConnectFallbackBannerState
    extends State<WalletConnectFallbackBanner> {
  bool _retrying = false;
  String? _statusMessage;
  IWeb3WalletService? _boundService;
  ValueListenable<bool>? _boundFallbackListenable;
  ValueListenable<bool>? _boundPendingDeletionListenable;
  ValueListenable<bool>? _boundPausedLegacyImportListenable;
  _BannerMode _lastBannerMode = _BannerMode.hidden;
  int _bindingGeneration = 0;

  IWeb3WalletService? _resolveService() {
    if (widget.service != null) {
      return widget.service;
    }
    return sl.isRegistered<IWeb3WalletService>()
        ? sl<IWeb3WalletService>()
        : null;
  }

  _BannerMode get _currentBannerMode {
    if (_boundFallbackListenable?.value ?? false) {
      return _BannerMode.plaintextFallback;
    }
    if (_boundPendingDeletionListenable?.value ?? false) {
      return _BannerMode.pendingKeychainCleanup;
    }
    if (_boundPausedLegacyImportListenable?.value ?? false) {
      return _BannerMode.pausedLegacyKeychainImport;
    }
    return _BannerMode.hidden;
  }

  @override
  void initState() {
    super.initState();
    _bindListenables(_resolveService());
  }

  @override
  void didUpdateWidget(covariant WalletConnectFallbackBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindListenables(_resolveService());
  }

  @override
  void dispose() {
    _unbindListenables();
    super.dispose();
  }

  void _bindListenables(IWeb3WalletService? service) {
    final ValueListenable<bool>? nextFallback =
        service?.isUsingInsecureFallbackStorage;
    final ValueListenable<bool>? nextPending =
        service?.hasPendingKeychainKeyDeletion;
    final ValueListenable<bool>? nextPausedImport =
        service?.hasPausedLegacyKeychainImport;
    if (identical(_boundService, service) &&
        identical(_boundFallbackListenable, nextFallback) &&
        identical(_boundPendingDeletionListenable, nextPending) &&
        identical(_boundPausedLegacyImportListenable, nextPausedImport)) {
      return;
    }
    _unbindListenables();
    _bindingGeneration++;
    _retrying = false;
    _statusMessage = null;
    _boundService = service;
    _boundFallbackListenable = nextFallback;
    _boundPendingDeletionListenable = nextPending;
    _boundPausedLegacyImportListenable = nextPausedImport;
    _boundFallbackListenable?.addListener(_onListenableChanged);
    _boundPendingDeletionListenable?.addListener(_onListenableChanged);
    _boundPausedLegacyImportListenable?.addListener(_onListenableChanged);
    _lastBannerMode = _currentBannerMode;
  }

  void _unbindListenables() {
    _boundFallbackListenable?.removeListener(_onListenableChanged);
    _boundPendingDeletionListenable?.removeListener(_onListenableChanged);
    _boundPausedLegacyImportListenable?.removeListener(_onListenableChanged);
    _boundService = null;
    _boundFallbackListenable = null;
    _boundPendingDeletionListenable = null;
    _boundPausedLegacyImportListenable = null;
    _lastBannerMode = _BannerMode.hidden;
  }

  void _onListenableChanged() {
    if (!mounted) {
      return;
    }
    final _BannerMode nextMode = _currentBannerMode;
    final bool modeChanged = nextMode != _lastBannerMode;
    _lastBannerMode = nextMode;
    setState(() {
      if (modeChanged) {
        _statusMessage = null;
      }
    });
  }

  Future<void> _onRetryPressed(
    IWeb3WalletService service, {
    required _BannerMode mode,
  }) async {
    if (_retrying) {
      return;
    }
    final int capturedGeneration = _bindingGeneration;
    setState(() {
      _retrying = true;
      _statusMessage = null;
    });
    try {
      final bool restored = mode == _BannerMode.pausedLegacyKeychainImport
          ? await service.retryLegacyKeychainImport()
          : await service.retrySecureStorage();
      if (!mounted || capturedGeneration != _bindingGeneration) {
        return;
      }
      final _BannerMode nextMode = _currentBannerMode;
      setState(() {
        _retrying = false;
        _statusMessage = nextMode == _BannerMode.hidden
            ? null
            : restored
            ? switch (mode) {
                _BannerMode.plaintextFallback =>
                  context.l10n.osKeychainRestored,
                _BannerMode.pendingKeychainCleanup =>
                  context.l10n.osKeychainCleanupCompleted,
                _BannerMode.pausedLegacyKeychainImport =>
                  context.l10n.legacyKeychainImportCompleted,
                _BannerMode.hidden => null,
              }
            : switch (nextMode) {
                _BannerMode.plaintextFallback =>
                  context.l10n.osKeychainStillUnavailable,
                _BannerMode.pendingKeychainCleanup =>
                  context.l10n.osKeychainCleanupStillIncomplete,
                _BannerMode.pausedLegacyKeychainImport =>
                  context.l10n.legacyKeychainImportStillPaused,
                _BannerMode.hidden => null,
              };
      });
    } on Object {
      if (!mounted || capturedGeneration != _bindingGeneration) {
        return;
      }
      final _BannerMode nextMode = _currentBannerMode;
      setState(() {
        _retrying = false;
        _statusMessage = switch (nextMode) {
          _BannerMode.plaintextFallback =>
            context.l10n.osKeychainStillUnavailable,
          _BannerMode.pendingKeychainCleanup =>
            context.l10n.osKeychainCleanupStillIncomplete,
          _BannerMode.pausedLegacyKeychainImport =>
            context.l10n.legacyKeychainImportStillPaused,
          _BannerMode.hidden => null,
        };
      });
    }
  }

  Widget _buildRetryButtonContent(
    BuildContext context,
    Color accentColor,
    _BannerMode mode,
  ) {
    if (!_retrying) {
      return Text(
        mode == _BannerMode.pausedLegacyKeychainImport
            ? context.l10n.retryLegacyImport
            : context.l10n.retryOsKeychain,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          key: const Key('wc_retry_os_keychain_spinner'),
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2, color: accentColor),
        ),
        const SizedBox(width: 8),
        Text(context.l10n.retrying),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final IWeb3WalletService? service = _resolveService();
    _bindListenables(service);
    final ValueListenable<bool>? fallbackListenable = _boundFallbackListenable;
    final ValueListenable<bool>? pendingDeletionListenable =
        _boundPendingDeletionListenable;
    final ValueListenable<bool>? pausedLegacyImportListenable =
        _boundPausedLegacyImportListenable;
    if (service == null ||
        (fallbackListenable == null &&
            pendingDeletionListenable == null &&
            pausedLegacyImportListenable == null)) {
      return const SizedBox.shrink();
    }

    final _BannerMode mode = _currentBannerMode;
    if (mode == _BannerMode.hidden) {
      return const SizedBox.shrink();
    }
    const Color warningColor = Colors.orange;
    final String title = switch (mode) {
      _BannerMode.plaintextFallback => context.l10n.osKeychainUnavailable,
      _BannerMode.pendingKeychainCleanup =>
        context.l10n.osKeychainCleanupPending,
      _BannerMode.pausedLegacyKeychainImport =>
        context.l10n.legacyKeychainImportPaused,
      _BannerMode.hidden => '',
    };
    final String details = switch (mode) {
      _BannerMode.plaintextFallback =>
        context.l10n.sessionKeysStoredUnencrypted,
      _BannerMode.pendingKeychainCleanup =>
        context.l10n.pendingWalletConnectKeychainCleanup,
      _BannerMode.pausedLegacyKeychainImport =>
        context.l10n.legacyKeychainImportPausedDetails,
      _BannerMode.hidden => '',
    };
    return Container(
      key: const Key('wc_insecure_fallback_banner'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warningColor.withValues(alpha: 0.12),
        border: Border.all(color: warningColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: warningColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: warningColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(details),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('wc_retry_os_keychain_button'),
              onPressed: _retrying
                  ? null
                  : () => _onRetryPressed(service, mode: mode),
              child: _buildRetryButtonContent(context, warningColor, mode),
            ),
          ),
          if (_statusMessage != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              _statusMessage!,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ],
      ),
    );
  }
}
