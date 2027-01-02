import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform_capabilities.dart';

/// Deletes Keychain items left behind by an earlier installation on iOS.
///
/// iOS removes an app's files when it is deleted but keeps its Keychain items,
/// so a saved Face ID credential or WalletConnect key would otherwise outlive
/// the wallet it belongs to. Every item Syrius stores belongs to a wallet file,
/// so the items are only deleted when [walletDirectory] is empty. If the
/// directory cannot be read, nothing is deleted.
///
/// Returns whether the items were deleted. Failures are logged and retried on
/// the next start, for as long as there is still no wallet.
Future<bool> clearLeftoverIosKeychainItems({
  required PlatformCapabilities capabilities,
  required Directory walletDirectory,
  FlutterSecureStorage storage = const FlutterSecureStorage(),
}) async {
  if (!capabilities.isIOS) {
    return false;
  }
  try {
    if (!await walletDirectory.list(followLinks: false).isEmpty) {
      return false;
    }
    await storage.deleteAll();
    return true;
  } on Object catch (error, stackTrace) {
    Logger(
      'IosKeychainCleanup',
    ).warning('Failed to clear leftover Keychain items', error, stackTrace);
    return false;
  }
}
