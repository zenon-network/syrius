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

  Future<void> _onRetryPressed(IWeb3WalletService service) async {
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
      setState(() {
        _retrying = false;
        _statusMessage = restored
            ? context.l10n.osKeychainRestored
            : context.l10n.osKeychainStillUnavailable;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _retrying = false;
        _statusMessage = context.l10n.osKeychainStillUnavailable;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final IWeb3WalletService? service = _resolveService();
    final ValueListenable<bool>? listenable =
        service?.isUsingInsecureFallbackStorage;
    if (service == null || listenable == null) {
      return const SizedBox.shrink();
    }

    return ValueListenableBuilder<bool>(
      valueListenable: listenable,
      builder: (BuildContext context, bool usingFallback, Widget? child) {
        if (!usingFallback) {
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
                      context.l10n.osKeychainUnavailable,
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
                        : () => _onRetryPressed(service),
                    child: Text(context.l10n.retryOsKeychain),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(context.l10n.sessionKeysStoredUnencrypted),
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
