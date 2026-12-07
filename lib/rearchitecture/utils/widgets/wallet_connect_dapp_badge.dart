import 'package:flutter/material.dart';

/// Privacy-preserving local monogram badge for WalletConnect peers.
///
/// Renders a deterministic initials emblem without issuing third-party network
/// image fetches, preventing dApp metadata `icons` URLs from leaking the
/// user's IP address or probing LAN/private hosts before approval.
class WalletConnectDAppBadge extends StatelessWidget {
  /// Creates a [WalletConnectDAppBadge] for [dAppName].
  const WalletConnectDAppBadge({
    required this.dAppName,
    this.size = 56,
    super.key,
  });

  /// Display name of the WalletConnect peer.
  final String dAppName;

  /// Diameter of the circular badge.
  final double size;

  static String _initialsFor(String rawName) {
    final List<String> words = rawName
        .trim()
        .split(RegExp(r'\s+'))
        .where((String w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) {
      return 'WC';
    }
    if (words.length == 1) {
      final String first = words.first;
      return (first.length >= 2 ? first.substring(0, 2) : first).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final String initials = _initialsFor(dAppName);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: dAppName,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.primary.withValues(alpha: 0.14),
          border: Border.all(
            color: scheme.primary.withValues(alpha: 0.45),
            width: 1.5,
          ),
        ),
        child: Text(
          initials,
          style: TextStyle(
            fontSize: size * 0.36,
            fontWeight: FontWeight.w700,
            color: scheme.primary,
            letterSpacing: 0.5,
          ),
        ),
      ),
    );
  }
}
