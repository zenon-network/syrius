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

enum _BannerMode { hidden, plaintextFallback, pendingKeychainCleanup }

class _WalletConnectFallbackBannerState
    extends State<WalletConnectFallbackBanner> {
  bool _retrying = false;
  String? _statusMessage;
  IWeb3WalletService? _boundService;
  ValueListenable<bool>? _boundFallbackListenable;
  ValueListenable<bool>? _boundPendingDeletionListenable;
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
    if (identical(_boundService, service) &&
        identical(_boundFallbackListenable, nextFallback) &&
        identical(_boundPendingDeletionListenable, nextPending)) {
      return;
    }
    _unbindListenables();
    _bindingGeneration++;
    _retrying = false;
    _statusMessage = null;
    _boundService = service;
    _boundFallbackListenable = nextFallback;
    _boundPendingDeletionListenable = nextPending;
    _boundFallbackListenable?.addListener(_onListenableChanged);
    _boundPendingDeletionListenable?.addListener(_onListenableChanged);
    _lastBannerMode = _currentBannerMode;
  }

  void _unbindListenables() {
    _boundFallbackListenable?.removeListener(_onListenableChanged);
    _boundPendingDeletionListenable?.removeListener(_onListenableChanged);
    _boundService = null;
    _boundFallbackListenable = null;
    _boundPendingDeletionListenable = null;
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
    required bool wasPlaintextFallback,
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
      final bool restored = await service.retrySecureStorage();
      if (!mounted || capturedGeneration != _bindingGeneration) {
        return;
      }
      final bool nowUsingFallback =
          service.isUsingInsecureFallbackStorage?.value ?? wasPlaintextFallback;
      final bool nowPendingKeyDeletion =
          !nowUsingFallback &&
          (service.hasPendingKeychainKeyDeletion?.value ?? false);
      final bool stillActive = nowUsingFallback || nowPendingKeyDeletion;
      setState(() {
        _retrying = false;
        _statusMessage = !stillActive
            ? null
            : restored
            ? (wasPlaintextFallback
                  ? context.l10n.osKeychainRestored
                  : context.l10n.osKeychainCleanupCompleted)
            : (nowUsingFallback
                  ? context.l10n.osKeychainStillUnavailable
                  : context.l10n.osKeychainCleanupStillIncomplete);
      });
    } on Object {
      if (!mounted || capturedGeneration != _bindingGeneration) {
        return;
      }
      final bool nowUsingFallback =
          service.isUsingInsecureFallbackStorage?.value ?? wasPlaintextFallback;
      final bool nowPendingKeyDeletion =
          !nowUsingFallback &&
          (service.hasPendingKeychainKeyDeletion?.value ?? false);
      final bool stillActive = nowUsingFallback || nowPendingKeyDeletion;
      setState(() {
        _retrying = false;
        _statusMessage = !stillActive
            ? null
            : nowUsingFallback
            ? context.l10n.osKeychainStillUnavailable
            : context.l10n.osKeychainCleanupStillIncomplete;
      });
    }
  }

  Widget _buildRetryButtonContent(BuildContext context, Color accentColor) {
    if (!_retrying) {
      return Text(context.l10n.retryOsKeychain);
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
    if (service == null ||
        (fallbackListenable == null && pendingDeletionListenable == null)) {
      return const SizedBox.shrink();
    }

    final bool usingFallback = fallbackListenable?.value ?? false;
    final bool pendingKeyDeletion =
        !usingFallback && (pendingDeletionListenable?.value ?? false);
    if (!usingFallback && !pendingKeyDeletion) {
      return const SizedBox.shrink();
    }
    const Color warningColor = Colors.orange;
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
            children: <Widget>[
              const Icon(
                Icons.warning_amber_rounded,
                color: warningColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  usingFallback
                      ? context.l10n.osKeychainUnavailable
                      : context.l10n.osKeychainCleanupPending,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: warningColor,
                  ),
                ),
              ),
              TextButton(
                key: const Key('wc_retry_os_keychain_button'),
                onPressed: _retrying
                    ? null
                    : () => _onRetryPressed(
                        service,
                        wasPlaintextFallback: usingFallback,
                      ),
                child: _buildRetryButtonContent(context, warningColor),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            usingFallback
                ? context.l10n.sessionKeysStoredUnencrypted
                : context.l10n.pendingWalletConnectKeychainCleanup,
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
