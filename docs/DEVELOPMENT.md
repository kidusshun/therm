# Local Therm development

This repository is the `kidusshun/therm` development fork for Therm. Implementation starts from upstream `5cf09a8cb0561ff24c28be4e5374d579d0601818`. The current branch is `therm/phase-2-local-readonly`; `origin` is the personal fork and `upstream` is `exelban/stats`.

The fork and checkout were renamed from `stats` to `therm` on 2026-10-26. The original Therm planning checkout is preserved at `/Users/mac/Documents/code/personal/therm-planning`, including its uncommitted work. Historical build logs may still contain the old checkout path. Xcode targets and `Stats.xcodeproj` keep their existing internal names.

## Prerequisites

- A Mac with full Xcode selected using `xcode-select`; Command Line Tools alone do not provide the XCTest setup used by the standalone SMC tests.
- Python 3 and Apple's command-line build tools. SwiftLint is optional; its absence produces the existing build warning.
- An Apple Silicon Mac for the default arm64 development target. The app targets macOS 15 or later; test supported older OS versions separately from the development host.

No Node packages, package-manager installs, developer-account credentials, paid services, or external dependencies need to be fetched for the ordinary local build. The checked-in LevelDB archive is used as-is. See [dependency provenance](DEPENDENCIES.md).

## Build without launching

From this checkout:

```sh
make local-build
```

`make` and `make build` also select this local build. They build the existing `Stats.xcodeproj` through its `Therm` scheme, in Debug for arm64, with signing disabled. Output is `build/local/Build/Products/Debug/Therm.app`. The internal app target and Swift module retain the name `Stats` to keep the first change focused.

The equivalent command is:

```sh
xcodebuild -project Stats.xcodeproj -scheme Therm -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/local \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= build
```

These commands compile and inspect only: they do not launch an app/helper, enable login startup, install anything, increment versions, sign, archive, or submit a notarization request. Version metadata is expanded from Xcode build settings without rewriting tracked plists. Use `LOCAL_DERIVED_DATA=/absolute/path` to choose a different output directory.

Use the Phase 2 artifact for runtime checks. Earlier Phase 1 artifacts still contained upstream startup behavior. The upstream install/update scripts are not bundled or invoked by the active build.

## Focused verification

```sh
make local-check
make test-smc
make local-build-for-testing
```

`local-check` builds then inspects identity, excluded products/symbols, and bundled licenses without starting the application. `test-smc` runs the existing standalone XCTest suite with fake driver/XPC/service boundaries, testing both architecture branches without installing or running a privileged helper. `local-build-for-testing` compiles the hosted Xcode tests but does not execute them.

The Xcode `Tests` target uses Therm as its test host. Running ordinary `xcodebuild test` would launch that app; run only when you intend to launch the local app. Do not confuse a successful build or mocked test run with a verified native UI or actual sensor compatibility.

## Identity and storage

- App/product: `Therm.app`, executable `Therm`, bundle/preferences domain `com.kidusshun.Therm`.
- Application data: `~/Library/Application Support/Therm/`; the existing database is under `lldb/`, and file logging uses `Therm.log` in this directory.
- Database fallback: the process's temporary directory plus `Therm/`, separate from upstream's `Stats/` fallback.
- Desktop widget, remote keychain, login item, and helper sources retain separate Therm identifiers for reference, but are excluded from the active build. The app does not register their services, access credentials, or open their shared preferences suites.
- Frameworks, tools, and tests use the same Therm bundle prefix.

No preferences, files, keychain entries, login items, or helper installation belonging to an existing Stats app are migrated, reset, or removed. No application data is read or written by the build-verification script.

## Signing and helper boundaries

The upstream author's fixed signing-team settings and team metadata have been removed. Local verification is unsigned and does not register application groups or establish a production signing identity. A later signed build needs the owner's actual team and matching entitlement provisioning.

The active Therm scheme no longer builds or embeds the upstream helper/tool, login item, desktop widget, Bluetooth, Clock, or Remote products. Only the app, Kit, and seven local monitoring modules are built. `THERM_READ_ONLY` excludes SMC write implementations from Kit, GPU, and Sensors. Upstream target definitions and legacy source remain as references; they are not supported alternate Therm build entry points. The helper client was moved to `SMC/LegacyHelperClient.swift` outside the build for mocked regression tests.

The default build has no launch-at-login registration, update checks, remote transport, public-IP lookup, ICMP/HTTP connectivity probes, location request, global keyboard monitor, or process-kill action. Module notification implementations are excluded. The shared notification utility defaults off and cannot request permission; explicit opt-in belongs to Phase 12. General preferences retain local display choices only. Network monitoring reads route interface counters, not destinations or Wi-Fi details.

The upstream release workflow and signing/notarization Make recipes have been removed. Personal packaging will be introduced in Phase 14. The remaining check workflows are ordinary source/build checks; this task did not trigger them or push changes.

For an artifact built before Phase 2, use fresh derived data once so removed embedded products cannot linger:

```sh
make local-build LOCAL_DERIVED_DATA="$PWD/build/phase2"
python3 Kit/scripts/check-therm-build.py build/phase2/Build/Products/Debug/Therm.app
make test-local-network
```

`make local-check` verifies identity, bundled licenses, excluded embedded products, and the absence of remote/helper/write symbols from active frameworks. `make test-smc` keeps testing the upstream SMC algorithms with mocked hardware; its write tests do not imply write support in Therm. The local network tests exercise the actual reader with fake OS counters and a deterministic clock.

See [Phase 2 verification](PHASE_2_LOCAL_READONLY.md) for runtime results and the native UI verification limitation.

## Implementation references

- [Implementation plan](../IMPLEMENTATION_PLAN.md)
- [PRD baseline](THERM_PRD.md)
- [Phase 1 build record](PHASE_1_BASELINE.md)
- [Dependency provenance and licenses](DEPENDENCIES.md)
