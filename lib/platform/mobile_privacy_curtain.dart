import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_colors.dart';

/// Full-screen privacy overlay shown on mobile when the app enters the
/// inactive/background switcher state so balances and seed phrases never leak.
class MobilePrivacyCurtain extends StatelessWidget {
  /// Creates a [MobilePrivacyCurtain].
  const MobilePrivacyCurtain({
    required this.visible,
    required this.child,
    super.key,
  });

  /// Whether the privacy curtain is currently obscuring [child].
  final bool visible;

  /// Underlying application tree.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Always keep [child] mounted at index 0 of the same [Stack] so toggling
    // [visible] never unmounts/remounts the app subtree or drops state.
    // Wrap [child] in [ExcludeSemantics] so screen readers cannot expose
    // masked balances or seed words while the privacy curtain is visible.
    return Stack(
      textDirection: TextDirection.ltr,
      children: <Widget>[
        ExcludeSemantics(excluding: visible, child: child),
        if (visible)
          Positioned.fill(
            key: const Key('mobile_privacy_curtain'),
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.znnColor.withValues(alpha: 0.75),
                          width: 2,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.lock_outline_rounded,
                        color: AppColors.znnColor,
                        size: 28,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'S  Y  R  I  U  S',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 16,
                        letterSpacing: 6,
                        fontWeight: FontWeight.w500,
                        color: Colors.white70,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
