# AGENTS

## Scope and stack
- This repo is a single unified Flutter desktop and mobile wallet app (not a monorepo); main package config is `pubspec.yaml`.
- Supported runtime targets are desktop (`macos`, `windows`, `linux`) and mobile (`android`, `ios`); release builds target desktop in `syrius_builder.yml` and PR validation checks desktop tests plus Android/iOS builds and native library manifests in `pr-validation.yml`.
- Core startup/DI wiring lives in `lib/main.dart`; mobile platform services live in `lib/platform/` and mobile views live in `lib/mobile/`.

## Canonical commands
- Install deps: `flutter pub get`
- Run locally: `flutter run -d <macos|windows|linux|android|ios>`
- Build desktop artifact: `flutter build <macos|windows|linux> --release`
- Build mobile artifacts: `flutter build apk --release` (requires `SYRIUS_ANDROID_KEYSTORE_*` env vars) / `flutter build ios --release --no-codesign`
- Run tests: `flutter test --exclude-tags chain,bend` (use `./test/bend/run.sh` for Bend proofs, Lean `--verdict`, and Bend conformance suites)
- Run one test file: `flutter test test/path/to/file_test.dart`
- Static analysis: `flutter analyze`
- Verify native library provenance manifests: `python3 .github/scripts/verify_libznn_manifest.py` and `python3 .github/scripts/verify_mobile_native_libs.py`

## Blockchain integration tests
- Planned blockchain integration tests are widget-driven tests that run against a Dockerized devnet node and verify on-chain effects of wallet actions, starting with sending ZNN from the Send UI.
- Use Gherkin for these integration tests with `bdd_widget_test`; keep unit/BLoC tests as normal Dart tests.
- Keep these tests separate from mocked unit/BLoC tests; see `docs/testing/blockchain-integration-tests.md` for the CI/devnet setup and test strategy.

## Codegen and generated files
- The app uses generated Dart (`*.g.dart`) from `json_annotation`/`json_serializable`; regenerate with `dart run build_runner build --delete-conflicting-outputs` after model/annotation changes.
- `analysis_options.yaml` excludes `**/*.g.dart`; do not manually lint-fix generated outputs.
- Localization is generated (`flutter.generate: true`, `l10n.yaml`); treat `lib/l10n/app_localizations*.dart` as generated artifacts.

## Localization
- Localizing user-facing strings is a required step when refactoring a widget. Replace hard-coded widget text such as `Text('User Address')` with a localization entry and access it through `context.l10n`.
- Add source strings to `lib/l10n/app_en.arb`; never edit the generated `lib/l10n/app_localizations*.dart` files manually.
- Name localization keys after the string's content, not the feature, widget, location, or visual role where the string is used. For example, prefer `"enterNomAddress": "Enter NoM Address"` over `"p2pSwapAddressHint": "Enter NoM address"`.
- Keep keys as simple and reusable as possible.
- Derive longer keys from the phrase itself and keep them concise, aiming for no more than 5-7 words.
- Reuse an existing key only when its content and meaning match and the key follows these naming rules.
- If a matching existing key does not follow these naming rules, rename it in `lib/l10n/app_en.arb`, update all of its usages, and then reuse the corrected key instead of preserving the noncompliant name.

## Repo-specific gotchas
- `pubspec.yaml` pins `znn_sdk_dart` to tag `v1.2.0` on `zenon-network/znn_sdk_dart` (with a matching `dependency_overrides` entry to override `znn_ledger_dart` `v1.0.0`'s transitive `v1.0.0` pin). Avoid changing this ref without intent.
- Embedded node native libs are committed under `lib/embedded_node/blobs/` and loaded dynamically by `lib/embedded_node/embedded_node.dart`; mobile native FFI libs (`libpow_links` / `libargon2_ffi`) live under `android/app/src/main/jniLibs/` (16 KB ELF aligned) and `ios/LocalPods/zenon_native_libs/` with provenance manifests verified by `.github/scripts/verify_mobile_native_libs.py`. Do not delete or move these files without updating their manifests.
- `assets/community-nodes.json` in git is the source of truth for default community nodes and is validated in CI by `.github/scripts/verify_community_nodes.py` (`wss://`, valid host, explicit port).
- On Linux with Ledger/HID usage, udev rules from `udev/` are required (`udev/README.md`).
- Currently, the repo is going through a rearchitecture phase: from an MVVM architecture, using stacked, to a classical BLoC feature-based architecture.

## Rearchitecture principles
- replace the layered architecture with a feature based architecture
- use bloc both as a state management solution, but also as a feature architecture
- bring UI closer to the original SDK components

## How to implement the rearchitecture
- All feature should be added to rearchitecture/features; and there you will find other features that follow the specified architecture, like pillar_rewards
- Most of the times, a refactored feature starts from already existing files: don't create new files, but prefer to adapt the existing Widget and bloc classes, renaming and moving the old files into the new feature folder - this is done in order to preserve the Git history of those files
- All classes that extend from BaseBloc, which further extends from BaseViewModel, should be reconstructed as proper Bloc classes
- If a bloc needs some data based on an address, the FetchBloc class can be extended from
- Let's say you have a UI widget that depends on a bloc. You create the {{Feature}}Card widget to initialize and inject the bloc. Inside this widget you will have a _View class that consumes this bloc and rebuilds the UI according to the state. Look at the pillars_card feature for an example.
- Everything inside the feature should be private, unless needed to be otherwise. The pillars_card is again a good example: you have classes like _View or _Populated used only in that feature, for this reason they should be private.
- The fields of a class should also be private
- Each new feature must also have basic unit tests for the bloc or cubit class; take pillars_card as an example
- Inside the build method of a Widget, when other methods return an object of type Widget - Row, Column, etc - the method's name should by prefixed by _build; for example, instead of _getColletButton(), use _buildCollectButton()

## Bend formal verification
When using Bend in this repository:
- Run `bend guide` (or `./scripts/bend guide`) before writing or modifying Bend code.
- Keep reviewable invariants in `LAWS.bend` (root cross-cutting laws plus per-domain `test/bend/<domain>/LAWS.bend`), executable models in `test/bend/<domain>/model.bend`, and proofs in `PROOF.bend` (`def Laws.<name>(...)`).
- Run `./scripts/bend PROOF.bend` (and `./test/bend/run.sh` for the full gate) before committing changes to verified logic, models, laws, or conformance tests.
- Keep all proofs and models free of `@unsafe`, `def f?(`, `?TODO` / `?` holes, and foreign imports; every law must pass both Bend's checker and the independent Lean kernel (`--verdict`).
- Update laws, Bend models, Dart<->Bend conformance tests (`test/bend_conformance/`, tagged `@Tags(<String>['bend'])`), and `test/bend/coverage.json` together. Never weaken a law merely to make a check pass; treat law edits as contract changes.
- Parallelize independent checks and balanced pure computations (e.g. Bend parallel-let with named function calls on RHS in batched oracle evaluators and concurrent domain verification) while preserving required wallet, signing, lock, and persistence ordering.
- Document honest verification boundaries in `docs/BEND_LAWS.md`: Bend proves stated properties of the models and differential tests check bounded agreement with real Dart code; it does not prove Flutter rendering, cryptography, SQLCipher, OS/network behavior, or every concurrent interleaving.
