import 'package:flutter/widgets.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

/// Returns the effective mobile auto-lock timeout in minutes, clamping
/// `null`, `0` (desktop's "On close" sentinel), or negative values to
/// [kMobileAutoLockWalletDefaultIntervalMinutes] so mobile never silently
/// disables auto-locking.
int effectiveMobileAutoLockMinutes(int? autoLockMinutes) {
  if (autoLockMinutes == null || autoLockMinutes <= 0) {
    return kMobileAutoLockWalletDefaultIntervalMinutes;
  }
  return autoLockMinutes;
}

/// Pure policy determining whether the wallet must auto-lock when returning
/// from the mobile background state.
bool shouldAutoLockOnAppResume({
  required DateTime? backgroundedAt,
  required DateTime resumedAt,
  required int? autoLockMinutes,
  required bool isWalletLocked,
  required bool hasActiveIncomingSwaps,
}) {
  if (isWalletLocked || hasActiveIncomingSwaps || backgroundedAt == null) {
    return false;
  }
  if (resumedAt.isBefore(backgroundedAt)) {
    return false;
  }
  final int effectiveMinutes = effectiveMobileAutoLockMinutes(autoLockMinutes);
  return resumedAt.difference(backgroundedAt) >=
      Duration(minutes: effectiveMinutes);
}

/// Pure policy determining whether the Flutter-level privacy curtain should
/// obscure wallet contents for the current [AppLifecycleState].
///
/// When [resumeEvaluationPending] is `true`, the curtain remains up on
/// [AppLifecycleState.resumed] until asynchronous auto-lock evaluation finishes
/// so unlocked balances never flash before locking.
bool shouldShowPrivacyCurtainForLifecycle({
  required AppLifecycleState state,
  required bool isMobile,
  required bool privacyScreenEnabled,
  bool resumeEvaluationPending = false,
}) {
  if (!isMobile) {
    return false;
  }
  if (resumeEvaluationPending && state == AppLifecycleState.resumed) {
    return true;
  }
  if (!privacyScreenEnabled) {
    return false;
  }
  return state == AppLifecycleState.inactive ||
      state == AppLifecycleState.hidden ||
      state == AppLifecycleState.paused;
}
