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

class _WalletConnectFallbackBannerState
    extends State<WalletConnectFallbackBanner> {
  bool _retrying = false;
  String? _statusMessage;

  IWeb3WalletService? _resolveService() {
    if (widget.service != null) {
      return widget.service;
    }
    return sl.isRegistered<IWeb3WalletService>()
        ? sl<IWeb3WalletService>()
        : null;
  }

  Future<void> _onRetryPressed(
    IWeb3WalletService service, {
    required bool wasPlaintextFallback,
  }) async {
    if (_retrying) {
      return;
    }
    setState(() {
      _retrying = true;
      _statusMessage = null;
    });
    try {
      final bool restored = await service.retrySecureStorage();
      if (!mounted) {
        return;
      }
      final bool nowUsingFallback =
          service.isUsingInsecureFallbackStorage?.value ?? wasPlaintextFallback;
      setState(() {
        _retrying = false;
        _statusMessage = restored
            ? (wasPlaintextFallback
                  ? context.l10n.osKeychainRestored
                  : context.l10n.osKeychainCleanupCompleted)
            : (nowUsingFallback
                  ? context.l10n.osKeychainStillUnavailable
                  : context.l10n.osKeychainCleanupStillIncomplete);
      });
    } on Object {
      if (!mounted) {
        return;
      }
      final bool nowUsingFallback =
          service.isUsingInsecureFallbackStorage?.value ?? wasPlaintextFallback;
      setState(() {
        _retrying = false;
        _statusMessage = nowUsingFallback
            ? context.l10n.osKeychainStillUnavailable
            : context.l10n.osKeychainCleanupStillIncomplete;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final IWeb3WalletService? service = _resolveService();
    final ValueListenable<bool>? fallbackListenable =
        service?.isUsingInsecureFallbackStorage;
    final ValueListenable<bool>? pendingDeletionListenable =
        service?.hasPendingKeychainKeyDeletion;
    if (service == null ||
        (fallbackListenable == null && pendingDeletionListenable == null)) {
      return const SizedBox.shrink();
    }

    final Listenable mergedListenable = Listenable.merge(<Listenable?>[
      fallbackListenable,
      pendingDeletionListenable,
    ]);

    return ListenableBuilder(
      listenable: mergedListenable,
      builder: (BuildContext context, Widget? child) {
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
                    child: Text(context.l10n.retryOsKeychain),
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
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
