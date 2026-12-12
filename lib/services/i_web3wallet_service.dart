import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:reown_walletkit/reown_walletkit.dart';

/// Outcome of WalletConnect storage and Keychain cleanup (wallet-scoped OS
/// keychain entries, legacy plaintext `SharedPreferences`, and macOS
/// `login.keychain-db` entries) during [IWeb3WalletService.deleteWalletStore]
/// or [IWeb3WalletService.purgeAllWalletStores].
enum LegacyWalletConnectCleanupStatus {
  /// Every required WalletConnect cleanup step completed cleanly.
  completed,

  /// One or more OS keychain cleanup steps did not finish immediately, but
  /// every unfinished retry target was durably persisted on disk so future
  /// launches will finish cleanup.
  durableRetryRecorded,

  /// Required cleanup failed and durable retry persistence also failed (or
  /// legacy plaintext preferences could not be scrubbed during targeted
  /// deletion), leaving cleanup tracked only in memory or pending plaintext
  /// scrub. Callers must keep ownership/retry state intact and keep wallet
  /// reset retryable.
  inMemoryRetryOnly,
}

/// Contract for the desktop WalletConnect v2 service.
abstract class IWeb3WalletService extends Disposable {
  /// Currently known WalletConnect pairings.
  abstract ValueNotifier<List<PairingInfo>> pairings;

  /// Currently active WalletConnect sessions.
  abstract ValueNotifier<List<SessionData>> sessions;

  /// Emits `true` when WalletConnect's secure store has fallen back to
  /// unencrypted storage because the OS keychain failed, or `null` when not
  /// backed by a fallback-capable store.
  ValueListenable<bool>? get isUsingInsecureFallbackStorage => null;

  /// Emits `true` when WalletConnect cleanup is still pending while plaintext
  /// fallback is inactive (regardless of the backing secure store), or `null`
  /// when an implementation does not expose this status.
  ValueListenable<bool>? get hasPendingKeychainKeyDeletion => null;

  /// Emits `true` when one-time macOS legacy login-Keychain transport key
  /// import was paused after an ambiguous authentication failure (`-25293`),
  /// preserving recoverable sessions for an explicit user retry, or `null`
  /// when not supported.
  ValueListenable<bool>? get hasPausedLegacyKeychainImport => null;

  /// Normalized identifier of the currently unlocked wallet's WalletConnect
  /// store, or `null` while locked.
  String? get activeWalletId => null;

  /// Normalized identifier of the wallet whose encrypted WalletConnect store
  /// failed to open non-fatally during [unlockForWallet] for the current
  /// session, or `null` when the store opened cleanly or the wallet is locked.
  ///
  /// Allows password rotation to distinguish a non-fatal store-init outage
  /// (where skipping WalletConnect rekey is safe) from a lock race (which must
  /// still fail closed).
  String? get unavailableStoreWalletId => null;

  /// Explicitly retries OS keychain access and migrates WalletConnect session
  /// keys back out of fallback storage.
  Future<bool> retrySecureStorage() async => true;

  /// Explicitly retries a paused one-time macOS legacy login-Keychain
  /// transport key import for the active wallet.
  Future<bool> retryLegacyKeychainImport() async => true;

  /// Opens the per-wallet encrypted WalletConnect store for [walletId] using
  /// [encryptionKey] and starts the WalletConnect client for that wallet.
  ///
  /// When [isSessionStillValid] is supplied and returns `false` before the
  /// unlock commits under the session lock, unlock aborts without mutating the
  /// active session.
  Future<void> unlockForWallet({
    required String walletId,
    required List<int> encryptionKey,
    bool allowLegacyPlaintextMigration = false,
    Directory? cacheDirectory,
    bool startBackgroundInit = true,
    bool Function()? isSessionStillValid,
  }) async {}

  /// Locks the active wallet's WalletConnect session, disconnecting the relay
  /// socket and zeroizing decrypted store keys in memory without deleting
  /// persisted pairings or sessions on disk.
  Future<void> lockWalletSession() async {}

  /// Permanently deletes all persisted WalletConnect data (encrypted local
  /// store and wallet-scoped OS keychain entries, if entitled) for [walletId].
  ///
  /// When [purgeLegacyLoginKeychain] is `true`, also scrubs legacy unscoped
  /// plaintext `SharedPreferences` entries and purges any pre-upgrade unscoped
  /// WalletConnect entries from macOS `login.keychain-db`.
  ///
  /// When [skipLocalStoreDeletion] is `true`, skips repeating local `.enc`
  /// file deletion (used when retrying after a prior attempt already deleted
  /// the local file but returned
  /// [LegacyWalletConnectCleanupStatus.inMemoryRetryOnly]).
  Future<LegacyWalletConnectCleanupStatus> deleteWalletStore(
    String walletId, {
    Directory? cacheDirectory,
    bool purgeLegacyLoginKeychain = false,
    bool skipLocalStoreDeletion = false,
  }) async => LegacyWalletConnectCleanupStatus.completed;

  /// Permanently deletes ALL per-wallet encrypted WalletConnect stores, legacy
  /// plaintext `SharedPreferences` entries, and WalletConnect-scoped OS
  /// keychain entries without starting the relay.
  ///
  /// Must ONLY be called when wallet reset has verified that no wallets
  /// survive on disk.
  ///
  /// Returns [LegacyWalletConnectCleanupStatus.inMemoryRetryOnly] when any
  /// unfinished OS keychain or legacy plaintext cleanup could not be persisted
  /// durably for restart-safe retry.
  Future<LegacyWalletConnectCleanupStatus> purgeAllWalletStores({
    Directory? cacheDirectory,
  }) async => LegacyWalletConnectCleanupStatus.completed;

  /// Phase 1 of 2-phase atomic password rotation for the active wallet's
  /// encrypted WalletConnect store.
  Future<void> beginRekeyActiveWalletStore({
    required List<int> oldEncryptionKey,
    required List<int> newEncryptionKey,
    String? expectedWalletId,
  }) async {}

  /// Rolls back an uncommitted [beginRekeyActiveWalletStore] call.
  Future<void> rollbackRekeyActiveWalletStore(
    List<int> oldEncryptionKey,
  ) async {}

  /// Commits a [beginRekeyActiveWalletStore] call after keystore persistence.
  Future<void> commitRekeyActiveWalletStore() async {}

  /// Creates the underlying WalletConnect client and subscribes to events.
  void create();

  /// Initializes the WalletConnect client and syncs stored pairings/sessions.
  Future<void> init();

  /// Registers all unlocked wallet addresses for the active Zenon chain ID.
  void registerAccountsIfNeeded();

  /// Returns the underlying [ReownWalletKit] instance.
  ReownWalletKit getWeb3Wallet();

  /// Initiates a WalletConnect pairing with the given [uri].
  Future<PairingInfo> pair(Uri uri);

  /// Activates an existing pairing by [topic].
  Future<void> activatePairing({required String topic});

  /// Disconnects and deactivates a pairing by [topic].
  Future<void> deactivatePairing({required String topic});

  /// Returns active sessions associated with [pairingTopic].
  Map<String, SessionData> getSessionsForPairing(String pairingTopic);

  /// Returns all active WalletConnect sessions keyed by session topic.
  Map<String, SessionData> getActiveSessions();

  /// Returns all currently pending WalletConnect session requests keyed by
  /// request ID string.
  Map<String, SessionRequest> getPendingSessionRequests();

  /// Returns all currently pending WalletConnect session proposals keyed by
  /// proposal ID string.
  Map<String, ProposalData> getPendingSessionProposals();

  /// Triggers the real interactive review/approval pipeline for pending
  /// session request [requestId]. Returns `true` only once the request is no
  /// longer pending (answered or expired).
  Future<bool> reviewPendingSessionRequest(String requestId);

  /// Explicitly rejects pending session request [requestId] with a user
  /// rejection JSON-RPC error. Returns `true` once answered or expired.
  Future<bool> declinePendingSessionRequest(String requestId);

  /// Triggers the real interactive session-approval dialog for pending
  /// session proposal [proposalId]. Returns `true` only once the proposal is
  /// approved, rejected, or expired.
  Future<bool> reviewPendingSessionProposal(String proposalId);

  /// Explicitly rejects pending session proposal [proposalId]. Returns `true`
  /// once rejected or expired.
  Future<bool> declinePendingSessionProposal(String proposalId);

  /// Disconnects all active WalletConnect sessions.
  Future<void> disconnectSessions();

  /// Disconnects all WalletConnect pairings.
  Future<void> disconnectAllPairings();

  /// Disconnects all active sessions and pairings.
  Future<void> disconnectEverything();

  /// Disconnects a single WalletConnect session by [topic].
  Future<void> disconnectSession({required String topic});

  /// Emits an `addressChange` session event to all paired dApps.
  Future<void> emitAddressChangeEvent(String newAddress);

  /// Emits a `chainIdChange` session event to all paired dApps.
  Future<void> emitChainIdChangeEvent(String newChainId);
}
