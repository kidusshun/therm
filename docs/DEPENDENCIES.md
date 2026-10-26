# Dependency provenance

Inventory for the Phase 1 baseline, reviewed 2026-10-26. This records the retained upstream dependencies; optional components are not endorsements or promises of v1 support.

## Stats code and resources

The fork starts at upstream Stats commit `5cf09a8cb0561ff24c28be4e5374d579d0601818` (`v3.0.23`). The root [MIT license](../LICENSE) and upstream copyright headers are preserved. A verbatim copy is bundled as `Therm.app/Contents/Resources/Licenses/Stats-MIT.txt`.

System-monitor modules, helper/tool sources, widgets, login-item sources, localization files, artwork, and other checked-in resources retain their upstream provenance. This phase adds no externally generated artwork, commercial assets, or new package dependencies. Recheck separately attributed resources before a later public release.

## Bundled LevelDB and Snappy

The current build links the checked-in static archive at `Kit/lldb/libleveldb.a`, through the Objective-C wrapper in `Kit/lldb/lldb.m` and the checked-in public headers. The upstream rebuild procedure is `Kit/scripts/build-leveldb.py`; it records:

- LevelDB 1.23 at `068d5ee1a3ac40dabd00d211d5013af44be55bea`.
- Snappy 1.3.1 at `9c28114a38866f6deeaa826db918293bc28ae410`.
- Pinned source checksums, header checks, and arm64/x86_64 archive assembly.

This phase does not rebuild or independently reproduce the binary archive. Its versions are the upstream recipe's declared inputs. The ordinary local build does not download these sources or require CMake.

The original [LevelDB license](../Kit/lldb/LICENSE.txt) and [Snappy license](../Kit/lldb/Snappy-LICENSE.txt) remain in place and are copied verbatim into the built app's `Licenses/` directory as `LevelDB-BSD.txt` and `Snappy-BSD.txt`. Both contain BSD redistribution terms; the complete supplied Snappy notice, including its benchmark-data notes, is preserved.

SQLite history is planned for a later phase; this baseline continues building the existing LevelDB-backed implementation.

## Apple SDKs and optional system integrations

AppKit/Cocoa, Foundation, SwiftUI, WidgetKit, IOKit, ServiceManagement, Security, UserNotifications, CoreWLAN, CoreLocation, DiskArbitration, and other linked system frameworks come from the selected Apple SDK. Runtime usage and private hardware APIs still require the planned compatibility review.

The project retains an optional Intel Power Gadget framework reference. It is not fetched or required by the verified arm64 build; Intel support is outside the initial Therm scope. Phase 2 removes tools, helpers, desktop widgets, and peripheral/remote modules from the active app dependency graph and bundle. Their upstream source and target definitions remain for reference. The privileged client is retained outside the build only for mocked regression tests. No new package dependency was added.

The Xcode project has no Swift Package Manager references. No CocoaPods/Carthage fetch is part of the local build. SwiftLint is an optional local executable used by an inherited build script; no installer or package download runs when it is absent.

## Project development skills

Project-local agent skills are vendored under `.agents/skills/` from `t3dotgg/tstack` revision `7de017b3fc9d50c03cf3ecb98fb71e0ca65a78bd`. Installed skills are `sol-loop`, `file-pr`, and `babysit-pr`, plus their comment-formatting dependency `leaving-pr-comments`. The watcher fallback uses Python's standard library and the existing Git/GitHub CLI tools; it is not run by installing the skill.

The upstream MIT license and copyright notice are retained in [tstack-LICENSE.txt](../.agents/skills/tstack-LICENSE.txt). These development-only files are not bundled into Therm.app. See [skill provenance](../.agents/skills/README.md).

## Updating this inventory

When adding or replacing a dependency, record its source, exact revision/version, applicable license, and whether code or a binary is vendored. Preserve full notices in the source tree and distribution materials. Update `Licenses/` alongside the canonical notice files; `make local-check` verifies the bundled copies byte for byte.
