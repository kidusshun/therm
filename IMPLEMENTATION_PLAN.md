# Therm implementation plan for the Stats fork

Created: 2026-10-26  
Status: Phases 3–6 are implemented and code-reviewed: Phases 3 and 5 approved after two scoped Sol rounds each; Phase 4 approved in one round; Phase 6 approved in two initial rounds plus two scoped rounds for native UI findings. Deliberate idle, charging and real OS sleep/wake provider integration have passed. Acceptance remains partial. Independent physical sensor-location confirmation and menu-bar popup checks remain open. Disk preview and CPU frequency-placeholder fixes pass native rechecks and scoped Sol review. See [hardware validation](docs/HARDWARE_VALIDATION_M4_PRO.md) and [sampling validation](docs/SAMPLING_COORDINATOR.md).
Specification: [Therm PRD](docs/THERM_PRD.md), copied from the agreed Therm specification on this date.  
Fork: https://github.com/kidusshun/therm  
Upstream baseline: `exelban/stats` at `5cf09a8cb0561ff24c28be4e5374d579d0601818` (`v3.0.23`).

## Outcome and approach

Turn this fork into Therm, a native, local macOS monitor with a new SwiftUI interface. Reuse useful Stats measurement routines, refactor them behind independent providers, and replace its module-oriented presentation with one combined menu-bar item, a summary popover, detail views, and settings.

The default experience should answer four questions: how hot is the Mac, what is consuming resources, what activity may explain the warmth, and whether macOS reports thermal pressure. Temperature and interpretation take priority over displaying every available counter.

Scope is Apple Silicon and macOS 15+ first, with M4 Pro validation. The PRD names macOS 15.7.7 as the original acceptance environment. The current development host reports an Apple M4 Pro, macOS 27.0.1, full Xcode selected, and Swift 6.4. Record actual test environments; a successful run on this host does not establish compatibility with macOS 15. Keep macOS 15 compatibility as a separate validation task.

Phase 1 has been implemented and verified with unsigned arm64 builds, artifact checks, and mocked tests. The application and helper have not been launched. Sensor validation, helper installation, UI redesign, and performance measurement remain later work.

## Working rules

- Work in this fork and preserve upstream Git history, copyright headers, and applicable license notices. Use a feature branch for implementation; keep upstream changes distinguishable from Therm changes.
- Continue from `Stats.xcodeproj`. If a separate monitoring package is introduced, scaffold it with `swift package init --type library`; use framework commands/templates for new targets or projects.
- Introduce Swift 6-compatible boundaries incrementally; record existing build issues before changing the whole project's language mode.
- Use only pnpm if ancillary Node tooling is needed. TypeScript must use explicit types without the `any` keyword. Do not introduce Node tooling solely for this native app.
- Do not run paid model, search, scraping, image/video, or compute APIs without explicit approval specifying the service, call count, and estimated cost. The product needs no external AI calls.
- Use the shared T3 preview for UI review where supported. A browser mockup validates a design, not a running macOS app. Verify native behavior with native screenshots and interactions as well. Report an attachment/preview blocker explicitly; do not claim an iOS/Android Device panel is a live macOS preview. Keep the supported preview open at handoff.
- Build only when appropriate for the current work; do not repeatedly build during a running local preview server. If web tooling is introduced, use `pnpm typecheck` during that workflow. Native Swift checks use the relevant package/Xcode targets.
- Helper registration and login startup remain separate opt-ins. Creating this plan authorizes neither installation nor enabling startup.

## Preparation completed

- [x] Fork `exelban/stats` to `kidusshun/therm`.
- [x] Clone to `/Users/mac/Documents/code/personal/therm`.
- [x] Set `origin` to the personal fork and add `upstream` for the original project.
- [x] Verify local HEAD matches the upstream baseline and copy the agreed PRD into this clone.
- [x] Write this implementation sequence.

## Step 1 — Establish an independent development baseline

**Start in:** `Stats.xcodeproj`, `Stats/Supporting Files/Info.plist`, the shared Xcode schemes, `Makefile`, and existing `Tests/`.

- [x] Create a Therm implementation branch from the recorded baseline and document local build prerequisites.
- [x] Inspect the existing scheme, dependencies, build scripts, signing configuration, and deployment targets. Capture an initial arm64 Debug build result without launching the application.
- [x] Define a distinct Therm bundle identifier, app display name, preference domain, application-support directory, and any app-group identifiers. Never reuse the original app's preferences, database, helper identity, or keychain entries.
- [x] Keep the existing Xcode project/targets initially where practical; rename internals only when required, so identity changes do not become an unrelated project rewrite.
- [x] Document a local `xcodebuild` workflow and focused test commands. The original upstream `make build` entered the release pipeline; the fork's default and `build` targets now use the local workflow described in [DEVELOPMENT.md](docs/DEVELOPMENT.md).
- [x] Preserve MIT attribution and track licenses for retained dependencies and assets.

**Complete when:** there is a recorded local build baseline and a distinct app identity that can coexist with Stats. Do not launch until Step 2 has contained the inherited startup paths.

## Step 2 — Make the fork local and read-only

**Start in:** `Stats/AppDelegate.swift`, `Kit/plugins/SystemStats.swift`, `Kit/plugins/Updater.swift`, `Kit/module/reader.swift`, `Kit/helpers.swift`, `Kit/process.swift`, `Modules/Remote/`, `Modules/Net/`, `Modules/Sensors/`, and `SMC/Helper/`.

- [x] Remove Remote module construction, account/authentication flows, MQTT/remote-control connections, remote metric sends, and account/support prompts from startup and runtime paths.
- [x] Remove update checks, upstream update/download links that execute updates, public-IP requests, reachability probes, and inherited background schedules. The v1 monitor should not initiate external network traffic.
- [x] Remove fan writes and all fan-control UI/helper paths while retaining read-only RPM sampling. Remove helper update/registration calls from startup; do not install or activate the upstream helper.
- [x] Remove process-killing controls and related user actions. Distinguish app/subprocess lifecycle cleanup from controls that terminate unrelated monitored processes.
- [x] Remove Bluetooth/peripheral batteries, clocks, desktop widgets, remote monitoring, and their sampling from the active app. Update target dependencies/resources so excluded features cannot initialize indirectly.
- [x] Keep notifications and login startup off by default. Remove implicit permission prompts from startup and threshold delivery.
- [x] Remove upstream credentials, signing/notarization assumptions, and release automation from the Therm development path without modifying the user's existing Stats installation or data.

**Complete when:** startup and an idle run have no external requests, permission prompts, helper actions, fan writes, or unrelated feature polling. Verify this with inspected call paths and an observed local run after containment.

## Step 3 — Prove real M4 Pro temperature access

**Start in:** `SMC/smc.swift`, `Modules/Sensors/readers.swift`, `Modules/Sensors/values.swift`, `Modules/CPU/readers.swift`, and existing SMC tests.

- [x] Create a small read-only probe using existing test infrastructure or a command-scaffolded executable package. Discover CPU/GPU thermal-zone keys, battery temperature, and fan RPM on the actual M4 Pro.
- [x] Record hardware identifier, OS version, sensor key, source API, unit, location confidence, access requirements, and sample timestamps in a hardware-validation note.
- [ ] Validate mappings at idle, while charging, and during ordinary development/browser/creative work against comparable trusted readings from the same locations.
- [x] Replace misleading per-core temperature labels with thermal-zone labels. Compute the default CPU temperature as the maximum of current validated CPU zones, never the upstream CPU reader's average or an unrelated fallback.
- [x] Represent unsupported, denied, stale, and failed reads explicitly. Never convert an unavailable reading to zero or silently keep an old value looking current.
- [x] Establish whether unprivileged access is sufficient. If access requires a helper, document the evidence and implement a minimal read-only authenticated interface only for the missing measurements. Registration requires explicit approval; denial must leave ordinary monitoring usable.

Implementation verified by build and tests; charging and deliberate user-idle captures are recorded. The independent reference matches all 21 available mapped keys at the value/decoder level; physical location labels remain inferred. See [hardware note](docs/HARDWARE_VALIDATION_M4_PRO.md).

**Complete when:** genuine CPU/GPU zone readings are demonstrated and their limitations documented, with fan RPM validated where available. If genuine processor readings remain inaccessible, report a feasibility blocker before investing in live dashboard polish. UI design with mock data may proceed independently.

## Step 4 — Separate data collection from presentation

**Start in:** `Kit/module/reader.swift`, `Kit/module/module.swift`, `Kit/types.swift`, and each retained module's `main.swift` and reader files.

- [x] Introduce typed `MetricSnapshot`, `SensorReading`, `ProcessUsage`, `MetricAvailability`, `MonitoringPreferences`, `AlertRule`, and incident models in an independent monitoring layer.
- [x] Include stable identifiers, sources, units, timestamps, and explicit availability. Use optional values for unavailable metrics and document invalidation/stale deadlines per sampling class.
- [x] Give providers timestamped reads and explicit failures. Remove dependencies on popup visibility, view classes, global module construction, and UI preference stores.
- [x] Publish immutable snapshots through a small observable presentation adapter. Keep collection/storage away from the main actor; keep AppKit/SwiftUI changes on the main actor.
- [x] Provide deterministic mock snapshots for idle, elevated load, charging, serious thermal state, missing sensors, stale data, and denied access.
- [x] Stop hydrating an old persisted reading as if it were a fresh measurement at launch.

Implementation: [independent monitoring package and migration boundary](docs/MONITORING_ARCHITECTURE.md). Twelve package tests, the unsigned app build, artifact checks, eleven retained thermal regressions, and the live standalone snapshot probe passed. The app performs one explicit thermal collection through this layer; remaining native providers and replacing legacy recurring polling are Steps 5 and 6. Scoped code review approved in one Sol round with no findings.

**Complete when:** the same providers can feed the new UI, history, alerts, and explanations without instantiating the old module views, with one failed provider leaving the others usable.

## Step 5 — Update the required metric providers

**Start in:** `Modules/CPU/readers.swift`, `Modules/RAM/readers.swift`, `Modules/Battery/readers.swift`, `Modules/Net/readers.swift`, `Modules/Disk/readers.swift`, and the sensor adapter from Step 3.

- [x] CPU: retain useful Mach-counter logic, expose overall 0–100% and per-core usage, and collect load averages/uptime through native APIs.
- [x] Processes: replace `ps`/`top` sampling with native enumeration and CPU-time deltas. Return the five highest CPU consumers, use one-core-based percentages, and handle process exits, PID reuse, permission failures, and disappearing names.
- [x] Memory: expose usage breakdown, compression, swap, and actual system pressure with validated units and failure handling.
- [x] Battery: expose charge, charging state, power source, health, battery temperature, and remaining-time estimates when supported. Handle desktops/missing batteries and charging transitions explicitly.
- [x] Network: compute per-interface and combined rates from native counters and monotonic elapsed time; exclude loopback from combined totals and handle inactive/replaced interfaces. Do not collect destinations or require Wi-Fi location permission for throughput.
- [x] Disk: prioritize startup-volume free space and supported system I/O throughput. Avoid double-counting storage-device ancestry and distinguish unavailable throughput from zero activity.
- [x] Thermal state: observe `ProcessInfo.thermalState` and changes independently of sensor temperature. Keep thermal pressure distinct from numerical temperatures.
- [x] Remove production polling via `top`, `ps`, `nettop`, `ioreg`, `uptime`, `pmset`, or `powermetrics` from retained monitoring paths. Optional GPU utilization/frequency/power work stays after required v1 measurements.

Implementation and actual-host observations: [native provider validation](docs/NATIVE_PROVIDER_VALIDATION.md). All 23 package tests, the unsigned app build, artifact checks and eleven retained thermal regressions pass. Two bounded native collection passes produce all ten metric families, with partial process access and sampling-window limitations documented. Scoped Sol review approved in two rounds after one CPU display-format fix; timing migration and duplicate-reader removal remain Step 6.

**Complete when:** each required metric matches comparable system observations within documented sampling differences. Focus tests on normalization, PID reuse, rate deltas, counter resets, and unsupported data.

## Step 6 — Implement one bounded sampling coordinator

**Start in:** the independent monitoring layer, `Kit/plugins/Repeater.swift`, reader lifecycle logic, and sleep/wake hooks.

- [x] Sample fast metrics every two seconds with the popover closed and every second while it is open; update processes every five seconds and capacity/battery-health fields every 30 seconds.
- [x] Add the battery-saver profile: five-second fast sampling and ten-second process sampling.
- [x] Prevent overlapping reads and unbounded work queues; isolate slow/failing providers. Cancel old schedules before applying settings changes.
- [x] Use monotonic elapsed time for rates, utilization, and alert durations, and wall time for persisted history.
- [x] Establish baselines on first reads and after wake, counter decreases, reconnection, or interface replacement. Pause polling during sleep; never report invented spikes during recovery.

Implementation: [single coordinator, lifecycle and retained-consumer migration](docs/SAMPLING_COORDINATOR.md). Production module constructors no longer instantiate legacy readers. Thirty-two package tests, the app build, artifact checks, fourteen thermal regressions, six presentation regressions and bounded native probes pass. Scoped review approved the initial migration in two Sol rounds after fixing separate-widget unavailable masks and combined-popover snapshot replay. A third scoped round approved root-drive selection in Disk preview and explicit unavailable CPU frequency placeholders; a fourth approved a Sensors width constraint and focused regression after a reproduced startup-state clipping defect. The interface-selector nit is deferred to settings work. Duration/history/alert consumers remain later steps, with their monotonic/wall-time inputs provided here. A completed OS sleep/wake cycle now verifies provider gap/reset/recovery through the production lifecycle-method harness; manual production-app visual acceptance remains pending.

**Complete when:** changing UI visibility or sampling preferences creates no duplicate timers, and sleep/wake or interface changes produce correct gaps and new baselines.

## Step 7 — Design the new interface with mock data

**Start in:** new SwiftUI presentation files hosted by the existing macOS app; use `Stats/Views/CombinedView.swift`, `Stats/Views/Dashboard.swift`, and existing popups as behavior references.

- [x] Define a compact temperature-first summary, expanded metric details, history views, and settings. Replace the existing information hierarchy and visual components rather than retaining the old module layouts.
- [x] Make the summary show CPU hottest-zone temperature, CPU utilization, macOS thermal state, the five top consumers, and one concise explanation. Put secondary counters behind detail navigation.
- [x] Establish typography, spacing, chart styles, accessible status colors, native materials, and system light/dark behavior. Use sentence-case labels; do not add all-uppercase eyebrow elements.
- [x] Exercise mock states for healthy readings, high load, charging, denied access, missing temperature, long process names, empty history, and stale sensors.
- [x] Open the supported shared T3 preview for design review and record its actual attachment status. Capture screenshots and relevant navigation/keyboard interactions; distinguish design mockups from native runtime verification.

Implementation: ten complete interface styles over one shared `SummaryModel`; see [interface styles](docs/INTERFACE_STYLES.md). The user reviews them after the remaining steps and picks one.

**Complete when:** the new visual direction covers normal and failure states and can be implemented without relying on the old Stats UI components. This step can start with mocks after Step 2; live integration depends on Steps 3–6.

## Step 8 — Ship the native menu-bar shell and live summary

**Start in:** `Stats/AppDelegate.swift`, `Stats/Views/CombinedView.swift`, new SwiftUI views, and the snapshot presentation adapter.

- [x] Host one combined menu-bar item showing CPU hottest-zone temperature plus overall CPU utilization. Render `—` for unavailable temperature without shifting to another sensor type.
- [x] Implement the new SwiftUI summary popover and native open/close, keyboard focus, dismissal, settings navigation, and menu-bar anchoring behavior.
- [x] Bind live snapshots, top-five processes, thermal state, and provider status. Explain that 100% for one process means one CPU core.
- [x] Keep collection running at the correct closed-popover cadence; opening the UI changes the schedule without starting duplicate readers.
- [x] Replace the old summary/module popup entry points and remove unreachable UI/resources after the new path is usable.

**Complete when:** the app has one live summary entry point, handles all mock failure states, and supports keyboard navigation, VoiceOver, reduced motion, and both system appearances.

## Step 9 — Add bounded SQLite history

**Start in:** `Kit/plugins/DB.swift`, the independent snapshot stream, and a dedicated Therm storage component.

- [ ] Keep Therm data separate from Stats' LevelDB files. Implement a versioned SQLite schema for ten-second numerical average/minimum/maximum aggregates, sensor identifiers, thermal state, and top-five process names/CPU values.
- [ ] Keep recent detailed readings in a bounded memory buffer and batch database writes off the UI thread. Do not persist arguments, executable paths, window titles, or network destinations.
- [ ] Retain up to 24 hours and enforce a total history budget of 50 MiB, including relevant SQLite sidecar files. Bound query work and memory use.
- [ ] Persist sleep/missing-data gaps without filling invented samples. Preserve spikes through aggregate minima/maxima.
- [ ] Handle schema migration, corrupt storage, and an explicit rebuild action. Clear-history removes measurements and incidents without resetting preferences.

**Complete when:** relaunch preserves valid history, older records are purged, size limits hold, and corruption recovery and privacy-field checks pass.

## Step 10 — Add detail screens and historical investigation

**Start in:** the new SwiftUI detail views and bounded history-query API.

- [ ] Implement CPU, memory, sensors, battery, network, and disk details using the new design language.
- [ ] Add 15-minute, one-hour, six-hour, and 24-hour ranges, recent peaks, spike timestamps, units, and accessible value summaries.
- [ ] Render gaps, partial availability, and empty/loading/error states honestly. Preserve chart scale and unit meaning across ranges.
- [ ] Connect spike selection to recorded top-five CPU consumers and thermal state without claiming proven causation.

**Complete when:** each required metric is discoverable, range selection is responsive, and retained spikes can be investigated across an app relaunch.

## Step 11 — Explain observed warmth locally

**Start in:** a deterministic explanation component fed by current/recent snapshots and history.

- [ ] Add sustained-load rules using top process names and observed CPU values, plus charging and macOS thermal-state context.
- [ ] Phrase associations as possible contributors: for example, “Charging may contribute to warmth.” Explain limited data when necessary.
- [ ] Never infer a specific app as the cause of WindowServer load without matching evidence, or declare the machine safe from battery temperature alone.
- [ ] Keep explanations short and stable across small sample changes. Invalidate them when their input becomes stale.

**Complete when:** fixture-driven scenarios produce accurate qualified summaries using no model, account, or external service.

## Step 12 — Add incidents and optional notifications

**Start in:** new alert/incident services; use `Kit/module/notifications.swift` as a reference, not the final timing engine.

- [ ] Implement defaults: CPU above 80% for 30 seconds; serious/critical thermal state for ten seconds; critical memory pressure for 30 seconds; startup free space below 10 GiB; battery below 20% while discharging.
- [ ] Use elapsed durations rather than consecutive sample counts. Missing/stale data and sleep must not advance sustained-condition time.
- [ ] Record each in-app incident once, require recovery before rearming, and apply a ten-minute notification cooldown per rule.
- [ ] Keep in-app incidents available when system notifications are off or denied. Request notification permission only through the user's explicit opt-in.
- [ ] Offer configurable numerical-temperature alerts initially off; do not invent a universal safe temperature threshold.

**Complete when:** duration, recovery, deduplication, cooldown, denial, stale-data, and sleep/wake scenarios pass with a controllable clock.

## Step 13 — Replace settings and onboarding

**Start in:** `Stats/Views/Settings.swift`, `Stats/Views/Setup.swift`, login-startup integration, and new SwiftUI settings.

- [ ] Expose menu-bar metrics, temperature units, normal/battery-saver sampling, alert rules, history deletion, and optional launch at login.
- [ ] Explain zone readings, unavailable sensors, and optional helper limitations during onboarding. Provide separate controls for notifications, startup, and any required helper.
- [ ] Keep startup and notifications initially off; use supported ServiceManagement APIs for the target macOS versions.
- [ ] If a helper was necessary in Step 3, expose status, controlled reconnection, timeout, and removal. Authenticate XPC callers and permit only fixed measurement requests; include the helper in performance measurements.
- [ ] Replace upstream support/account/update settings and retain a concise attribution/about view with applicable licenses.

**Complete when:** each opt-in can be accepted, denied, or reversed independently, preferences survive relaunch, and denied optional permissions leave basic monitoring usable.

## Step 14 — Verify performance and package a personal release

**Start in:** provider/core tests, integration tests, UI checks, local packaging configuration, and a validation record.

- [ ] Complete focused correctness checks for units, first samples, PID reuse, counter resets, interface changes, provider isolation, permission denial, history recovery, and alert timing.
- [ ] Exercise idle, charging/unplugging, browser video, CapCut, ordinary development workloads, sleep/wake, and relaunch on the M4 Pro. Record OS/toolchain/hardware details for every measured result.
- [ ] Run an eight-hour soak covering open/closed UI periods and sleep. Check timers, tasks, queues, memory, and database growth, and confirm no polling while asleep.
- [ ] Measure app plus helper if present: average CPU below 2% of one core with the popover closed, below 5% while open, and resident memory below 150 MiB in normal operation. Separate observed results from targets.
- [ ] Verify no external traffic and no forbidden persisted fields. Review retained resources/dependencies, build settings, and optional feature startup one final time.
- [ ] Verify native keyboard use, VoiceOver, reduced motion, both appearances, readable chart units, and all failure states. Keep the supported shared preview open at handoff and report any native-preview limitation.
- [ ] Package a local `.app`, record install/run instructions and known limitations, and validate supported macOS versions where available. Public distribution, notarized publishing, and automatic updates remain outside this release.

**Complete when:** the PRD acceptance record contains actual results, remaining compatibility gaps are explicit, and the local app is usable without unexpected permissions or background services.

## Delivery order and change boundaries

Land each numbered step as a focused change or small series, with its acceptance evidence. Steps 1–3 establish identity, scope, and hardware feasibility; Steps 4–6 establish the data layer; Steps 7–8 deliver the redesigned daily interface; Steps 9–13 complete product features; Step 14 gates the personal release. Mock-data UI design can proceed earlier as noted, but genuine processor temperature access remains a release prerequisite.

Steps 1–6 are implemented and code-reviewed, with the physical/visual gates above still open. The next planned product work is Step 7's mock-data interface design. Avoid broad file renames and optional GPU/power work. When updating from upstream later, merge deliberately, retain measurement fixes, and recheck that removed network/helper/control paths have not returned.
