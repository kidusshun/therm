# Monitoring layer — Phase 4

The root Swift package was scaffolded with `swift package init --type library --name ThermMonitoring`. The command-scaffolded `ThermSnapshotProbe` executable exercises the same production provider, collector, and snapshot store without loading Kit, legacy module views, or the application. There are no external package dependencies.

## Boundaries

- `ThermMonitoring` uses Foundation and Observation, with Swift 6 concurrency checks. Models are immutable, Codable, Sendable value types. Preferences and alert rules are explicit values; the package never reads UI preference stores.
- `ThermSMC` compiles the exact existing `SMC/smc.swift` and `SMC/ThermalSensors.swift` sources in Swift 5 mode, with `THERM_READ_ONLY` in every package configuration. This keeps the validated transport unchanged while confining a new connection to `SMCThermalProvider`'s actor. No helper or write interface is exposed.
- `MetricProvider` supplies a stable metric ID, source, timestamped result, explicit failure, and baseline-reset hook. It has no visibility/view/module dependencies. The thermal provider detects the M4 Pro through native sysctl metadata; unsupported hosts receive an explicit unavailable result.
- `MonitoringCollector` owns the bounded recurring schedule as of Phase 6, with separate fast/process/capacity cadences, profile changes and sleep/wake baseline resets. It fans out reads, publishes each completion separately and holds one occupied slot per provider until the read actually returns. Explicit collection passes remain available to the standalone probe.
- `SnapshotStore` owns current state off the main actor. Each subscriber has a bounded latest-value stream with one pending snapshot; slow presentation subscribers do not queue every sample. This is not a lossless history log. Later history aggregation must account for gaps and remain bounded.
- `MonitoringPresentation` accepts snapshots on the main actor and supports Observation. AppDelegate owns the stream and coalescing lifecycle tasks and cancels them at termination. Kit links the package once; retained module views consume snapshots from the same collector rather than starting their own readers.

The old interface remains operational through snapshot adapters. Its production constructors no longer create legacy readers, including optional GPU-utilization collection; legacy source remains for reference and focused tests. Persistence replay remains removed. Future UI/history/alert/explanation code consumes these snapshots without constructing the old module views. See [Phase 6 ownership and validation](SAMPLING_COORDINATOR.md).

All required native providers are supplied by `NativeProviders.make()`. The standalone probe can make two bounded explicit passes or exercise the recurring coordinator with `--coordinator`. See [native provider contracts and observations](NATIVE_PROVIDER_VALIDATION.md).

## Identity, units, and freshness

Metric IDs are fixed enum values. Sensor IDs are source-qualified SMC keys, with location confidence, eligibility for the CPU default, and per-sensor units retained. Process identities pair a PID with a native birth token; only name and CPU percentage belong in process values, without executable paths or arguments.

Overall CPU uses machine-normalized 0–100%; process CPU uses one core as 100% and may exceed it. Capacity/memory values are bytes; rates are bytes per second (read/receive, write/transmit), time estimates are seconds, and temperatures are Celsius internally. Unknown subfields are optional rather than manufactured zeros. The DTOs separate battery health and disk capacity from fast readings so Phase 6 can schedule them every 30 seconds.

`SampleTime` retains wall time for history and monotonic uptime for age/rate/duration calculations. `MetricReading.currentValue(at:)` and `status(at:)` reject expired, future, and invalid ages. Default deadlines are fast six seconds, processes fifteen seconds, capacity ninety seconds. The coordinator assigns three configured intervals to new acquisitions, including nested sensors: fast 6/3/15 seconds for normal closed/open/saver; processes 15/30; capacity 90. It never renews an existing acquisition's time or deadline. A failure immediately replaces its previous live value with nil and preserves its status/source. Gap epochs reject late completions across sleep/wake.

Consumers use `currentValue(at:)`, `SnapshotStore.current(at:)`, or `MonitoringPresentation.currentSnapshot(at:)` when reading live data. Materializing an effective snapshot removes expired numerical values, including individual sensor measurements inside a still-current list. Available zero values, such as stopped fans, remain valid. A raw snapshot is an acquisition record, not a promise that its values remain current forever.

New stores always start with missing values. Decoding a historical snapshot never hydrates a live store. The legacy Reader initializer also no longer loads a persisted value or invokes callbacks with an old reading at launch. Historical data remains separate from current measurements.

## Verification

```sh
swift test
swift run ThermSnapshotProbe
make local-build LOCAL_DERIVED_DATA="$PWD/build/phase4"
python3 Kit/scripts/check-therm-build.py build/phase4/Build/Products/Debug/Therm.app
python3 Kit/scripts/test-thermal-models.py build/phase4/Build/Products/Debug
```

Twelve package tests passed, along with the unsigned arm64 Debug app build, artifact identity/read-only checks, and all eleven Phase 3 regressions. Logs: `/tmp/therm-phase4-package.log`, `/tmp/therm-phase4-build.log`, `/tmp/therm-phase4-artifact.log`, `/tmp/therm-phase4-thermal-regressions.log`. Standalone probe symbols contain no fan-write methods. Package tests cover monotonic deadlines, separate sampling classes, sensor expiry within a fresh list, unavailable cold start, deterministic mock scenarios, default CPU eligibility, independent failed providers, wrong result identity, provenance after failure, four consumers receiving the same immutable snapshot, main-actor presentation, and provider execution away from the main thread. Mock scenarios cover idle, elevated load, charging, serious thermal state, missing sensors, stale data, and denied access.

The live standalone probe on the M4 Pro at `2026-10-27T05:29:06Z` produced 24 source-qualified sensor records through the new actor/provider/store path. Its JSON is at `/tmp/therm-phase4-snapshot.jsonl`; build diagnostics are separate. It loaded no legacy views, launched no application/helper, and did not modify hardware. This verifies the data boundary, not independent physical mapping or native visual acceptance. The remaining physical/visual limitations from [Phase 3](HARDWARE_VALIDATION_M4_PRO.md) remain open. Hosted legacy Xcode tests retain their previously documented updater-API failure; they are not claimed passing.

## Review

Phase 4 starts at `9df0f8615d2eb67e45dcdcd672edee27666b7465`. Only the package, its app integration, persistence-replay removal, focused tests, and related documentation are in scope. Previously approved Phase 3 behavior and future provider/scheduling/UI work are excluded. Sol round 1: APPROVE with no in-scope findings; GPT-6.1 Sol on verified xhigh, full access requested. The reviewer reran all twelve package tests and whitespace checks, with no source edits or app/helper launches. No fixes or declined findings; before/after behavior diff remains 19 files, +920/−15. Usage was not exposed. Nothing was pushed. Pending physical and visual gates remain separate.
