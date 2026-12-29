# Technical Specification: `znn_sdk_dart` v1.2.0 & Unified Syrius Mobile (Zenon-First, Multi-Chain Ready)

> [!IMPORTANT]
> **Goal:** Update `zenon-network/znn_sdk_dart` for first-class Android/iOS support and extend `zenon-network/syrius` to ship a **Zenon-only mobile wallet (Android & iOS)** directly from the unified codebase — while preserving desktop builds, formally verified Bend invariants, and clean architectural seams to add **BTC and ETH/EVM support later with zero user seed migration**.

---

## 1. Architecture Overview

Instead of maintaining a separate, diverging mobile repository (`syrius_mobile`), Syrius will share one Dart/Flutter engine across macOS, Windows, Linux, Android, and iOS, swapping only the platform host adapter and presentation shell:

```mermaid
flowchart TD
    subgraph UI["Presentation Layer"]
        DesktopShell["Desktop Shell (>=900px / Desktop OS)\nSyriusNavigationRail + Reskinned Desktop Views"]
        MobileShell["Mobile Shell (Android & iOS)\nSafeArea + Bottom Nav + Mobile Views + Biometric Lock"]
    end

    subgraph Core["Shared Application Core (Existing 115 Features)"]
        Blocs["flutter_bloc / hydrated_bloc\n(Balance, Send, Staking, Pillars, Plasma, Lock, WC)"]
        Vault["WalletVault / SeedSession\n(EncryptedFile AES-256-GCM + Argon2id)"]
        WC["Reown Web3WalletService + IChain Registry\n(NoMService now; EvmService later)"]
        Storage["Drift (sqlite3mc) + Hive CE + FlutterSecureStorage"]
    end

    subgraph Platform["Platform Capability & Host Boundary (NEW)"]
        Caps["PlatformCapabilities"]
        Host["HostWindowService\n(Desktop: window_manager/tray | Mobile: No-op)"]
        Node["NodeTransportPolicy\n(Desktop: Embedded + Remote | Mobile: Remote WSS)"]
        Auth["MobileAuthService\n(local_auth + OS Keystore/Keychain)"]
    end

    subgraph Chains["Chain SDK Layer"]
        Znn["znn_sdk_dart v1.2.0 (Pure Dart + Mobile FFI)"]
        FutureChains["Phase 2+: EvmChainModule / BtcChainModule"]
    end

    DesktopShell --> Blocs
    MobileShell --> Blocs
    MobileShell --> Auth
    Blocs --> Vault
    Blocs --> WC
    Blocs --> Storage
    Blocs --> Caps
    WC --> Host
    Blocs --> Node
    Vault --> Znn
    Vault -. "Same BIP-39 Seed" .-> FutureChains
    WC -. "IChain (eip155)" .-> FutureChains
```

### Core Invariants (Non-Negotiable)
1. **Keystore interoperability:** Mobile and Desktop MUST read/write the exact same `EncryptedFile` (`AES-256-GCM` + `Argon2id`) format so backups move seamlessly across devices.
2. **Pure-Dart SDK:** `znn_sdk_dart` MUST NOT depend on Flutter or `path_provider` so Dart CLI tools and backend services keep working unchanged.
3. **Bend formal verification integrity:** All 445 verified laws in [LAWS.bend](../../LAWS.bend) and [PROOF.bend](../../PROOF.bend) — especially `wallet_lifecycle`, `node_sync`, `wallet_connect`, `wc_crash_safety`, and `p2p_htlc` — MUST remain satisfied across both desktop and mobile flows.
4. **Zero desktop regressions:** Existing macOS/Windows/Linux release builds, `flutter analyze`, `flutter test --exclude-tags chain,bend`, and `./test/bend/run.sh` MUST stay green throughout.

---

## 2. Part 1 — `zenon-network/znn_sdk_dart` `v1.2.0` Specification

> [!NOTE]
> Upstream PR [#17 (`drblazer21:mobile-support`)](https://github.com/zenon-network/znn_sdk_dart/pull/17) was branched from `v0.0.7` in May 2024, has merge conflicts with `v1.1.0`, pulls Flutter's `path_provider` into a pure-Dart SDK, and changes `znnDefault*Directory` into breaking `Future<Directory>` globals. **Do not merge PR #17 as-is.** Re-implement mobile support cleanly on top of `v1.1.0` as `v1.2.0`.

### 2.1 Lazy & Configurable Storage Paths (`lib/src/global.dart` & `lib/src/zenon.dart`)

**Previous bug in `v1.1.0`:**
- `znn_sdk_dart/lib/src/global.dart` evaluated `_getDefaultPaths()` eagerly via `Platform.environment['HOME']!`, which crashed on Android and iOS where `HOME` is unset or non-writable.
- `znn_sdk_dart/lib/src/zenon.dart` bound `keyStoreManager = KeyStoreManager(walletPath: znnDefaultWalletDirectory)` during singleton construction.

**Required changes (implemented in `znn_sdk_dart` v1.2.0):**
1. Replace eager top-level path fields with lazy getters backed by an injectable `_znnPaths` field, while preserving **100% source compatibility** for desktop/CLI callers:
   ```dart
   ZnnPaths? _znnPaths;

   /// Configures default SDK directories. Must be called before accessing
   /// default paths or constructing [Zenon] on Android and iOS.
   void configureZnnPaths(ZnnPaths paths) {
     _znnPaths = paths;
   }

   ZnnPaths get znnDefaultPaths => _znnPaths ??= _getDefaultPaths();
   set znnDefaultPaths(ZnnPaths paths) => configureZnnPaths(paths);
   ```
2. Inside `_getDefaultPaths()`:
   - On `Platform.isLinux`, `Platform.isMacOS`, `Platform.isWindows`: keep exact existing behavior.
   - On `Platform.isAndroid || Platform.isIOS`: throw a clear `StateError` instructing callers to invoke `configureZnnPaths(...)` before accessing default paths instead of a null-check crash on `Platform.environment['HOME']!`.
3. In `Zenon` (`lib/src/zenon.dart`):
   - Resolve `keyStoreManager` lazily on first access so `Zenon()` never touches `znnDefaultWalletDirectory` before `configureZnnPaths(...)` runs in Flutter `main()`.
4. Keep `znn_sdk_dart/pubspec.yaml` **100% pure Dart** (zero `flutter` or `path_provider` dependency). Flutter apps inject `await getApplicationSupportDirectory()` during bootstrap.

### 2.2 Native FFI PoW Loader (`lib/src/pow/pow.dart`)

**Previous bugs in `v1.1.0`:**
1. On **Android**, it scanned `Directory.current` and `getPubCachePath()` looking for a file named `libpow_links-arm64-v8a.so` via `File.existsSync()`. Android loads native libs from the APK's `jniLibs/<abi>/` by soname (`DynamicLibrary.open('libpow_links.so')`), not from pub-cache file paths.
2. On **iOS**, `if (!found) throw invalidPowLinksLibPathException;` ran before `Platform.isIOS ? DynamicLibrary.process() : ...`, so iOS always threw.
3. In `generatePoW`, `onError: port.sendPort` sent a `List<dynamic>` (`[errorString, stackString]`) to the same `ReceivePort` where `data.toString()` was treated as a PoW nonce.

**Required changes:**
1. Split library opening cleanly by platform:
   - **Android:** `DynamicLibrary.open('libpow_links.so')` (never scan `pubCacheDir` or call `File.existsSync()`).
   - **iOS:** Try `DynamicLibrary.open('pow_links.framework/pow_links')`, falling back to `DynamicLibrary.process()`.
   - **macOS / Linux / Windows:** Preserve existing search order (bundled app Resources / executable dir / Dart build hook asset / pub-cache fallback).
2. Expose `configurePoWLibraryLoader(NativeLibraryLoader? loader)` for testing and custom packaging.
3. Fix `generatePoW` isolate error handling with separate error handling so isolate crashes reject the `Completer` with the real error and always close `ReceivePort`s in `finally`.

### 2.3 Native FFI Argon2 Loader (`lib/src/argon2/argon2.dart`)

**Previous bug in `v1.1.0` + `argon2_ffi_base` trap:**
- `argon2.dart` only scanned desktop paths and threw `invalidArgon2LibPathException` on Android/iOS.
- Inside `argon2_ffi_base`, `Platform.isIOS -> DynamicLibrary.executable()` ignored `resolveLibrary` on iOS, breaking dynamic `.xcframework` embedding.

**Required changes:**
- Direct, self-contained `dart:ffi` binding inside `lib/src/argon2/argon2.dart` calling `hp_argon2_hash`:
  - **Android:** `DynamicLibrary.open('libargon2_ffi.so')`
  - **iOS:** Try `DynamicLibrary.open('argon2_ffi.framework/argon2_ffi')`, falling back to `DynamicLibrary.process()` and `DynamicLibrary.executable()`.
  - **Desktop:** Existing `libargon2_ffi.dylib` / `libargon2_ffi_plugin.so` / `argon2_ffi_plugin.dll` resolution.
- Expose `configureArgon2LibraryLoader(NativeLibraryLoader? loader)` for unit tests and custom packaging.
- Verify bit-for-bit identical key derivation against existing Syrius desktop `EncryptedFile` test vectors (`memory: 64*1024`, `iterations: 1`, `length: 32`, `parallelism: 4`, `type: Argon2id (2)`, `version: 0x13`).

### 2.4 Native Mobile Binary Distribution (16 KB ELF Alignment Required)

> [!CAUTION]
> Do **NOT** copy `syrius_mobile`'s 4 KB-aligned Android `.so` files (`p_align = 0x1000` fails Google Play's Android 15+ 16 KB page alignment requirement). 16 KB-aligned NDK r27+ binaries / Dart Build Hooks (`hook/build.dart` + `code_assets`, matching `sqlite3mc` in [pubspec.yaml](../../pubspec.yaml)) are built cleanly from upstream C/C++ sources with provenance manifests and `-Wl,-z,max-page-size=16384`.

### 2.5 `znn_sdk_dart v1.2.0` Acceptance Criteria
- [x] `dart test` passes on desktop (`91/91` tests) with **zero Flutter SDK dependency** in `znn_sdk_dart/pubspec.yaml`.
- [x] Calling `configureZnnPaths(...)` before `Zenon()` works cleanly; calling default path getters on Android/iOS without configuration throws a descriptive `StateError`.
- [ ] `EncryptedFile.encrypt` / `decrypt` round-trip and known-vector compatibility test passes on Android (arm64-v8a + x86_64 emulator) and iOS (arm64 device + simulator) with 16 KB-aligned native binaries.
- [ ] `generatePoW` produces valid nonces verified by a Zenon node on Android and iOS, and cleanly rejects errors on isolate failure.
- [ ] Tag & push `znn_sdk_dart` `v1.2.0` and switch `syrius/pubspec.yaml` from the temporary local path override to the tagged git ref.

---

## 3. Part 2 — Extending `syrius` for Zenon-Only Mobile Support

### 3.1 Platform Capabilities & Host Abstraction Layer (`lib/platform/`)

Create a small, testable platform boundary under `lib/platform/` so no feature code or service makes raw desktop-only plugin calls:

```dart
abstract interface class PlatformCapabilities {
  bool get isDesktop;
  bool get isMobile;
  bool get isAndroid;
  bool get isIOS;
  bool get isMacOS;
  bool get isWindows;
  bool get isLinux;
  bool get supportsWindowManagement;
  bool get supportsSystemTray;
  bool get supportsLaunchAtStartup;
  bool get supportsScreenCapture;
  bool get supportsEmbeddedNode;
  bool get supportsUsbHardwareWallet;
  bool get supportsBiometricUnlock;
  bool get supportsCameraQrScanner;
  bool get supportsSystemFileDrop;
  bool get supportsClipboardWatcher;
  bool get supportsDesktopSaveDialog;
}

abstract interface class HostWindowService {
  Future<void> initialize();
  Future<void> showAndFocus();
  Future<void> show();
  Future<void> minimize();
  Future<void> restore();
  Future<void> destroy();
  Future<void> configureInitialWindow(SharedPrefsService? prefs);
  Future<void> persistWindowBounds(SharedPrefsService? prefs);
  void setupTray();
  void addWindowListener(WindowListener listener);
  void removeWindowListener(WindowListener listener);
  void dispose();
}
```

- **Desktop implementation (`DesktopHostWindowService`):** wraps existing `window_manager` + `tray_manager` logic moved out of [lib/main.dart](../../lib/main.dart).
- **Mobile implementation (`NoOpHostWindowService`):** safe no-ops for all methods.

### 3.2 Exact File-by-File Desktop Gating Checklist in `syrius`

Every desktop-coupled call site found in our codebase audit:

| File | Desktop Coupling | Required Mobile Behavior |
|---|---|---|
| [lib/main.dart](../../lib/main.dart) | `ensureDirectoriesExist()` before path config; `windowManager.*`; `_setupTrayManager()`; `Size(1200, 600)`; `WindowListener` mixin | On mobile: resolve `getApplicationSupportDirectory()`, call `configureZnnPaths(...)` **before** `ensureDirectoriesExist()`, `HydratedStorage.build`, `Hive.init`, and `setup()`. Delegate window/tray setup to `HostWindowService`. Add `WidgetsBindingObserver` for mobile lifecycle locking. |
| [lib/main.dart](../../lib/main.dart) | `initializeDesktopNotifications()` skips non-desktop | Generalize to `initializeLocalNotifications()` adding `AndroidInitializationSettings` and iOS `DarwinInitializationSettings`. |
| [lib/widgets/main_app_container.dart](../../lib/widgets/main_app_container.dart) | `WindowListener`, `ClipboardListener`, `windowManager.show()`, `_handleInitialUri()` only called on `kIsWeb \|\| Platform.isLinux`, fixed desktop shell | Guard `windowManager` & `clipboardWatcher` behind `PlatformCapabilities`. Enable `_handleInitialUri()` on **Android and iOS** so cold-start `wc:` deep links work. Branch between Desktop shell and `MobileAppShell`. |
| [lib/services/nom_service.dart](../../lib/services/nom_service.dart) & [lib/services/web3wallet_service.dart](../../lib/services/web3wallet_service.dart) | Direct `windowManager.isFocused()` / `show()` calls | Replace with `HostWindowService.showAndFocus()`. |
| [lib/rearchitecture/features/wallet_connect_qr/view/wallet_connect_qr_card.dart](../../lib/rearchitecture/features/wallet_connect_qr/view/wallet_connect_qr_card.dart) | `screen_capturer` + `window_manager` desktop screen grab | Hide screen-capture QR option when `!caps.supportsScreenCapture`; use `ai_barcode_scanner` camera scanner on mobile. |
| [lib/rearchitecture/features/wallet_connect_camera/view/wallet_connect_camera_card.dart](../../lib/rearchitecture/features/wallet_connect_camera/view/wallet_connect_camera_card.dart) | macOS-specific permission/UI checks around `AiBarcodeScanner` | Enable mobile camera scanner flow (rear camera by default) with Android/iOS camera permission handling. |
| [lib/rearchitecture/features/settings_wallet_options/bloc/settings_wallet_options_bloc.dart](../../lib/rearchitecture/features/settings_wallet_options/bloc/settings_wallet_options_bloc.dart) | `launch_at_startup` | Gate behind `caps.supportsLaunchAtStartup`; hide setting tile on mobile. |
| [lib/rearchitecture/utils/widgets/select_file_widget.dart](../../lib/rearchitecture/utils/widgets/select_file_widget.dart) | `desktop_drop` drag-and-drop | Gate `DropTarget` behind `caps.supportsSystemFileDrop`; use `file_selector` tap picker on mobile. |
| [lib/utils/clipboard_utils.dart](../../lib/utils/clipboard_utils.dart) | `clipboard_watcher` background polling | Disable automatic clipboard polling on mobile (triggers invasive iOS/Android paste-access banners on every foreground switch); offer an explicit "Paste" button instead. |
| [lib/embedded_node/embedded_node.dart](../../lib/embedded_node/embedded_node.dart), [lib/utils/node_utils.dart](../../lib/utils/node_utils.dart), [lib/rearchitecture/features/node_management/repository/node_management_repository.dart](../../lib/rearchitecture/features/node_management/repository/node_management_repository.dart) | `kEmbeddedNode` default, `EmbeddedNode.runNode`, permanent `WakelockPlus.enable()` on node connect | On mobile: exclude `kEmbeddedNode` from default/available node lists; reject attempts to spawn `EmbeddedNode`; default first-run node to a shuffled `wss://` community node from `assets/community-nodes.json`; **do NOT hold `WakelockPlus` permanently on remote node connect**. |
| [lib/utils/wallet_file.dart](../../lib/utils/wallet_file.dart), [lib/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart](../../lib/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart), [lib/rearchitecture/features/onboarding/](../../lib/rearchitecture/features/onboarding/) | `znn_ledger_dart` (desktop USB-HID FFI only) | Hide Ledger onboarding on mobile when `!caps.supportsUsbHardwareWallet`. If a user imports a Ledger wallet file on mobile, return a localized "Hardware wallets are not yet supported on mobile" error cleanly (never silently fall back to software signing — preserves Bend hardware-wallet boundary law). |
| [lib/rearchitecture/features/export_wallet/bloc/export_wallet_bloc.dart](../../lib/rearchitecture/features/export_wallet/bloc/export_wallet_bloc.dart) | Desktop `getSaveLocation` flow | On mobile, export encrypted keystore JSON via `share_plus` (OS share sheet / "Save to Files") and clean up temporary exported copies afterward. |

### 3.3 Mobile Platform Scaffolding (`android/` & `ios/`)

#### Android (`android/`)
- **Gradle:** Kotlin DSL **only** (`settings.gradle.kts`, `build.gradle.kts`, `app/build.gradle.kts`) — no leftover Groovy `.gradle` files or duplicate `MainActivity.kt` classes.
- **Application ID / Namespace:** `network.zenon.syrius.mobile`.
- **SDK Levels:** `minSdk = 24`, `compileSdk = 36`, `targetSdk = 36`, NDK `27+` (16 KB page alignment support).
- **Security manifest flags:**
  - `android:allowBackup="false"` and `android:fullBackupContent="false"` plus `android:dataExtractionRules="@xml/data_extraction_rules"` for Android 12+ so encrypted wallet files and DBs are never auto-uploaded to cloud backups.
  - `android:usesCleartextTraffic="false"` in release (`debug` manifest override permits local devnet `ws://` during development).
  - `WindowManager.LayoutParams.FLAG_SECURE` controlled via platform channel for screenshot/app-switcher protection.
- **Deep Linking:** Intent filters for `wc://` (WalletConnect) and `syrius://` (custom scheme) in `AndroidManifest.xml` with `android:launchMode="singleTop"`.
- **Signing:** Release signing via environment variables / keystore in CI secrets (never commit release keystores).

#### iOS (`ios/`)
- **Deployment Target:** iOS `15.0` (or `16.0` only if required by an existing plugin — never pin `18.0`).
- **Bundle Identifier:** `network.zenon.syrius.mobile`.
- **`Info.plist` required keys:**
  - `NSCameraUsageDescription` (QR scanning for recipient addresses & WalletConnect pairing).
  - `NSFaceIDUsageDescription` (Face ID biometric wallet unlock).
  - `CFBundleURLTypes` for `wc` and `syrius` URL schemes.
  - `ITSAppUsesNonExemptEncryption` declaration for App Store Connect compliance.
- **Privacy Screen & Backup Exclusion:** Blur/cover view in `AppDelegate.swift` (`applicationWillResignActive` / `applicationDidBecomeActive`) so balances and seed phrases never leak into the iOS app-switcher snapshot, plus a native platform channel helper to set `NSURLIsExcludedFromBackupKey` on the wallet directory.

### 3.4 Mobile Storage, Security & Lifecycle Model

1. **Data Directory Layout (Mobile):**
   - Root: `await getApplicationSupportDirectory()` (never `getTemporaryDirectory()` for wallet files or DBs — iOS purges `Caches`/`tmp` under storage pressure).
   - Wallet dir: `<appSupport>/znn/wallet` (excluded from iCloud backup via `NSURLIsExcludedFromBackupKey` on iOS).
   - Cache / Hive / Drift dir: `<appSupport>/znn/syrius`.
   - Hydrated BLoC cache: `<appSupport>/znn/syrius/hydrated_bloc`.
   - Encrypted HTLC Drift DB ([htlc_swaps_database.dart](../../lib/rearchitecture/features/p2p_swaps/data/htlc_swaps_database.dart)): uses `sqlite3mc` via existing `hooks.user_defines.sqlite3.source: sqlite3mc`.
2. **Authentication & Biometrics (`MobileAuthService`):**
   - **Primary credential:** Standard wallet password (or mobile 6+ digit PIN + strong recovery warning) encrypting the standard `EncryptedFile` keystore via Argon2id + AES-256-GCM.
   - **Unlock pipeline:** All unlock attempts flow through existing [WalletUnlockBloc](../../lib/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart) so failed-attempt tracking (`kNumFailedUnlockAttempts`), auto-erase limits, and Bend `wallet_lifecycle` invariants apply identically on mobile.
   - **Optional Biometric Unlock:** `local_auth` + `flutter_secure_storage` (`AndroidOptions` encrypted storage / iOS Keychain `AppleOptions(accessibility: KeychainAccessibility.unlocked_this_device)` gated by OS biometric prompt).
     - Biometric success retrieves the wrapped unlock credential and submits `WalletUnlockSubmitted` to `WalletUnlockBloc`.
     - If biometrics fail or hardware enrollment changes, fall back cleanly to password/PIN entry and invalidate the stored biometric token.
     - Wipe the biometric token on wallet password change, wallet reset, or auto-erase trigger.
3. **App Lifecycle Locking & WebSocket Reconnection:**
   - Observe `WidgetsBindingObserver.didChangeAppLifecycleState`:
     - On `inactive` / `paused` / `hidden`: show privacy curtain, record background timestamp.
     - On `resumed`: dismiss privacy curtain; if elapsed background time exceeds the configured auto-lock threshold, dispatch `LockNavigateToLockRequested` to [LockBloc](../../lib/rearchitecture/features/lock/bloc/lock_bloc.dart) and wipe `kWalletFile` from memory; otherwise verify and transparently reconnect the Zenon WebSocket (`zenon!.wsClient`) and refresh balances/pending transactions.
4. **Root / Jailbreak Posture:**
   - Display a clear, non-blocking security warning banner on compromised devices rather than an irreversible lockout that traps users' funds.

### 3.5 Mobile UI Architecture & Zenon MVP Scope

> [!WARNING]
> Do **not** attempt to compress the `1200×600` desktop reskin (`SyriusNavigationRail`, multi-column `CustomTable`) onto a `390px`-wide phone viewport. Keep the desktop shell untouched for desktop/wide screens and build a clean, touch-first `MobileAppShell` that consumes the **exact same BLoCs and theme tokens** (`SyriusThemeTokens`).

#### Shell Routing (`lib/widgets/main_app_container.dart` + `lib/mobile/`)
- Switch at shell root using `PlatformCapabilities.isMobile`:
  - **Desktop:** Existing `SyriusNavigationRail` + `SyriusStatusStrip` + desktop tabs.
  - **Mobile (`MobileAppShell`):** `SafeArea` + `Scaffold` with bottom `NavigationBar` (4 primary tabs) + push routes / modal bottom sheets:
    1. **Wallet** — Address switcher pill, ZNN/QSR/ZTS balances (`MultipleBalanceBloc`), Quick Actions (**Send**, **Receive**, **Scan QR**), Pending transactions banner (`PendingTransactionsBloc`), pull-to-refresh.
    2. **Activity** — Filterable transaction history (`LatestTransactionsBloc`) with tap-to-inspect details & explorer link.
    3. **Earn / Network** — Segmented view for **Staking** (`StakesBloc`, `CreateStakeBloc`, `StakeCollectBloc`), **Delegation / Pillars** (`Delegation*`, `Pillars*`, `UncollectedPillarRewardsBloc`), and **Plasma** (`PlasmaStatsBloc`, `FusePlasmaBloc`, `CancelPlasmaBloc`).
    4. **More / Settings** — **WalletConnect** (`reown_walletkit` pairings/sessions + QR scanner + deep links), **Node Management** (community & custom nodes + sync status), **Security & Auth** (Biometrics, Auto-lock, Auto-erase, Change Password, Seed Backup, Export Keystore), **Address Book / Manage Addresses**, **About**.

#### Phased Mobile Feature Rollout
- **Mobile v1.0 (Zenon Core Release — CONFIRMED):**
  - Onboarding (Create 24-word wallet, Import 12/24-word mnemonic, Import Syrius `.json` keystore)
  - Lock/Unlock (Password/PIN + Biometrics + Lifecycle auto-lock + Privacy screen)
  - Wallet Home (Multi-address, ZNN/QSR/ZTS balances, Hide balances)
  - Send & Receive (Address QR scan via `ai_barcode_scanner`, QR display & Share via `share_plus`, PoW progress indicator)
  - Activity & Auto-Receive (`AutoReceiveTxWorker`)
  - Staking, Pillar Delegation, Uncollected Rewards Collection, Plasma Fusing/Canceling
  - WalletConnect v2 / Reown (`znn_info`, `znn_sign`, `znn_send` via QR scan & `wc:` deep link)
  - Node Management (Community + custom `wss://` nodes, chain ID validation)
  - Settings, Seed Phrase Backup, Encrypted Keystore Export, Localization (`context.l10n`)
- **Mobile v1.1 (Deferred — CONFIRMED):**
  - Accelerator-Z project browsing, donations, and Pillar voting
  - ZTS Token creation, minting, burning
  - Sentinel & Pillar deployment/management
  - P2P HTLC Swaps UI *(requires explicit mobile UX warnings around OS background suspension)*

---

## 4. Part 3 — Multi-Chain Extensibility (Adding BTC & ETH Later)

**BTC and ETH/EVM support can be added cleanly later without migrating user seeds or rewriting the mobile shell.**

### Why Zero Seed Migration Is Guaranteed
`KeyStore` in `znn_sdk_dart` stores standard **BIP-39 entropy** encrypted inside `EncryptedFile`. From that single unlocked seed:
- **Zenon (NoM):** SLIP-0010 Ed25519 (`m/44'/73404'/0'`)
- **Ethereum / EVM:** BIP-32/BIP-44 secp256k1 (`m/44'/60'/0'/0/i`)
- **Bitcoin:** BIP-84 Native SegWit (`m/84'/0'/0'/0/i`)

### 5 Lightweight Seams Built in Phase 1
1. **Chain Registry & Network Model (`ChainKind` / `WalletNetwork`):**
   - `enum ChainKind { zenon }` (later `ethereum`, `bitcoin`) and `WalletNetwork` descriptor (`chainKind`, `chainId`, `name`, `rpcUrl`, `explorerUrl`, `isTestnet`).
   - Mobile shell screens accept an active `WalletNetwork` / `ChainKind` context rather than hardcoding Zenon-only top-level assumptions.
2. **`WalletVault` / `SignerRegistry` Boundary:**
   - Centralize access to decrypted wallet handles behind a `WalletVault` service (`ZenonSigner` now; `EvmSigner` and `BtcSigner` later) instead of spreading raw `kWalletFile` / `KeyStore` casts across UI widgets.
3. **Reuse Existing `IChain` WalletConnect Architecture:**
   - [lib/services/i_chain.dart](../../lib/services/i_chain.dart) and [lib/main.dart](../../lib/main.dart) register WalletConnect chain handlers by CAIP-2 namespace (`zenon:1`, `zenon:3`). Adding Ethereum WalletConnect later is purely additive (`EvmService implements IChain` for `eip155:*`).
4. **Chain-Scoped Persistence:**
   - Keep Zenon-specific storage tables cleanly prefixed and model shared UI preferences with a `chainKind` field where relevant.
5. **Modular Chain Packages (Keep `znn_sdk_dart` Zenon-Only):**
   - Never add BTC or ETH dependencies to `znn_sdk_dart`.

---

## 5. Phased Implementation Plan & Verification Gates

### Milestone 0 — `znn_sdk_dart` `v1.2.0` (External Repo: `zenon-network/znn_sdk_dart`)
- Lazy `configureZnnPaths(ZnnPaths)` in `global.dart` and lazy `Zenon.keyStoreManager`.
- Android/iOS dynamic library resolution in `pow.dart` and `argon2.dart`, plus `generatePoW` isolate error propagation.
- Reproducible 16 KB-aligned mobile native binaries / build hooks built upstream in parallel.

### Milestone 1 — Syrius Mobile Bootstrap & Platform Gating (`zenon-network/syrius`)
- Commit this spec and temporarily override `znn_sdk_dart` to local `v1.2.0` worktree until tagged.
- Introduce `lib/platform/` (`PlatformCapabilities`, `HostWindowService`, `configureAppZnnDataDirectories`) and gate all desktop-coupled files.
- Generate clean `android/` (Kotlin DSL only, `minSdk 24`, `compileSdk 36`, `targetSdk 36`, NDK `27+`) and `ios/` (`>=15.0`) scaffolding, deep links (`wc://`, `syrius://`), security/privacy flags, and local notifications.
- **Exit Gate:** Desktop `flutter analyze`, `flutter test --exclude-tags chain,bend`, and `./test/bend/run.sh` remain 100% green; mobile builds succeed; unit tests cover `PlatformCapabilities`, mobile bootstrap, mobile node defaults, and hardware-wallet mobile rejection.

### Milestone 2 — Mobile Auth, Security & Lifecycle
- Implement `MobileAuthService` (`local_auth` + OS hardware-backed secure storage) integrated with `WalletUnlockBloc` and `LockBloc`.
- Implement `WidgetsBindingObserver` background lock + WebSocket reconnect + app-switcher privacy curtain + screenshot protection.
- **Exit Gate:** Unit + widget tests cover password/PIN unlock, biometric unlock & fallback, failed-attempt auto-erase, background lock, and locked-wallet blocking; `./test/bend/run.sh` passes.

### Milestone 3 — Mobile Shell & Core Zenon Screens (v1.0 MVP)
- Build `MobileAppShell` (with `ChainKind` / `WalletNetwork` / `WalletVault` seams) and mobile views consuming existing `lib/rearchitecture/features/*` BLoCs:
  - Onboarding & Lock
  - Wallet Home, Send (QR scan), Receive (QR share), Activity
  - Staking, Delegation/Pillars, Rewards Collection, Plasma
  - WalletConnect (Reown QR + `wc:` deep link), Node Management, Settings & Backup/Export
- Localize all new strings in [lib/l10n/app_en.arb](../../lib/l10n/app_en.arb) following `AGENTS.md` naming conventions.
- **Exit Gate:** Widget tests at mobile phone viewports (`390×844`, `412×915`) with zero overflow errors.

### Milestone 4 — Mobile CI/CD, Beta Distribution & Store Release
- PR validation in `.github/workflows/pr-validation.yml` verifies mobile native library manifests (`.github/scripts/verify_mobile_native_libs.py` — SHA-256, Mach-O headers, and Android 16 KB ELF `PT_LOAD` alignment) and builds both Android release APKs (R8 minification + resource shrinking) and iOS `--no-codesign` release bundles.
- Store compliance & branding readiness:
  - Official Syrius launcher icons (opaque RGB AppIcon set on iOS, adaptive + legacy icons on Android) and dark `#111111` launch screens on both platforms.
  - `ios/Runner/PrivacyInfo.xcprivacy` (Required Reason API declarations wired into `Runner.xcodeproj`), `NSPhotoLibraryUsageDescription` / `NSCameraUsageDescription` / `NSFaceIDUsageDescription` / `ITSAppUsesNonExemptEncryption = false`, and `TARGETED_DEVICE_FAMILY = 1` matching the iPhone-only vendored frameworks.
  - Android R8/ProGuard hardening (`android/app/proguard-rules.pro`), strict release signing enforcement via `SYRIUS_ANDROID_KEYSTORE_*` environment variables, and stale temp seed-vault export sweep (`ExportWalletBloc.cleanupStaleTempExports`).
  - Spec §3.4 non-blocking root/jailbreak warning banner via `MobileDeviceIntegrityService` (`isDeviceCompromised` on `network.zenon.syrius.mobile/platform`).
- Remaining release ops & v1.1 scope:
  - Configure App Store Connect signing (`DEVELOPMENT_TEAM` / provisioning profiles) and Google Play Console signing secrets for tagged mobile store uploads, plus real-device QA on physical Android (API 35+ 16 KB page-size device) and physical iPhone.
  - Deferred v1.1 desktop features: dedicated Tokens management tab (issue/mint/burn), Pillar operator management (spawn/update/disassemble), Sentinels, Accelerator-Z, P2P HTLC Swaps, Zap messaging, Sign/Verify message utility, and Sporks.

---

## 6. Confirmed Product & Architecture Decisions

All 4 decisions are confirmed:

1. **Bundle / Application ID:** `network.zenon.syrius.mobile` (both Android `applicationId`/`namespace` and iOS Bundle Identifier).
2. **`znn_sdk_dart` v1.2.0 & Native Binaries:** Pure-Dart lazy `configureZnnPaths`, mobile-safe Android/iOS `pow.dart` and `argon2.dart` FFI loaders, and isolate error / `benchmarkPoW` fixes (`91/91` tests passing on `feat/mobile-support`). Do **not** copy `syrius_mobile`'s 4 KB-aligned Android `.so` files (`p_align = 0x1000`); 16 KB-aligned NDK r27+ binaries / build hooks are produced upstream in parallel.
3. **Minimum Mobile OS Targets:** Android `minSdk = 24`, `compileSdk = 36`, `targetSdk = 36`, NDK `27+`, Kotlin DSL only (`*.gradle.kts` — no Groovy files). iOS minimum deployment target `15.0` (or `16.0` only if required by an existing plugin — never pin `18.0`).
4. **v1.0 Feature Scope:** Ship a **Zenon-only Core Mobile Wallet** first (Onboarding, Lock/Unlock with Password + PIN/Biometrics + lifecycle auto-lock + privacy curtain, Wallet Home with multi-address & balances, Send/Receive with `ai_barcode_scanner` & `share_plus`, Activity & Auto-Receive, Staking, Pillar Delegation & Rewards Collection, Plasma Fuse/Cancel, Reown WalletConnect via QR + `wc:` deep links, Node Management defaulting to community `wss://` nodes, Settings & Seed Backup/Keystore Export, all user-facing strings localized in `lib/l10n/app_en.arb`). Keep **P2P HTLC Swaps** and **Accelerator-Z** in **v1.1**, while establishing the lightweight `ChainKind` / `WalletVault` / `IChain` seams so BTC & ETH can be added cleanly later with zero seed migration.
