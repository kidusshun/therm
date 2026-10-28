# M4 Pro hardware validation — Phase 3

Observed 2026-10-27 on `Mac16,8`, `Apple M4 Pro`, `Version 27.0.1 (Build 26A434)`.
The PRD records an earlier macOS baseline; this run tests the OS actually reported by this Mac. No serial number, hardware UUID, command arguments from monitored processes, or network destinations are recorded.

## Result and limitations

Unprivileged read-only AppleSMC access works. The existing upstream M4 mappings expose usable efficiency-zone and GPU-zone candidates, battery temperatures, and stopped-fan RPM. No helper is needed for these observations and none was installed or registered. Physical zone locations are inferred from the upstream mappings, not independently proven per-core locations.

The performance-zone `Tp0…` keys initially returned 1.5–5.2°C and later identical 40°C values. They remain observable for diagnosis but are excluded from the default CPU value even when numerically plausible. Unmapped `Tp1…`/`Tp2…` candidates are discovered but are not promoted to CPU measurements. The default is the maximum fresh, usable **mapped efficiency-zone** reading; coverage is partial and is not a whole-chip maximum or evidence that the machine is safe.

The initial captures were on battery. After the user connected power, a ten-frame capture (`2026-10-27T05:03:26Z` to `05:03:36Z`) reported `ExternalConnected=true`, `IsCharging=false` throughout. Readings continued on external power: eligible CPU zones 43.16–47.95°C, mapped GPU zones 36.21–43.64°C, battery sensors 27.0–27.6°C, and both fans 0 RPM. The battery HID reference followed `TB1T` at 27.4–27.6°C. External power is confirmed; active battery charging is not established by this capture.

A second thirty-frame capture (`2026-10-27T05:03:58Z` to `05:04:30Z`) confirmed the transition to active charging: ten frames on external power without charging, followed by twenty with both flags true (`05:04:09Z` to `05:04:30Z`). During those charging frames, eligible CPU zones read 47.76–50.35°C, mapped GPU zones 40.64–49.18°C, battery sensors 27.3–28.2°C, and both fans 0 RPM. `TB1T` matched the HID battery reading in every charging frame. Capture: `/tmp/therm-phase3-first-probe/external-power.jsonl`. This demonstrates continued read-only access while charging; it does not establish charging as the cause of a temperature change.

Deliberate user-idle validation is recorded in the 2026-10-28 follow-up below. Independent physical CPU/GPU location confirmation remains pending. Ordinary development was observed during a local Xcode build; no artificial stress workload or paid compute was started. These limitations prevent claiming full Phase 3 hardware acceptance; the implementation can be reviewed independently before the requested data-layer phases.

On 2026-10-27 the user deferred the deliberate-idle check and enabling native Computer Use permissions, and confirmed that no trusted CPU/GPU temperature reference is available on this Mac. These checks remain pending; they were not waived or replaced by mock/state tests.

## Observations

Background coding session: `2026-10-27T04:35:56Z` to `2026-10-27T04:35:58Z` (3 frames).
Development/build session: `2026-10-27T04:28:12Z` to `2026-10-27T04:28:22Z` (10 frames).
Each reading records its key, label, source, unit, location confidence, availability, wall timestamp, monotonic timestamp, and kernel result. Source: AppleSMC via `IOServiceOpen` and `IOConnectCallStructMethod`, current user without elevation.

| Key | Inferred location | Background values | Unit | Status | CPU-default eligible |
| --- | --- | --- | --- | --- | --- |
| `Te05` | cpuZone | 39.54–40.24 | °C | available | yes |
| `Te09` | cpuZone | — | °C | unsupported | yes |
| `Te0H` | cpuZone | — | °C | unsupported | yes |
| `Te0S` | cpuZone | 39.15–39.65 | °C | available | yes |
| `Tp01` | cpuZone | — | °C | failed | no |
| `Tp05` | cpuZone | 40.00–40.00 | °C | available | no |
| `Tp09` | cpuZone | 40.00–40.00 | °C | available | no |
| `Tp0D` | cpuZone | — | °C | failed | no |
| `Tp0V` | cpuZone | — | °C | unsupported | no |
| `Tp0Y` | cpuZone | — | °C | failed | no |
| `Tp0b` | cpuZone | 40.00–40.00 | °C | available | no |
| `Tp0e` | cpuZone | 40.00–40.00 | °C | available | no |
| `Tg1U` | gpuZone | 32.95–33.29 | °C | available | no |
| `Tg1k` | gpuZone | 32.71–32.91 | °C | available | no |
| `Tg0K` | gpuZone | 32.93–33.14 | °C | available | no |
| `Tg0L` | gpuZone | 32.93–33.14 | °C | available | no |
| `Tg0d` | gpuZone | 33.49–33.74 | °C | available | no |
| `Tg0e` | gpuZone | 33.49–33.74 | °C | available | no |
| `Tg0j` | gpuZone | 33.14–33.34 | °C | available | no |
| `Tg0k` | gpuZone | 39.54–39.74 | °C | available | no |
| `TB1T` | battery | 26.00–26.00 | °C | available | no |
| `TB2T` | battery | 25.90–26.00 | °C | available | no |
| `F0Ac` | fan | 0.00–0.00 | RPM | available | no |
| `F1Ac` | fan | 0.00–0.00 | RPM | available | no |

## Comparisons

The probe also rereads the same keys through the unchanged upstream `getValue` decoder. Maximum within-frame difference was 0.2383 in the sensor’s unit. This checks decoder agreement and timing differences; it is not independent proof of physical location.
Battery `TB1T` was compared with the HID driver’s `gas gauge battery` temperature: maximum difference 0.1000°C. HID exposed no processor-labelled temperature channels on this OS; PMU and NAND channels were not relabelled as CPU/GPU temperatures.
Fan `F0Ac`/`F1Ac` returned valid numeric zero; the older helper treated their all-zero bytes as missing. Rotation under load has not been independently validated, and fan controls were never exercised.

## Reproduce and verify

```sh
make local-build LOCAL_DERIVED_DATA="$PWD/build/phase3"
python3 Kit/scripts/probe-sensors.py --context background-coding-session --samples 3
python3 Kit/scripts/probe-sensors.py --context charging-normal-work --samples 10
make test-smc
python3 Kit/scripts/test-thermal-models.py build/phase3/Build/Products/Debug
python3 Kit/scripts/check-therm-build.py build/phase3/Build/Products/Debug/Therm.app
```

Context labels describe an observed condition; the tool does not initiate charging or a workload. Probe samples are bounded (1–30), no hardware-write methods are compiled, and diagnostics are sent to stderr while JSON frames go to stdout. Local captures are in `/tmp/therm-phase3-first-probe/`; they are observations, not fixtures used to manufacture production values.

Unsigned arm64 Debug build and artifact checks passed after the review fixes. Mocked SMC tests: 83 Intel-branch plus 97 arm64-branch, all passing, including invalid/failed/denied/zero/stale/hottest-zone cases. Eleven hardware-free checks exercise actual Sensor/Fan formatting, status serialization, CPU popup replay, aggregate initialization, and the fan-icon predicate. The latter methods compile against inert view/reader collaborators; no hardware reader or AppKit view is initialized.

Native visual verification is blocked: Computer Use returned `Sky Computer Use native pipe startup failed`. T3 Device supports iOS/Android, not this native macOS app; no attached sidebar preview or screenshots are claimed.

## Follow-up evidence, 2026-10-28

The user installed Macs Fan Control 1.5.22 and supplied `MacBookPro21,2_tech_info.zip`. The original Desktop path was protected by macOS; the user moved the archive into `build/acceptance/2026-10-28/`. No fan controls were changed. The reference screenshot shows the Automatic preset and both fans on Auto at 0 RPM.

The reference's `smc_dump.txt` contains raw bytes, types and decoded values. A disposable validation copy of the exact production `SMC.decodeValue` method (visibility opened for the harness only) decoded the same captured bytes for all 21 available catalog keys: nine mapped CPU-zone keys, eight GPU-zone keys, two battery keys and two fan keys. Maximum absolute disagreement with the reference's six-decimal values was `0.000000487061`, consistent with export rounding. The CPU default still admits only `Te05` and `Te0S`; performance-zone eligibility was not changed. This independently checks same-key values and units without pretending that two different sampling times are simultaneous. It does not independently establish physical core/zone locations: the reference's sensor-label mapping is encoded, and its screenshot truncates the labels and omits the GPU list. Source bytes, the comparison program and results remain in the ignored acceptance folder; the commercial app's raw diagnostic archive is not committed.

A 30-frame capture at `2026-10-28T04:03:23Z`–`04:03:55Z` followed a two-minute settling timer. However, the user subsequently clarified they were working during the run. It is classified as active-use/background-work evidence and **does not satisfy deliberate-idle acceptance**. Aggregate native CPU observations averaged 20.02% across the run. Eligible CPU zones were 47.29–50.12°C, GPU zones 40.51–50.44°C, battery zones 30.40–30.50°C and both fans 0 RPM. No unavailable performance-zone value was promoted to a default reading.

The user then explicitly selected “Ready for idle and sleep/wake.” A fresh 120-second settling window began at `05:12:46Z`, followed by 30 sensor frames at `05:14:47Z`–`05:15:19Z`. This capture satisfies the deliberate user-idle condition: normal background apps were retained, with observed aggregate CPU averaging 10.02% (median 9.03%, range 6.60–20.93%). Eligible CPU zones read 40.84–42.17°C; both fans stayed at 0 RPM. Results are in `build/acceptance/2026-10-28/ready-idle-051246Z/`. This is an observed user-idle baseline, not a zero-load or safety claim. The earlier active-use capture remains labelled active-use.

A later manual sleep/wake cycle completed successfully; see [sampling evidence](SAMPLING_COORDINATOR.md). Native appearance and interaction checks are delegated to the user in [the manual checklist](NATIVE_UI_ACCEPTANCE.md); no Computer Use permission change is needed for the user to perform them. Physical sensor-location labels remain inferred, and user UI results are still pending.

## Review

Phase 3 review base: `d3d40a31faacc0a4fc56739d0e7ce925ed6580e4` (the clean phase-start commit). The user requested per-phase reviews, so previously approved Phases 1–2 and future Phases 4–6 are excluded. Full scope is this base to the current Phase 3 files, including new probe/model/test sources.

Round 1: GPT-6.1 Sol, verified `xhigh`, requested full access, read-only review. Verdict: CHANGES. All three findings were independently confirmed as Phase 3 correctness bugs:

| ID | Severity | Response | Verification |
| --- | --- | --- | --- |
| S1 | should | Preserve monotonic acquisition time in the existing CPU popup cache and reject replay older than five seconds. | Expired replay clears the display; fresh and failed readings render correctly. |
| S2 | should | Create an unavailable hottest-CPU aggregate when eligible mapped zones exist but all initial reads fail, allowing the existing read loop to recover it. | Unavailable startup retains the aggregate; ineligible zones cannot create it. |
| S3 | should | Require an available fan reading before its RPM can animate the icon. | Failed retained RPM does not spin; an available running fan does. |

Round 2: APPROVE; S1, S2, and S3 resolved, no new findings. The reviewer confirmed all eleven hardware-free checks and the submitted snapshot. Review was limited to the three IDs and changed code. No nits or out-of-scope findings were accepted. Usage was not exposed. Nothing was pushed. Round 1 diff: 23 files, +533/−74; approved round 2 diff: 23 files, +607/−81 (including focused regressions and charging evidence). Code approval does not grant the outstanding physical or visual acceptance.
