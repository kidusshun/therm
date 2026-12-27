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

Reduced on 2026-12-27. The packaged app with everything closed, on a Mac in use:

| | Before | After | Change |
| --- | --- | --- | --- |
| Instructions a second | 24.6 million | 2.7 million | −89% |
| CPU, share of one core | 1.2% | 0.25% | −80% |
| Wakeups a second | 4.2 | 0.7 | −83% |
| Written to disk | 1.6 MB a minute | 38 KB a minute | −98% |
| History file, the same readings | 5.9 MB | 0.6 MB | −90% |
| App | 6.8 MB | 1.9 MB | −72% |

Before is two minutes and after is eight. An empty menu-bar app has a footprint of 12 MB on this Mac; the packaged Therm settles at about 18 MB, the same as before, and at about 40 MB after its windows have been opened. The test copy measured below runs slightly smaller.

`make measure` runs the Release code with real sensors in an isolated profile, for one minute per state:

| State | CPU, before | CPU, after | Footprint, before | Footprint, after |
| --- | --- | --- | --- | --- |
| Everything closed | 1.11% | 0.11% | 15 MB | 14 MB |
| Panel open | 2.93% | 0.69% | 132 MB | 26 MB |
| Panel with a graph open | 2.76% | 0.99% | 207 MB | 29 MB |
| Details open | 3.04% | 1.29% | 150 MB | 50 MB |
| Closed again | 0.93% | 0.12% | 45 MB | 42 MB |

Moving the pointer over an open window costs CPU too, so those rows vary with what else is happening. Two options of `ThermAcceptance` give steadier numbers for comparing builds: `--redraws` feeds a window the same made-up updates every time (panel 14.8 to 7.9 million instructions per update), and `--providers` measures each reading (43.7 to 13.8 million per round).

What made the difference:

- Reading every ten seconds instead of two while closed, and every two instead of one while open, with one wakeup per round ([sampling](SAMPLING_COORDINATOR.md)).
- Asking macOS only for what is used: names for ten processes instead of hundreds, five battery fields instead of the whole record, and network names from data already in hand.
- One compressed record per five minutes of history instead of forty rows every ten seconds. Values keep three digits. A power cut can lose up to five minutes.
- Drawing graphs with Core Graphics. SwiftUI's `Canvas` loaded the Metal renderer, which held about 80 MB.
- Leaving out translations and pictures from Stats that Therm never shows.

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
| Upgrading history files from both earlier formats | Pass in tests, and on a real file |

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
