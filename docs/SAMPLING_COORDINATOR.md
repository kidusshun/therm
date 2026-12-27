# Sampling coordinator — Phase 6

Phase 6 starts at `238d69792a29c6aebdc428e94a65998a43963bc9`, after the native providers' scoped approval. It changes sampling ownership and connects the retained presentation to snapshots. The new visual design, menu-bar shell, history, explanations and alerts remain later steps.

## Since 2026-12-27

The timings and the one-second heartbeat described further down were replaced to cut the app's cost by about 90%.

| | Closed | Window open | Saver, closed | Saver, open |
| --- | --- | --- | --- | --- |
| Tick, fast metrics | 10 s | 2 s | 20 s | 5 s |
| Processes | 30 s | 6 s | 60 s | 15 s |
| Capacity, battery health | 60 s | 60 s | 120 s | 60 s |

- There is one wakeup per tick and none in between. Slower readings are multiples of the tick, so they share it. The timer lets macOS shift it by up to a tenth.
- Ticks sit a third of the way into each interval of the clock, so every ten-second bucket of history gets exactly one closed reading.
- Rates need two readings. After launch or sleep the second follows the first after two seconds.
- Results are published once per round, when the last read of the round finishes. A read that hangs holds back its own round until the next tick, and no later one.
- The menu bar keeps the ten-second pace even while a window is open, because each redraw of it costs macOS more than a whole round of readings.
- Deadlines are still three intervals. Pauses over 25 seconds count as gaps.

Ownership, epochs, slots and sleep handling are as described below.

## Timing and ownership

`MonitoringCollector` owns one cancellable one-second heartbeat. Fast metrics are due every two seconds normally, every second with a popover open, or every five seconds in the explicit battery-saver profile. Processes are due every five seconds normally or ten seconds in saver mode. Startup capacity and battery health are due every 30 seconds in either profile. All elapsed calculations use monotonic uptime; wall dates remain attached to acquisitions for future history.

The heartbeat launches independent provider tasks and expires old data; it never waits for reads to finish. Each provider has one occupied slot, including baseline reset. A slow or cancellation-ignoring native call keeps its slot until it actually returns. Further ticks skip it rather than queueing requests, while other providers continue. Results publish separately and streams retain at most one pending snapshot per subscriber.

Configuration changes cancel and await the previous heartbeat before installing its replacement. They retain provider baselines and actual acquisition times. If a slower interval would outlive the last acquisition's deadline, the first new-profile read follows that acquisition's previous cadence; subsequent reads use the new interval. This avoids both a false stale gap and two nearly simultaneous counter reads. It also handles rapid changes before another acquisition. No settings change renews an existing value's timestamp or deadline.

Each newly acquired result gets a deadline of three configured intervals, including individual sensor measurements: fast 6/3/15 seconds for normal closed/open/saver, processes 15/30 seconds, capacity 90 seconds. This does not make a previously expired reading current. Heartbeat expiry publishes missing numerical values even when no provider completes. The selected CPU zone's own acquisition time survives the retained popup cache; reopening never restamps it.

Sleep/pause and stop cancel the heartbeat, invalidate current values, cancel provider work, and mark all baselines for reset. On resume/wake, an old call still occupies its slot but its old-epoch result cannot publish. Epoch checks also run inside the snapshot-store actor, covering a completion racing invalidation across actor hops. Every provider resets before its next read; the SMC provider drops its connection and reconnects. CPU/process/network/disk deltas establish new baselines rather than spanning a gap.

## App and retained views

AppDelegate owns the one collector, bounded snapshot stream, and a single coalescing lifecycle task. Popover identities track simultaneous windows without losing the open cadence when one closes. Workspace sleep/wake and the existing pause action control suspension. A remembered gap reset survives sleep and wake notifications arriving before the lifecycle task runs. Rapid UI events update the requested state rather than adding an acquisition queue.

General settings expose battery-saver sampling, initially off. The old per-module interval controls were removed because they no longer schedule reads. Existing visibility and presentation-preference callbacks replay the current effective snapshot; they never perform acquisition.

The monitoring package is linked once through Kit. CPU, memory, battery, network, disk and sensor modules consume its immutable values; their production constructors instantiate no legacy Reader. AppDelegate no longer constructs the optional GPU-utilization module. Old reader implementations remain available as upstream references and for focused tests, but do not run in the production path. Required GPU temperature zones still come from the sensor provider.

Consumers deduplicate by metric update so an unrelated provider completion does not append another chart point. Reopening a retained view replays current presentation values without requesting a sample. Overall CPU and per-core values are converted to the legacy view's fractions; top-process values retain one-core percentage semantics and the retained CPU/battery lists are bounded to five.

Missing required values cover retained numeric views with an unavailable state. The independent snapshot still preserves partial availability. The old memory presentation requires a current swap/pressure tuple, and the old disk presentation waits for capacity plus I/O; the later redesigned views can expose finer partial states. Unsupported legacy-only process memory/I/O and SMART panels explicitly say unavailable. Battery capacity/current/voltage/power/adapter fields and memory swap-page counts show unavailable rather than default zeros. Fan data without an independently known maximum is displayed as RPM, without an invented percentage. Startup capacity and aggregate system I/O are labelled separately in the retained disk item.

These are migration adapters for the old UI, not the Phase 7 redesign or a new historical chart system. The old charts are not a validated history database or wall-time range display.

## Verification

- `swift test`: 32 tests pass. The nine coordinator cases cover independent 2/5/30-second schedules, open/saver changes, repeated starts/configuration, one occupied slot for a slow cancellation-ignoring provider, successful peers during a stall, pause/wake/reset, store epochs rejecting late completions, nested sensor deadlines, expiry without completions, source acquisition time, and rapid profile changes without a false stale gap. Log: `/tmp/therm-phase6-package.log`.
- The unsigned arm64 Debug app build passes; log `/tmp/therm-phase6-build.log`. Artifact identity/read-only checks cover all eight embedded frameworks and every app binary; `/tmp/therm-phase6-artifact.log`.
- Fourteen retained thermal regression checks pass, including saver cache expiry and an RPM-only fan animation; `/tmp/therm-phase6-thermal-regressions.log`.
- The actual app survived a bounded 20-second startup smoke run. Its existing always-on debug logs recorded the startup marker and zero legacy Reader initialization or repeater-setup messages. Only the process launched by the harness was terminated. Log `/tmp/therm-phase6-app-smoke.log`; no open network sockets were observed by the end-of-run check in `/tmp/therm-phase6-app-sockets.txt`. This does not claim exhaustive network tracing or visual inspection.
- `.build/debug/ThermSnapshotProbe --coordinator` exercises the actual provider set with normal closed, open, saver, suspended and resumed states. Its bounded run includes a real 30-second capacity refresh, saver process interval, and recovery baselines; snapshots `/tmp/therm-phase6-schedule-snapshot.jsonl`, diagnostics `/tmp/therm-phase6-schedule-probe.log`. It launches no UI/helper and simulates the coordinator's sleep gap, not actual OS sleep.
- Whitespace validation passes. Hosted legacy Xcode Tests retain the earlier removed-updater-API failure and are not claimed passing.

Native visual acceptance is still blocked: selecting Therm through Computer Use reports “Computer Use permissions are not granted,” and the shared Device panel supports iOS/Android rather than this macOS app. The smoke run verifies process startup, not sidebar visibility, native controls, screenshots or appearance. Actual OS sleep/wake interaction, Phase 3 deliberate idle and independent same-location CPU/GPU comparison remain unverified. No helper, startup registration, notifications or hardware-control writes were enabled. Release performance targets and the eight-hour soak remain Step 14.

After code approval, the user deferred native Computer Use access and the deliberate-idle check, and reported no available trusted CPU/GPU temperature reference. No further captures or permission changes were attempted in response.

The final native schedule capture spans `2026-10-27T10:27:20Z`–`10:28:16Z`, 56.193 monotonic seconds and 117 published snapshots on the M4 Pro. Normal closed fast acquisitions were approximately 2.06–2.13 seconds apart; open acquisitions approximately 1.06 seconds; saver acquisitions approximately 5.24–5.28 seconds. Capacity refreshed at offset 30.493 seconds. A saver process acquisition at 41.656 followed the one at 31.560 by 10.096 seconds. Runtime scheduling jitter is recorded rather than claiming exact wall-clock intervals.

The suspended interval began at offset 47.718 and ended at 49.851 seconds, with no acquisitions in that gap. Resume first produced missing CPU/process/disk-rate baselines and missing combined network rates; subsequent fast data arrived at 51.968 and process data at 55.160. Stop invalidated the values again. The profile transition contained no stale-data gap and no back-to-back CPU reads. This was active-work validation, not deliberate idle, actual OS sleep, a performance benchmark or the release soak.

## Native acceptance follow-up, 2026-10-28

The user resumed physical validation and elected to perform native UI inspection manually. See [the user checklist](NATIVE_UI_ACCEPTANCE.md). The production Therm process was launched for that inspection and left open. A debugger could not attach (`attached to process, but could not pause execution; attach failed`), so no internal production-app trace is claimed.

A headless harness compiled the production `synchronizeMonitoring`, `monitoringWillSleep`, `monitoringDidWake` methods and their native workspace registrations verbatim, with the real collector/store/providers, normal closed-popover settings and no pause. The authorized `pmset sleepnow` attempt at `04:10:20Z` produced workspace sleep/wake notifications 2.768 seconds apart. The harness published missing values at the gap, acquired no available measurements inside it, established missing CPU/process/disk and combined-network rate baselines on resume, then recovered fast values at approximately two-second intervals and processes after five seconds. The probe was stopped after capture; no probe was left polling.

This is **partial event-integration evidence, not completed OS sleep acceptance**. `pmset -g log` reported zero completed Sleep/Wakes since boot; both `kern.sleeptime` and `kern.waketime` were zero. A notification pair alone is insufficient. The user was working and requested explicit readiness before any further idle or sleep attempt. Captures are in `build/acceptance/2026-10-28/`; another coordinated full sleep/wake cycle and the user's visible-app observations remain pending.

The user subsequently explicitly confirmed readiness and performed a manual cycle. The earlier ten-minute logger expired normally before the user slept; it recorded no sleep events and was not reused as evidence. A fresh bounded capture in `build/acceptance/2026-10-28/ready-sleep-061738Z/` received `willSleep` at `06:27:52Z` and `didWake` at `06:30:24Z`. `pmset` records Software Sleep at `09:27:57 +0300`, wake from Deep Idle at `09:30:24 +0300`, and one completed cycle since boot. Kernel sleep/wake timestamps independently show approximately 145.024 seconds of actual sleep. Unlike the first attempt, this proves a completed system sleep.

Across the 152-second workspace-notification wall-time gap, the harness acquired no available measurements. Monotonic uptime advanced only 7.292 seconds, so the result also demonstrates why explicit sleep/wake invalidation is required. On wake, CPU/process/disk-rate data first became missing; combined network rates also established a new baseline. CPU, disk and network values recovered after 2.136 seconds; process values after 5.245 seconds. Subsequent fast intervals were 2.022–2.137 seconds and process intervals 5.169–5.324 seconds. Recovery uses post-wake deltas, without carrying the pre-sleep counter window forward. No faster duplicate cadence was observed in this capture.

The native lifecycle/provider integration check passes for a real completed sleep. Therm remained running before and after the cycle, but its internal state was not debugger-instrumented. The user's native UI observations remain a separate acceptance gate. The harness was stopped after capture; Therm was left open. All raw events, snapshots, OS evidence and analysis are retained in the ignored capture folder.

The user then supplied before/after-wake menu-bar screenshots. CPU changed from 32% to 97%, RAM from 79% to 85%, and SSD from 67% to 68%; the after image also shows network rate labels of 288 KB/s and 69 KB/s. This confirms at least one post-wake menu-bar refresh in the visible app. Screenshot acquisition times are not aligned with the provider windows, so these values are not used to validate the magnitude of CPU usage or explain its cause. The user subsequently confirmed that the CPU/process values continue updating after wake, completing UI8. UI1–UI7 remain unreported. The screenshots and their hashes are retained in the ignored acceptance folder.

## Scoped review

The first GPT-6.1 Sol xhigh full-access round requested two in-scope freshness fixes. S1 now covers the actual separate status-item widget views, including inactive alternatives, with compact unavailable masks. S2 replays effective snapshots to enabled modules when the combined popover opens, without acquiring data or renewing timestamps. Round 2 approved snapshot `e8a94c4b63d9fe2cf6f093b8bf3179ae1a4dcd44`, resolved both findings and found no new in-scope bugs. S3, the inactive local-interface preference, was a nit and remains declined and deferred to later settings work: this phase's retained network presentation deliberately uses aggregate active-interface rates.

`python3 Kit/scripts/test-monitoring-presentation.py build/phase6/Build/Products/Debug` checks the production mask/replay methods against inert view collaborators. Its six checks cover separate widget masks, compact labels, recovery, hidden rendering, fresh replay and expiry without restamping. Replacing each fix with its round-one method makes the corresponding regression fail. This is state validation, not native visual acceptance.

The review covered the complete Phase 6 change from its clean start, including the scheduler, lifecycle and necessary retained-consumer migration. Approved provider algorithms/mappings from Phases 3–5, future UI redesign, history and alerts were outside the phase. Round 2 addressed only open S1/S2 and changed code; it independently reran all six presentation regressions and checked the snapshot and whitespace. Each round used one GPT-6.1 Sol reviewer on verified xhigh and full access, with no nested reviewers. The diff grew from 38 files, +941/−522 to 40 files, +1058/−524, mostly from the focused regression script. Usage was not exposed. Nothing was pushed. Approval covers the current behavior; the remaining physical/visual gates above are still open.

## Native UI retry — 2026-10-28

Computer Use access to Therm’s window now works. The initial inspection verified responsive settings and live CPU/RAM previews, and found a Disk preview UUID mismatch plus blank unsupported CPU frequency fields. Both gaps were fixed with root-drive selection and explicit frequency placeholders, rebuilt, and verified in native screenshots. Scoped Sol round 3 approved both fixes with no new findings. The two-file behavior delta is +7/−7; committed separately as `a7ed3ab4` and `5acadc48`. Menu-bar popup access remains unverified through the available native surface. See [the updated acceptance record](NATIVE_UI_ACCEPTANCE.md) for the partial UI1–UI7 results, evidence and remaining gates. Earlier permission-denied notes above describe the previous attempts. UI8 remains passed; Phase 7 remains gated.

The 2026-10-29 popup retry still returned the main window even after the user’s manual-open confirmation. Remaining popup visual/interaction checks stay unverified. The temporary Sensors enablement and all global test preferences were restored to their starting state through Computer Use. See the acceptance record for the saved final settings evidence.

Subsequent user clarification: the popup had been closed before the attempted inspection. A fresh popup-open retry is required before concluding that the native tool cannot inspect that window. Sensors has been re-enabled temporarily for that attempt.

The fresh Sensors popup attempt now reaches its actual AX tree. A user-confirmed narrow popup exposed a startup-state defect: the empty Sensors document view collapses before asynchronously arriving readings populate it. A one-line width constraint passes a real-framework red/green layout regression and the app/artifact build checks. Native recheck and a narrowly scoped fourth review of this startup-state blocker passed; earlier assumptions that popup inspection itself is impossible no longer apply. See UI-S1 in the native acceptance record.

The Sensors width fix also passes direct native recheck: full readable 560-pixel capture, continuing values and stable width through fan-chart expansion/collapse. A scoped fourth review approved the one-line fix and its focused regression under sol-loop’s evidenced startup-state blocker extension; other remaining UI gates are unchanged.

Round 4 approved UI-S1 with no new in-scope findings; the constraint and regression are committed as `bbd6023b`. The native CPU popup now also passes readability and live-update observation. Remaining UI gates are still listed separately in the acceptance record.
