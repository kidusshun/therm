# Therm native UI acceptance — Phases 3–6

This checks the retained native interface after the monitoring migration. The new visual design starts in Phase 7. Computer Use gained access to Therm’s native window on 2026-10-28. The first automated inspection reached settings and the CPU/RAM/Disk previews, but did not reach the macOS status items or their popups. Record actual observations; leave any untested item pending.

The user requested completing these checks before starting Phase 7. Run UI1–UI7 below and report pass, fail or not exercised for each; review any failure or unexercised case before closing acceptance. UI8 has already passed.

Perform these interactions outside an agreed idle-capture window. A later manual cycle on 2026-10-28 completed actual system sleep and passed the lifecycle/provider recovery check. User-supplied before/after screenshots confirm a post-wake menu-bar refresh. The user subsequently confirmed that the CPU/process values continue updating in the popup after wake, completing UI8. UI1–UI7 now have partial Computer Use observations below; their full acceptance remains open.

## Open the correct build

In Finder, press Command–Shift–G and paste:

```text
/Users/mac/Documents/code/personal/therm/build/phase6/Build/Products/Debug/Therm.app
```

Open Therm. If it is already running for the sleep/wake check, use that instance. Open a Therm menu-bar item and its settings/gear button. If no menu item appears, reopening Therm should bring up its settings window. Keep Macs Fan Control's fans on Auto throughout the temperature comparison.

## Checklist

| ID | Action | Pass condition | Result |
| --- | --- | --- | --- |
| UI1 | In Therm settings, select CPU, Memory/RAM, Disk, Sensors, Network and Battery in turn. Enable a module with the toolbar switch if needed. Open each module's menu-bar popup. | Each view opens, remains responsive and shows readable labels/values. No clipped text, overlapping numbers or blank panels. CPU process percentages fit their fields. | Pass after native fixes |
| UI2 | Leave **Settings → Combine menu bar items** off. Open the CPU and Sensors popups, close them, wait 15 seconds, then reopen. Repeat three times. | Separate menu-bar widgets and popups continue updating. Reopening shows a current value or an explicit unavailable state rather than reviving an old reading. Temperatures use the selected unit. | Pass by explicit user observation: all three cycles for CPU and Sensors; unit switching remains UI6 |
| UI3 | Turn **Settings → Combine menu bar items** on. Open the combined popover, close it, wait 15 seconds, and reopen. Repeat three times. | All enabled sections render promptly on opening and continue updating. No section stays frozen until the next sampling tick. | Pass by explicit user observation: all three normal combined cycles |
| UI4 | Turn **Settings → Battery-saver sampling** on. Repeat UI2/UI3, then turn it off. | Controls respond, readings continue updating, and the app stays responsive. Fast values generally update around five seconds in saver mode, two seconds normally with popovers closed, or one second normally with a popover open. A value that does not change numerically is not evidence of a frozen sampler. Process lists update less frequently. | Partial — saver combined cycles pass; saver separate CPU/Sensors popups **not verified**, closed without retest (superseded by Phase 8) |
| UI5 | Inspect naturally unavailable sensor/battery/detail fields in the open views. Note any full unavailable overlay encountered during normal use. | Unsupported fields use an explicit unavailable presentation such as **—** or **Reading unavailable**, without presenting an old value as current. A stopped fan at **0 RPM** and genuine zero activity remain valid. If no full failure occurs, mark that failure-state visual check **not exercised**. | Unsupported fields pass; full provider-failure overlay not exercised |
| UI6 | In Settings, switch Temperature between Celsius and Fahrenheit. Reopen CPU/Sensors views. Restore the starting preference (System during the recorded inspection). | Labels and values use the chosen unit consistently when the presentation refreshes. No clipping or old-unit values remain after reopening. | Partial — selector accepts both units and formatters convert correctly; popup rendering **not verified** (superseded by Phase 8) |
| UI7 | Disable and re-enable one module. Close and reopen the settings window. Test both separate and combined menu-bar modes. | The module disappears/reappears appropriately, resumes current readings, and the settings window reopens normally. No duplicate visible widgets or popovers. | Partial — CPU toggle works and live readings resume in both modes, settings reopen normally; status items **not verified** (superseded by Phase 8) |
| UI8 | During the separately arranged real sleep/wake check, observe Therm immediately after waking and again after ten seconds. | Therm responds and resumes live readings. Brief unavailable/baseline states are acceptable; a stuck value or an implausible recovery spike needs reporting. Visual observations complement the sampling logs. | Pass: before/after screenshots plus user confirmation that CPU/process values continue updating after wake |

## Evidence and reply

Take screenshots of an individual CPU popup, the Sensors popup, the combined popover, and the Settings page showing battery-saver sampling. Include a screenshot of any clipped, frozen or unavailable state that looks wrong. Avoid including the Dashboard's serial number in screenshots.

Reply with a result for each ID, for example:

```text
UI1 pass
UI2 pass
UI3 fail — Battery stayed frozen after reopening; screenshot attached
UI4 pass
UI5 unsupported fields pass; full provider failure not exercised
UI6 pass
UI7 pass
UI8 pass
```

Appearance and interaction results come from recorded Computer Use observations or explicit user observations. Timing, duplicate schedules and baseline correctness also require the automated/provider evidence; screenshots alone cannot prove those properties. No helper installation, fan-control change, startup registration or notification setup is part of this checklist.

## Computer Use inspection — 2026-10-28

Build: `build/phase6/Build/Products/Debug/Therm.app`, code checkpoint `a7081ce5e8cc1a8313e40b730e0e73f41e93ab9c`. The inspection found two presentation gaps. Seven source lines were replaced across the CPU and Disk previews, then the app was rebuilt and inspected again. The two-file +7/−7 behavior delta was approved in scoped Sol round 3, with both findings resolved and no new in-scope bugs. Screenshots are retained locally under `build/acceptance/2026-10-28/native-ui/` (ignored by Git).

| ID | Actual observation | Remaining acceptance |
| --- | --- | --- |
| UI1 | CPU and RAM previews display live readings and history. CPU process percentages use one decimal and fit. Disk preview initially had the defects below; both its capacity and I/O now render after the fix. All six module settings pages open and respond. | All six normal popups now pass native readability/live-update checks. The corrected Battery state has been verified visually; its minimal code fix awaits scoped review. |
| UI2 | Separate mode can be selected. The user later confirmed that CPU and Sensors both pass all three close–15-second–reopen cycles, showing readings promptly and continuing to update. | Complete by user observation; not a claim that automation observed each cycle. |
| UI3 | Combined mode can be selected. The user later confirmed all three normal combined close–15-second–reopen cycles pass, with prompt readings and continuing updates in every enabled section. | Complete by user observation; no independently measured visual cadence is claimed. |
| UI4 | Saver switch responds; CPU preview/process values continue changing with saver and combined mode enabled. | No measured visual cadence or popup reopening cycles; no full pass. |
| UI5 | RAM per-process memory and Disk SMART/per-process activity have explicit unavailable messages. CPU frequency fields were initially blank; the rebuilt app now shows **—** for each unsupported frequency. | Sensors popup also shows unavailable zones as **—** and valid stopped fans at **0 RPM**. Full provider-failure overlay not exercised. |
| UI6 | Selector accepts Fahrenheit, Celsius and System. Starting System preference restored. | CPU/Sensors temperature rendering in each unit not exercised. |
| UI7 | CPU toolbar switch disables/re-enables in both separate and combined modes; current CPU/process readings resume. Sensors can be enabled/disabled. | Menu-bar disappearance/reappearance, duplicate popovers and settings close/reopen remain unverified. |
| UI8 | Previously passed by real sleep/provider logs, before/after images and explicit user confirmation of continuing popup updates. | No repeat needed. |

Two visible defects were found, fixed and approved by the scoped code review:

1. **Disk preview did not consume the migrated startup volume.** The main Used/Free fields stayed blank, its usage ring was empty and I/O history remained empty/zero after reopening and waiting across sampling ticks. The separate row shows approximately 149 GB free of 494.4 GB, so capacity exists. Before the fix, `Preview.capacityCallback` and `activityCallback` matched the old hardware volume UUID, while `Disk.consume` emits the synthetic `startup` UUID. Evidence: `disk-summary-gap.png`, `disk-summary.ax.txt`; affected code: `Modules/Disk/preview.swift:305` and `:452`, adapter at `Modules/Disk/main.swift:338`.
2. **Unsupported CPU frequency fields were blank.** All/efficiency/performance-core frequency rows had labels but no explicit unavailable value. The migrated CPU provider does not supply frequency, while `Preview.frequencyView` initialized those fields with empty strings. Evidence: `cpu-details.png`; affected code: `Modules/CPU/preview.swift:271`.

The native API returns Therm’s window, without its macOS menu-bar items. Binding SystemUIServer returned `timeoutReached`; the keyboard menu-bar route did not expose them either. A temporary popup-shortcut attempt did not register a binding because Therm’s recorder requires its own Accessibility permission; none was granted. These are verification limitations, not evidence that the popup behavior fails. No helper, hardware-control, startup or notification changes were made.

Global preferences were restored to Temperature **System**, saver **off**, Dock icon **off**, and combined mode **off**, with `settings-restored.png` as evidence. Sensors was initially disabled, temporarily enabled for the requested user-opened-popup attempt, and restored to disabled on 2026-10-29. CPU, RAM, Disk, Network and Battery remain enabled. Phase 7 has not started.

### Fix verification

`Preview.capacityCallback` and `activityCallback` now select the adapter’s root drive, and the extra-drive list excludes that root drive. CPU frequency fields initialize to **—**. These changes do not add frequency acquisition, change sampling, or alter providers.

The unsigned arm64 app rebuild and read-only artifact checker passed. After quitting and reopening the corrected build through Computer Use, Disk shows **346.4 GB used**, **148.0 GB free**, a **70%** usage ring, a populated I/O history and changing read/write rates (3.6/1.7 MB/s at the saved observation). CPU’s all/efficiency/performance frequency fields visibly show **—**. Evidence: `disk-fixed.png`, `disk-fixed.ax.txt`, `cpu-frequency-fixed.png` and `cpu-frequency-fixed.ax.txt`. Existing presentation regressions pass **6/6**; whitespace validation passes. No new timing/provider claim is inferred from these screenshots.

Full popup acceptance remains open. The app is left running. Sensors has been restored to its original disabled state after the unsuccessful popup-attachment retry. The global preferences remain restored, confirmed again after relaunch in `settings-restored-after-reload.png`.

### Scoped approval and popup retry — 2026-10-29

[Review Phase 6 native Disk and CPU availability fixes](t3-thread://v1/thread:delegated-task:command%3Amcp%3Ab44ecfe3-ffc6-44f3-b8f2-2506d84e5f44%3Adelegate-task%3Atherm-phase6-sol-round3-native-ui-20261028) returned **APPROVE** on snapshot `3efd4b22dbc7d965aef2994b3e9083a1040ab787`, using GPT-6.1 Sol on xhigh with full access. UI-D1 and UI-C1 are resolved. The review covered only these two preview fixes and their callers; it did not re-audit approved phases or grant full native acceptance. Usage was not exposed. The source files still match that snapshot. The fixes are committed separately as `a7ed3ab4` (Disk) and `5acadc48` (CPU), with no push.

The user confirmed that the Sensors popup was open, but the bound native surface still returned the Sensors settings page. A fresh bundle-ID binding was ambiguous because several local builds share the identifier. A full-path attachment on 2026-10-29 reached the main Dashboard after one timeout/retry; the popup itself was not captured. This is an automation limitation, not a claim that the user failed to open it or that the popup is broken. Repeating the same manual-open request has not resolved attachment, so remaining popup checks require manual observations or a tool that can select that macOS popup surface. UI1–UI7 remain open to the extent listed above; UI8 stays passed.

Final Computer Use observations confirm **System** temperature, saver **off**, Dock icon **off**, combined mode **off**, and Sensors **disabled**, matching the starting preferences. Therm remains open. Evidence is saved under `build/acceptance/2026-10-29/native-ui-retry/`: `settings-restored.png`, `settings-restored.ax.txt`, `sensors-restored.png`, and `sensors-restored.ax.txt`. No new idle/sleep check, permission grant, helper installation, hardware write, or Phase 7 work was performed.

### User correction and fresh popup attempt

The user later clarified that the popup had been closed before inspection. Those captures therefore do not establish whether Computer Use can inspect an open popup. On 2026-10-29, Sensors was found disabled after preference restoration and re-enabled through Computer Use; the selector remains Hottest CPU. Await a fresh manual popup opening before retrying attachment.

### Sensors startup-width defect — 2026-10-29

The fresh manual-open attempt successfully exposed the actual Sensors popup to Computer Use. Its AX tree shows changing CPU/GPU readings, unavailable zones as **—**, and both stopped fans at **0 RPM**. This corrects the earlier inference that the native tool cannot inspect the popup at all. The screenshot is only **32 × 1336 pixels**, and the user confirmed that the visible popup itself is clipped. Evidence: `build/acceptance/2026-10-29/sensors-popup-width/clipped.jpg` and `clipped.ax.txt`.

**UI-S1 [blocker]:** Sensors’ empty `NSStackView` collapses to zero width before its first asynchronous snapshot. Subsequent rows inherit that collapsed width. A hardware-free reproduction using the real built Sensors popup and an `NSScrollView` reports empty width **0**, populated width **16**, expected width **264**. It creates no window and does not sample providers or access hardware. This is an initial-empty/late-data state transition, rather than a screen-position problem.

The minimal fix pins the Sensors document view to `Constants.Popup.width` with one width constraint. `Kit/scripts/test-sensors-popup-layout.py` exercises the real framework’s empty layout, late sensor population, row widths, and clear/rebuild sequence. It fails against the prior build at empty width 0 and passes all **three** checks after the fix. The unsigned arm64 rebuild, read-only artifact checks, and whitespace checks pass. The corrected app was relaunched through Computer Use, with Sensors still enabled and Hottest CPU selected. Native visual confirmation and scoped review have now passed; Phase 7 has not started. The user was asked to reopen and slightly move the popup so switching to the chat does not dismiss it.

The sol-loop budget is extended from three to at most five rounds for this evidenced startup-state blocker. The fourth review was limited to UI-S1, its one-line fix, and its focused regression; approved acquisition algorithms, other phases and unrelated geometry cleanup remain outside scope.

Native recheck after relaunch: the corrected Sensors popup is **560 × 1336 pixels**, with readable names and values. CPU/GPU readings continue changing; unavailable zones retain **—**, and both fans show valid **0 RPM**. Clicking Fan 1 expands its history to **560 × 1456 pixels**; clicking again restores the normal height without changing width. Evidence: `fixed.jpg`, `fixed.ax.txt`, `fan-chart.jpg`, and `fan-chart.ax.txt` in the width-fix capture folder. The window/settings switching attempt did not expose global settings to the bound surface, so UI6 remains unverified and the temperature preference is unchanged. UI1 passes for Sensors only; other modules and UI2–UI7 remain open as documented.

[Review Sensors popup startup-width state fix](t3-thread://v1/thread:delegated-task:command%3Amcp%3A1800e701-7506-4432-9ee9-770a8cc8834c%3Adelegate-task%3Atherm-phase6-sol-round4-sensors-width-20261029) returned **APPROVE** on snapshot `f90c5dd8c5f6faa9546e4654528b0103c8f3a7f0`. UI-S1 is resolved with no new in-scope findings. The fourth GPT-6.1 Sol review used xhigh and full access, reviewed static code/retained evidence only, and did not rerun runtime checks. Usage was not exposed. The one production line and 59-line focused regression were committed together as `bbd6023b`. Nothing was pushed.

CPU popup inspection also passes: full readable panel, temperature ring changed from **50°C to 48°C**, per-core/history charts render, and the process list refreshed with one-decimal percentages that fit. Normal process-name ellipses remain visible rather than overlapping values. Evidence: `build/acceptance/2026-10-29/native-ui-checks/cpu-normal.jpg` and `cpu-normal.ax.txt`. No repeated close/reopen, saver or Fahrenheit check is inferred from this observation.

### RAM, Disk and Network popup observations

Direct Computer Use inspection passes the normal-view portion of UI1 for RAM, Disk and Network. RAM used memory changed from **17 GB to 16.93 GB**, with app/wired/free fields also updating; its per-process memory message explicitly says unavailable. Disk capacity shows **153.5 GB of 494.4 GB free (31%)** and I/O rates/graphs update. The details control opens and closes; file system is **Unknown**, and SMART/per-process activity have explicit unavailable messages. Network labels aggregate **active interfaces (excluding loopback)** and download changed from **4 KB/s to 6 KB/s**, with valid zero upload observed. Labels and values fit in all three panels. This does not claim repeated reopening, saver cadence or temperature-unit acceptance.

Evidence is retained under `build/acceptance/2026-10-29/native-ui-checks/`: `ram-normal.jpg`, `ram-normal.ax.txt`, `disk-normal.jpg`, `disk-normal.ax.txt`, `disk-details.jpg`, `disk-details.ax.txt`, `network-normal.jpg`, `network-normal.ax.txt`, and `results.json`.

### Battery charging-state correction

Battery's normal popup is readable and live, but a real charging transition exposed **UI-B1 [should]**: at **80%**, the badge said **Charging** while the same popup reported **Is charging: No**. Independent `pmset -g batt` reported AC attached and not charging. `BatteryStatus.set` lacked a fallback for an AC-powered battery below full when neither active charging nor an explicit optimized-charging hold was reported.

The four-line fallback uses the existing **Plugged in** badge without inferring why charging stopped. A real-framework regression fails against the prior build and passes six state checks after the fix, covering active charging, AC/non-charging below full, resumed charging, full, an explicit optimized hold, and battery power. The unsigned arm64 rebuild and read-only artifact checker pass. After fully quitting and relaunching the rebuilt app, Computer Use confirms **80%**, **Plugged in**, **Source: AC Power**, and **Is charging: No**. Temperature and CPU-process values continue updating. Unsupported capacity/electrical fields show **—**.

Before/after screenshots, AX text, system power output, red/green test logs, build/artifact logs and hashes are retained under `build/acceptance/2026-10-29/battery-status/`. UI1 now passes for all six normal popups; this latest Battery behavior change still awaits the final scoped Sol review. UI2–UI4 and UI6–UI7 remain pending. UI5's naturally unavailable fields pass; full provider-failure visuals have not been exercised. No Phase 7 work has started.

### Separate-popup reopening

The user explicitly confirmed **both pass** after the requested three CPU and three Sensors close–15-second–reopen cycles in normal separate mode: readings appear promptly and continue updating. UI2 passes on that user observation, together with the existing freshness/replay regression evidence. The follow-up native attachment returned the main Dashboard rather than Sensors, so no follow-up popup capture is claimed. Computer Use then opened Settings and enabled combined mode, leaving saver off and Temperature on System, to prepare UI3. Combined reopening, saver, unit switching and module visibility checks remain pending.

The user subsequently confirmed **all three pass** for the normal combined popover's close–15-second–reopen cycles, with every enabled section showing readings promptly and continuing to update. UI3 passes by explicit user observation. The native tool returned Settings during follow-up, so no combined-popover screenshot or automated visual-cadence measurement is claimed. Computer Use then enabled saver sampling while leaving combined mode on, confirmed both switches enabled, and requested the saver combined cycles. UI4, UI6 and UI7 remain pending.

The user supplied a saver combined screenshot showing `Te09` and `Te0H` as **— (unsupported)**, alongside available `Te05` **45.1°C** and `Te0S` **44.5°C**. Both unsupported keys were already recorded in the earlier hardware-validation table; this is the expected explicit unavailable presentation, not evidence of a saver regression. The screenshot is retained as `native-ui-checks/saver-combined-user-unsupported.png`. It supports UI5 but cannot alone establish continued updates or completion of UI4's three reopening cycles; that confirmation remains pending.

The user then explicitly confirmed **yes, all three passed**: supported readings appeared promptly and kept updating during all saver combined reopening cycles. The combined portion of UI4 passes by user observation, with no independently measured visual cadence claimed. Computer Use disabled combined mode while leaving saver enabled and requested the three CPU and three Sensors reopening cycles in separate mode. UI4's separate portion and restoration to saver off, UI6 and UI7 remain pending.

### Closing the Phase 6 gate, 2026-12-23

The final 2026-10-29 session, not previously recorded here, disabled and re-enabled CPU in separate and combined modes with live readings resuming, reopened Settings normally, selected Celsius and Fahrenheit, and checked the Sensors row and shared CPU formatters at 45°C/113°F. It could not open menu-bar items, and restored saver off, combined off and Temperature on System. Evidence: `cpu-separate-toggle.*`, `cpu-combined-toggle.*`, `settings-restored-final.*` and `temperature-unit-check.log` under `build/acceptance/2026-10-29/native-ui-checks/`.

The user agreed on 2026-12-23 to start Phase 7 without further popup testing, because Phase 8 replaces those popups. The unverified cases above stay unverified; they are not passes.

`test-battery-status.py` and `test-sensors-popup-layout.py` did not compile from a clean module cache because `Kit.h` imports `lldb.h`. Both now pass that header's folder to the compiler and pass against the 2026-10-29 build.
