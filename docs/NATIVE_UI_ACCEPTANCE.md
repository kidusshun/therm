# Therm native UI acceptance — Phases 3–6

This checks the retained native interface after the monitoring migration. The new visual design starts in Phase 7. The user performs this checklist because Computer Use cannot inspect this Mac. Record actual observations; leave any untested item pending.

The user requested completing these checks before starting Phase 7. Run UI1–UI7 below and report pass, fail or not exercised for each; review any failure or unexercised case before closing acceptance. UI8 has already passed.

Perform these interactions outside an agreed idle-capture window. A later manual cycle on 2026-10-28 completed actual system sleep and passed the lifecycle/provider recovery check. User-supplied before/after screenshots confirm a post-wake menu-bar refresh. The user subsequently confirmed that the CPU/process values continue updating in the popup after wake, completing UI8. UI1–UI7 remain unreported.

## Open the correct build

In Finder, press Command–Shift–G and paste:

```text
/Users/mac/Documents/code/personal/therm/build/phase6/Build/Products/Debug/Therm.app
```

Open Therm. If it is already running for the sleep/wake check, use that instance. Open a Therm menu-bar item and its settings/gear button. If no menu item appears, reopening Therm should bring up its settings window. Keep Macs Fan Control's fans on Auto throughout the temperature comparison.

## Checklist

| ID | Action | Pass condition | Result |
| --- | --- | --- | --- |
| UI1 | In Therm settings, select CPU, Memory/RAM, Disk, Sensors, Network and Battery in turn. Enable a module with the toolbar switch if needed. Open each module's menu-bar popup. | Each view opens, remains responsive and shows readable labels/values. No clipped text, overlapping numbers or blank panels. CPU process percentages fit their fields. | Pending |
| UI2 | Leave **Settings → Combine menu bar items** off. Open the CPU and Sensors popups, close them, wait 15 seconds, then reopen. Repeat three times. | Separate menu-bar widgets and popups continue updating. Reopening shows a current value or an explicit unavailable state rather than reviving an old reading. Temperatures use the selected unit. | Pending |
| UI3 | Turn **Settings → Combine menu bar items** on. Open the combined popover, close it, wait 15 seconds, and reopen. Repeat three times. | All enabled sections render promptly on opening and continue updating. No section stays frozen until the next sampling tick. | Pending |
| UI4 | Turn **Settings → Battery-saver sampling** on. Repeat UI2/UI3, then turn it off. | Controls respond, readings continue updating, and the app stays responsive. Fast values generally update around five seconds in saver mode, two seconds normally with popovers closed, or one second normally with a popover open. A value that does not change numerically is not evidence of a frozen sampler. Process lists update less frequently. | Pending |
| UI5 | Inspect naturally unavailable sensor/battery/detail fields in the open views. Note any full unavailable overlay encountered during normal use. | Unsupported fields use an explicit unavailable presentation such as **—** or **Reading unavailable**, without presenting an old value as current. A stopped fan at **0 RPM** and genuine zero activity remain valid. If no full failure occurs, mark that failure-state visual check **not exercised**. | Pending |
| UI6 | In Settings, switch Temperature between Celsius and Fahrenheit. Reopen CPU/Sensors views. Restore Celsius. | Labels and values use the chosen unit consistently when the presentation refreshes. No clipping or old-unit values remain after reopening. | Pending |
| UI7 | Disable and re-enable one module. Close and reopen the settings window. Test both separate and combined menu-bar modes. | The module disappears/reappears appropriately, resumes current readings, and the settings window reopens normally. No duplicate visible widgets or popovers. | Pending |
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

Appearance and interaction results come from the user's observations. Timing, duplicate schedules and baseline correctness also require the automated/provider evidence; screenshots alone cannot prove those properties. No helper installation, fan-control change, startup registration or notification setup is part of this checklist.
