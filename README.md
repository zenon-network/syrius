# s y r i u s

[![Build and release syrius](https://github.com/zenon-network/syrius/actions/workflows/syrius_builder.yml/badge.svg?branch=develop)](https://github.com/zenon-network/syrius/actions/workflows/syrius_builder.yml) [![Library updater for syrius](https://github.com/zenon-network/syrius/actions/workflows/syrius_lib_updater.yml/badge.svg?branch=develop)](https://github.com/zenon-network/syrius/actions/workflows/syrius_lib_updater.yml)

Cross-platform non-custodial wallet designed for Alphanet - Network of Momentum Phase 1.

Developed in Flutter using the [Zenon Dart SDK](https://github.com/zenon-network/znn_sdk_dart) and [Ledger Wallet for Zenon Dart SDK](https://github.com/hypercore-one/znn_ledger_dart), `s y r i u s` wallet provides a simple and intuitive interface to interact with Network of Momentum Phase 1.

## Architecture

The wallet has a modular design with native full node integration. There are three operation modes of the wallet depending on user preference:

- [Embedded Node](https://github.com/zenon-network/go-zenon) mode: integrated full node
- Local Node mode: connect to your own full node
- Remote Node: connect to a third party node

## Building

Follow the instructions to install the [Flutter SDK](https://docs.flutter.dev/get-started/install). Check the [documentation](https://docs.flutter.dev/desktop) in order to setup the Flutter desktop environment.

Learn about the foreign function interface (ffi) [here](https://docs.flutter.dev/development/platform-integration/c-interop) that enables state-of-the art KDF - [Argon2](https://github.com/zenon-network/argon2_ffi), feeless transactions - [PoW links](https://github.com/zenon-network/znn-pow-links-cpp), native full node integration - [Embedded Node](https://github.com/zenon-network/go-zenon) and communication library between Ledger devices - [Ledger](https://github.com/zenon-network/ledger_ffi_rs).

Build toolchain (CI version and committed lockfile requirements):

- Flutter: `3.47.6` (pinned CI version)
- Dart: `>=3.13.0 <4.0.0` (lockfile range; use the version bundled with Flutter)

Currently supported targets:

- Desktop (`<os>`): `windows`, `macos`, `linux`
- Mobile: `android` (API 24+, 16 KB page-size aligned FFI), `ios` (iOS 15.0+, iPhone)

```bash
git clone https://github.com/zenon-network/syrius.git
flutter pub get
flutter run -d <os>
flutter build <os>
```

### Mobile (Android & iOS)

Mobile shares the same Dart/BLoC core and `EncryptedFile` keystore format as desktop (remote `wss://` node mode, no embedded full node). See [docs/mobile/syrius-mobile-spec.md](docs/mobile/syrius-mobile-spec.md) for architecture, storage, security, and store compliance details.

- **Android release APK/AAB:** configure release signing via `SYRIUS_ANDROID_KEYSTORE_PATH`, `SYRIUS_ANDROID_KEYSTORE_PASSWORD`, `SYRIUS_ANDROID_KEY_ALIAS`, and `SYRIUS_ANDROID_KEY_PASSWORD`, then run `flutter build appbundle --release` or `flutter build apk --release` (release builds enforce R8 minification/shrinking and never fall back to the debug keystore).
- **iOS release:** configure your Apple signing team/provisioning in Xcode (or `--no-codesign` for CI verification: `flutter build ios --release --no-codesign`).
- **Native FFI provenance verification:** run `python3 .github/scripts/verify_mobile_native_libs.py` to validate Android 16 KB ELF `PT_LOAD` alignments, iOS Mach-O slices, and SHA-256 checksums.

### Building with Git metadata

Inside the Syrius wallet, in the "Info" tab there is some Git metadata being shown related to the repository from which the wallet was built: branch name, commit hash, origin URL, etc.

The GitHub Actions release workflow generates the Git metadata before each build and saves it in `.dart_tool/git_metadata.json`. The command that creates the file is:

```bash
dart run tool/generate_git_metadata.dart
```

Afterward, the build command passes the values from the file as compile-time Dart defines:
```bash
flutter build macos --release --dart-define-from-file=.dart_tool/git_metadata.json
```

### Running the wallet with Git metadata

If you are using Android Studio, select the `main-with-metadata` run configuration, that has a pre-launch step `run_configurations/generate-git-metadata.run.xml` which loads the generated values as Dart defines.

If you are using an IDE that doesn't recognize the run configuration, you need to first run the command that generates the data:
```bash
dart run tool/generate_git_metadata.dart
```

Running or building the wallet without pre-generating the Git metadata won't break the wallet, but some information inside `About` card won't be filled.


## Linux

Note that on Linux you will need to install an udev rule file with your application for unprivileged users to be able to access HID devices with hidapi. 
Refer to the [README](udev/) file in the udev directory for an example.

## Contributing

Please check [CONTRIBUTING](./CONTRIBUTING.md) for more details.

## License

The MIT License (MIT). Please check [LICENSE](./LICENSE) for more information.
