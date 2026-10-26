# Phase 1 baseline record

Date: 2026-10-26  
Result: Phase 1 complete. Build and artifact isolation verified; runtime validation is deferred to the later stages specified below.

## Environment and starting point

- Repository: `kidusshun/therm`; upstream `exelban/stats`.
- Starting commit: `5cf09a8cb0561ff24c28be4e5374d579d0601818`, upstream `v3.0.23`.
- Implementation branch: `therm/phase-1-baseline`.
- Hardware: Apple M4 Pro, arm64.
- Host: macOS 27.0.1, build `26A434`.
- Xcode: 27.0, build `27A266a`, selected at `/Applications/Xcode.app/Contents/Developer`.
- Swift compiler: 6.4; existing project Swift language mode remains 5.0. Swift 6 language-mode migration is intentionally staged separately.

## Unmodified upstream result

Before source changes, ran:

```sh
xcodebuild -project Stats.xcodeproj -scheme Stats -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath /tmp/therm-phase1-20261026/upstream-derived \
  -resultBundlePath /tmp/therm-phase1-20261026/upstream.xcresult \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= build
```

Result: `BUILD SUCCEEDED`. No application or helper was launched. Upstream build-script notes included the always-running widget-version synchronizer and optional SwiftLint script. SwiftLint was absent; App Intents metadata extraction also emitted a no-dependency warning. No source changes were produced by this baseline build.

## Implemented identity and workflow changes

- Product `Therm.app` and executable `Therm`, with bundle/preferences domain `com.kidusshun.Therm`. Existing Xcode project, app target, and Swift module names remain `Stats`; a `Therm` scheme provides the local entry point.
- Changed app-owned framework, widget, login-item, test, helper, and SMC-tool bundle IDs to the Therm prefix. Deployment settings now target macOS 15.0.
- Isolated the database, temporary fallback, file log, widget preferences suite, and inherited keychain service from the original app. No upstream data or credentials are migrated.
- Matched renamed helper paths, daemon filename, Mach service, and associated app ID. Removed the upstream fixed signing-team settings and legacy helper authorization declarations; helper certificate-validation code was retained, and no registration was performed.
- Disabled inherited install/uninstall/update scripts before their original bodies execute. Retargeted the updater's bundle selection away from Stats; removal of the updater/runtime requests remains Phase 2 work.
- `make`, `make build`, and `make local-build` now use a local unsigned arm64 Debug workflow. Release/archive/notarization commands are not dependencies of this workflow.
- Removed the build phase that rewrote the widget source plist. App/widget version `3.0.23`, build `851`, now expands from matching Xcode build settings; artifact checks enforce the match.
- Bundled verbatim Stats MIT, LevelDB BSD, and Snappy license notices. Preserved the canonical license files and original source headers.
- Added development instructions, dependency provenance, and build-artifact verification.

## Verification results

- `make local-check`: passed. The arm64 Debug build succeeds and the actual app and embedded bundle manifests have the expected identifiers, names, minimum OS, matched widget suite/entitlements, matched versions, helper service paths, and license contents.
- `make test-smc`: passed. The existing mocked suites executed 76 Intel-branch tests and 90 arm64-branch tests, with zero failures: 166 test executions total. Driver, XPC, and service operations are faked by the upstream standalone harness.
- `make local-build-for-testing`: `TEST BUILD SUCCEEDED`. The hosted Xcode test bundle compiles against the renamed Therm executable; hosted tests were not executed because they would launch the application.
- The identity verifier correctly rejected the original upstream `Stats.app` at its bundle identifier check.
- All source plists/entitlements parse, project metadata validates, and `git diff --check` passes for the tracked changes.
- Shell syntax checks pass for the three maintenance scripts. Invoking each returns exit status 1 and the Phase 1 disabled message before maintenance actions run.
- Original `LICENSE` is byte-identical to the starting commit; all three bundled license copies match their canonical files.

Local logs are under `/tmp/therm-phase1-20261026/`: `upstream-build.log`, `upstream.xcresult`, `therm-build.log`, `smc-tests.log`, and `test-build.log`. These are development-machine artifacts and are not required to build the repository.

## Remaining limits

The artifact is unsigned. No signing team, provisioning profile, helper registration, login startup, or notification permission was configured. The original runtime contains features and startup behavior scheduled for Phase 2, so the app remains unlaunched. Native UI, sensor access, runtime coexistence, resource use, and macOS 15 compatibility have not been verified.

The higher deployment target exposes deprecation warnings in retained upstream APIs, including legacy ServiceManagement, reachability, and Wi-Fi interfaces. Their removal or replacement belongs to the relevant containment/provider stages; a successful incremental build does not mean those APIs were modernized.

The next implementation task is [Step 2 of the plan](../IMPLEMENTATION_PLAN.md#step-2--make-the-fork-local-and-read-only): contain inherited network, helper, permission, and optional-feature startup paths before running Therm.
