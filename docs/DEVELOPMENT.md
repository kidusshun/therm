# Local Therm development

This repository is the `kidusshun/therm` development fork for Therm. Implementation starts from upstream `5cf09a8cb0561ff24c28be4e5374d579d0601818`. The current branch is `therm/phase-1-baseline`; `origin` is the personal fork and `upstream` is `exelban/stats`.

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

Do not launch the Phase 1 artifact yet. Phase 2 still needs to remove inherited runtime network requests, optional-module polling, permission prompts, and helper startup paths. The upstream install, uninstall, and update scripts return an error immediately in this fork. Their original bodies remain as upstream reference until removal in Phase 2. Upstream release recipes and workflows also remain reference material; the local build does not invoke them.

## Focused verification

```sh
make local-check
make test-smc
make local-build-for-testing
```

`local-check` builds then inspects the resulting bundles, helper manifest, app-group consistency, version metadata, and bundled licenses without starting the application. `test-smc` runs the existing standalone XCTest suite with fake driver/XPC/service boundaries, testing both architecture branches without installing or running a privileged helper. `local-build-for-testing` compiles the hosted Xcode tests but does not execute them.

The Xcode `Tests` target uses Therm as its test host. Running ordinary `xcodebuild test` would launch that app; defer hosted-test execution until Phase 2 contains startup behavior. Do not confuse a successful build or mocked test run with a verified native UI or actual sensor compatibility.

## Identity and storage

- App/product: `Therm.app`, executable `Therm`, bundle/preferences domain `com.kidusshun.Therm`.
- Application data: `~/Library/Application Support/Therm/`; the existing database is under `lldb/`, and file logging uses `Therm.log` in this directory.
- Database fallback: the process's temporary directory plus `Therm/`, separate from upstream's `Stats/` fallback.
- Widget suite: `$(TeamIdentifierPrefix)com.kidusshun.Therm.widgets`, expanded into both app and widget metadata and matched by their entitlements. With signing disabled the prefix is empty. Existing widget readers resolve it through `AppIdentity.widgetSuiteName` without force-casting a team ID.
- Inherited remote keychain service: `com.kidusshun.Therm.remote`. Remote/account functionality is scheduled for removal; the fork does not migrate upstream's credentials.
- Embedded login item: `com.kidusshun.Therm.LaunchAtLogin`.
- Embedded helper/service: `com.kidusshun.Therm.SMC.Helper`, with matching daemon filename, executable path, Mach service, and associated app ID.
- Frameworks, tools, and tests use the same Therm bundle prefix.

No preferences, files, keychain entries, login items, or helper installation belonging to an existing Stats app are migrated, reset, or removed. No application data is read or written by the build-verification script.

## Signing and helper boundaries

The upstream author's fixed signing-team settings and team metadata have been removed. Local verification is unsigned and does not register application groups or establish a production signing identity. A later signed build needs the owner's actual team and matching entitlement provisioning.

The upstream legacy `SMPrivilegedExecutables`/`SMAuthorizedClients` declarations were removed rather than granting their signing authority to the fork. The inherited helper is built under a separate name for dependency compatibility; it is not installed, activated, or a validated Therm helper. Its runtime certificate-validation code is retained. If the hardware probe proves a read-only helper necessary, implement and validate that interface and its signing requirements in the relevant later stage, with explicit approval before registration.

## Implementation references

- [Implementation plan](../IMPLEMENTATION_PLAN.md)
- [PRD baseline](THERM_PRD.md)
- [Phase 1 build record](PHASE_1_BASELINE.md)
- [Dependency provenance and licenses](DEPENDENCIES.md)
