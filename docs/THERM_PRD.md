# Therm — Product Requirements Document

Status: Agreed v1 specification  
Date: 2026-09-17  
Working name: Therm

## 1. Summary

Therm is a lightweight, native macOS menu-bar monitor built first for the owner's M4 Pro. It answers: How hot is my Mac? What is consuming resources? What activity might explain the warmth? Is macOS reporting thermal pressure?

The app uses one combined menu-bar item, a dashboard popover, and a settings window. Measurements, history, and explanations remain local. Therm is independent of Stryv.

## 2. Goals and success criteria

- Display genuine, validated CPU/GPU thermal-zone readings, never battery temperatures mislabeled as processor temperatures.
- Identify sustained resource-heavy processes, including development watchers, browsers, and creative apps.
- Retain 24 hours of local history for investigating spikes.
- Remain useful without elevated permissions.
- Avoid materially contributing to CPU load, energy consumption, or warmth.

Initial release target: Apple Silicon, macOS 15+, validated on the owner's M4 Pro running macOS 15.7.7. Other hardware is best-effort, not a v1 compatibility promise.

## 3. V1 requirements

| Area | Requirements |
| --- | --- |
| CPU | Overall and per-core utilization, load averages, uptime, top five processes |
| Memory | Usage breakdown, compression, swap, system memory pressure |
| Sensors | Validated CPU/GPU thermal zones, battery temperature, read-only fan RPM |
| Battery | Charge, charging state, power source, health, estimated remaining time when available |
| Network | Per-interface and combined upload/download rates |
| Disk | Startup-volume free space and system read/write throughput where supported |
| History | Rolling 24-hour charts, recent peaks, spike timestamps |
| Alerts | Sustained CPU load, elevated thermal state, critical memory pressure, low disk space, low battery |
| Explanations | Deterministic summaries of observed load, processes, charging, and thermal state |
| Settings | Menu-bar metrics, temperature units, sampling profile, alerts, history deletion, optional login startup |

GPU utilization, frequencies, power measurements, and additional sensors may be included only after validation; they are not required for v1 completion.

## 4. Interface and onboarding

- Default menu-bar display: CPU hottest-zone temperature and overall CPU utilization.
- If CPU temperature is unavailable, display `—`; never substitute another temperature.
- Summary popover: temperatures, thermal state, resource utilization, top processes, and a short “What may explain this?” assessment.
- Detail sections: CPU, memory, sensors, battery, network, and disk charts.
- History ranges: 15 minutes, 1 hour, 6 hours, and 24 hours. Battery charge: 24 hours, 7 days, and 30 days.
- Follow system light/dark appearance; support keyboard navigation, VoiceOver, and reduced motion.
- Onboarding explains sensor limitations and separately offers notification permission, login startup, and optional helper approval.
- Login startup and notifications are initially off. In-app incident display works without notification permission.

## 5. Accuracy and interpretation

- Overall CPU is normalized to 0–100% across the machine.
- Per-process CPU follows Activity Monitor-style reporting: 100% means one CPU core. Explain this distinction in the interface.
- Sensor readings include stable identifier, source, unit, location label, timestamp, and availability.
- Apple Silicon sensors represent thermal zones, not necessarily individual cores. Do not label zones as per-core temperatures without evidence.
- The default CPU indicator is the maximum current reading among validated CPU thermal zones, labeled “CPU hottest zone.” GPU readings use the same explicit zone terminology.
- Show missing, stale, unsupported, and permission-denied readings distinctly. Failed reads must not become zero.
- Explanations identify possible contributors, not proven causes. Never declare the entire machine safe based solely on battery readings or the absence of thermal warnings.

Example explanations:

- “CPU load has remained elevated; Convex and Zen are the largest observed consumers.”
- “Charging may contribute to warmth.”
- “macOS reports normal thermal state despite elevated sensor readings.”

No generative AI or cloud dependency is used.

## 6. Alerts

| Default rule | Trigger |
| --- | --- |
| High CPU | Overall CPU above 80% for 30 seconds |
| Thermal pressure | Serious or critical thermal state for 10 seconds |
| Memory pressure | Critical pressure for 30 seconds |
| Low disk space | Startup-volume free space below 10 GiB |
| Low battery | Battery below 20% while discharging |

Temperature threshold alerts are configurable and initially off; do not invent universal hardware temperature limits. Deliver once per incident, require recovery before rearming, and enforce a ten-minute notification cooldown per rule. Missing or stale data cannot trigger numerical threshold alerts. Sleep time does not count toward sustained-condition duration.

## 7. Privacy, permissions, and safety

- Read-only monitoring: no process termination, fan writes, optimization, or arbitrary command execution.
- Try unprivileged sensor access first. Introduce a minimal read-only privileged helper only if the feasibility probe demonstrates a concrete requirement.
- Helper registration requires explicit approval; authenticated XPC connections restrict callers to Therm.
- Basic monitoring continues if helper approval is denied, the helper is removed, or its connection fails.
- Do not persist command arguments, executable paths, window titles, or network destinations.
- Store only local metrics, sensor identifiers, incidents, and top-five process names/CPU values.
- Clear history removes measurements and incidents without resetting preferences.
- No accounts, analytics, telemetry, cloud sync, or external AI calls.

## 8. Performance and storage

- Fast metrics: every ten seconds with everything closed and every two seconds while a window is open. (Changed 2026-12-27 from two and one, to cut the cost.)
- Process rankings: every 30 seconds closed, every six seconds open.
- Capacity and battery-health fields: every 60 seconds.
- Battery-saver profile: half as often or less, 20 seconds closed and five seconds open.
- Pause polling during sleep and reset rate/delta baselines after wake or counter resets.
- Retain recent detailed readings in a bounded memory buffer; persist ten-second aggregates in SQLite, one compressed record per five minutes.
- Purge history older than 24 hours and enforce a 50 MiB history limit. Battery charge and power source are the exception: one record per five minutes, kept for 30 days.
- Performance acceptance target on the M4 Pro, app plus helper: average below 2% of one core with popover closed, below 5% while open, and resident memory below 150 MiB under normal conditions.

## 9. Exclusions

Fan control, process killing, system optimization, weather, clocks/calendar, peripheral batteries, cloud accounts, AI services, automatic updates, broad Intel support, and public distribution are outside v1. Do not copy iStat Menus assets or proprietary implementation.

## 10. Release acceptance

- Genuine processor temperature access is demonstrated on the target M4 Pro; inaccessible readings are a reported feasibility blocker, not grounds for silently substituting battery readings.
- Ordinary monitoring works with helper and notification permission denied.
- Sleep/wake, charging/unplugging, process exits/PID reuse, and network-interface changes produce correct state transitions and no invalid rate spikes.
- Eight-hour soak test shows no growing timers, queues, or memory.
- History retention and size limits hold; excluded sensitive fields are absent from persisted records.
- CPU units, thermal-zone labels, stale readings, and permission failures are understandable and accessible.
- No helper or login startup is enabled without consent.

## 11. References and limitations

- [iStat Menus feature reference](https://bjango.com/mac/istatmenus/)
- [eul — open-source SwiftUI status monitor](https://github.com/gao-sun/eul) (MIT): Reference for native SwiftUI monitoring UI, dark-mode support, and system widgets. Its README notes that the App Store version is outdated and omits SMC calls, disabling some features; consult the source repository when investigating sensor access.
- [Stats — open-source menu-bar system monitor](https://github.com/exelban/stats) (MIT): Reference for CPU/GPU, memory, disk, network, battery, and sensor monitoring, plus SMC sensor mappings. Its sensor FAQ explains that CPU/GPU sensors are thermal zones rather than individual cores and that sensor keys change between SoCs. Use these findings to guide Therm's hardware feasibility probe and explicit zone labels.
- [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)
- [Apple thermal state](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property)

The open-source references were reviewed on 2026-10-21. Their documented features do not establish sensor compatibility or performance on Therm's target M4 Pro; validate both on the target hardware.

Hardware sensor APIs and keys can change between SoCs and macOS releases. Sensor compatibility must be tested rather than inferred. Therm is a provisional name; branding availability has not been checked.
