# Therm 1.0 release validation

Measured 2026-12-27, with the Midnight panel and battery history, on an Apple M4 Pro (12 cores, 24 GB), macOS 27.0.1, Xcode 27.0. Nothing here was tested on macOS 15 or on another Mac.

## Install and run

```sh
make package                  # build/package/Therm.app, Release, arm64, signed for local use
open build/package/Therm.app
```

To keep it, move `build/package/Therm.app` to `/Applications` before turning on “Open Therm when you log in”, because macOS remembers the app's location. Right-click the menu-bar item to quit.

The local signature is ad hoc. A copy on another Mac will be blocked by Gatekeeper, and macOS may ask for notification permission again after a rebuild. `make package SIGN_IDENTITY="…"` uses a certificate instead.

To remove Therm: turn off login startup in Settings, quit, then delete the app and `~/Library/Application Support/Therm`.

## Cost

`make measure` runs the Release code with real sensors in an isolated profile, for one minute per state. CPU is a share of one core.

| State | CPU | Target | Resident memory | Footprint |
| --- | --- | --- | --- | --- |
| Everything closed | 1.11% | under 2% | 51 MB | 15 MB |
| Panel open | 2.93% | under 5% | 80 MB | 132 MB |
| Panel with a graph open | 2.76% | under 5% | 82 MB | 207 MB |
| Details open | 3.04% | under 5% | 104 MB | 150 MB |
| Closed again | 0.93% | under 2% | 102 MB | 45 MB |

Resident memory stays under the 150 MB target in every state. Footprint, which also counts graphics memory, does not: it reached 207 MB with a graph open and fell back to 45 MB once everything was closed.

The CPU share depends on which cores macOS picks. An earlier build of the details window took anywhere from 3.8% to 6.9% while doing the same amount of work. `make measure` therefore also prints instructions per second, which is the number to compare between versions: 28, 71, 77, 77 and 22 million in the five states above. The Mac was in use during the run.

## Checks

| Check | Result |
| --- | --- |
| `make check` (lint, translations, package tests, mocked SMC tests, app build, artifact inspection) | Pass |
| `make acceptance`: real menu-bar item, panel and its placement with every graph open, details, settings, history, with real sensors | Pass, 45 checks |
| Packaged app: network sockets | None open while running |
| Packaged app: network, location, fan-write and helper symbols | None |
| Packaged app: stored fields | Readings, sensor identifiers, thermal state, app names and CPU shares, incidents, all for 24 hours. Battery charge and whether power was connected, for 30 days. No paths, arguments, window titles or destinations |
| Packaged app: history file permissions | Readable only by the user |
| Alert duration, recovery, cooldown, stale data, sleep gaps, notifications off | Pass in tests with a controlled clock |
| History across a relaunch, damaged file, newer version, size limit | Pass in tests |
| Upgrading a history file from before battery history | Pass in tests, and on a copy of a real file |

## Not verified

- An eight-hour run, and memory over a full day of use.
- Real sleep and wake with the new app. The collector's sleep handling passed on hardware in Phase 6, before the new interface.
- VoiceOver and keyboard use by a person. Labels, spoken values and shortcuts are in place.
- Accepting, denying and reversing notification permission and login startup in macOS itself. Both are off by default.
- Hovering and clicking on charts by hand. The lookup behind them is tested.
- Battery history over a real week or month. Those ranges were checked with sample data only.
- Browser video, CapCut and charging workloads with the new app.
- macOS 15, and Macs other than the M4 Pro. Unsupported chips show a dash for temperature.
- The physical position of each chip zone, which rests on undocumented sensor names. See [hardware validation](HARDWARE_VALIDATION_M4_PRO.md).
- Phases 7 to 14 have had no independent code review.
