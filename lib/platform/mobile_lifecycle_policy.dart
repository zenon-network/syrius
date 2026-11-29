import 'package:flutter/widgets.dart';

/// Pure policy determining whether the wallet must auto-lock when returning
/// from the mobile background state.
bool shouldAutoLockOnAppResume({
  required DateTime? backgroundedAt,
  required DateTime resumedAt,
  required int autoLockMinutes,
  required bool isWalletLocked,
  required bool hasActiveIncomingSwaps,
}) {
  if (isWalletLocked ||
      hasActiveIncomingSwaps ||
      backgroundedAt == null ||
      autoLockMinutes <= 0) {
    return false;
  }
  if (resumedAt.isBefore(backgroundedAt)) {
    return false;
  }
  return resumedAt.difference(backgroundedAt) >=
      Duration(minutes: autoLockMinutes);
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
