# Interface styles

**Quiet is the chosen style** (2026-12-27). It was then redrawn as bordered cards with ring gauges and dense bars, taking the general approach of iStat Menus as a reference. All drawing, colors and code are Therm's own.

![Quiet, light](images/panel-light.png)
![Quiet, dark](images/panel-dark.png)

- **Two columns.** Temperatures, CPU and apps on the left; battery, memory, network and disk on the right. Any card can be turned off in Settings, General; if one side empties, the panel becomes a single column.
- **Blue and pink** separate the two series in every chart: apps and macOS, performance and efficiency cores, on power and on battery, down and up. Orange is only ever temperature. The pairs were checked for contrast and for color-vision separation on both card colors.
- **Battery** shows charge and health, then 24 hours of charge. Details extends that to 7 and 30 days.
- **Upload and download** have separate scales, named by the peaks underneath, because upload would otherwise be invisible.
- **The fan ring has no arc,** because Therm doesn't know the fan's top speed.
- **Menu-bar readings** carry small names above them, which can be turned off.

## The ten styles from Phase 7

Ten complete looks for the summary panel. All of them render the same `SummaryModel`, so choosing one changes no data code. Each shows the CPU hottest zone, CPU load, the macOS thermal state, the five busiest apps, one explanation, and links to details and settings.

| Style | Idea | Width |
| --- | --- | --- |
| Quiet | Cards with rings and bars for every part of the Mac | 628 |
| Dial | One instrument gauge: temperature outside, load inside | 320 |
| Timeline | The last 15 minutes first, numbers second | 410 |
| Sentence | Says what is going on in plain words, in a serif face | 350 |
| Ledger | Every reading in one dense table | 380 |
| Field | The whole panel warms from slate to ember | 320 |
| Console | Monospaced text and block meters | 370 |
| Floor plan | Readings placed on a drawing of the Mac | 360 |
| Thermometer | CPU, GPU and battery on one shared vertical scale | 420 |
| Pocket | The smallest panel that still answers the question | 246 |

![All ten, light](images/interface-styles-light.png)
![All ten, dark](images/interface-styles-dark.png)

To try them with live readings, open Settings, then Style. The choice also restyles the details and settings windows.

## Rules every style follows

- A missing temperature is a dash with its reason. It is never replaced by another sensor.
- Temperature color is a drawing scale from 30° to 100°, not a safety limit. Only macOS thermal state uses status colors, always with a symbol and a word.
- Temperature and load never share one axis. Chart color pairs pass the palette validator for lightness, chroma, color-vision separation and contrast in both appearances.
- Labels are sentence case, and each reading has a spoken name and value.

## Reproduce

`swift run ThermGallery build/gallery` renders ten styles × nine mock situations × two appearances (180 images). The situations are normal, busy, serious thermal state, charging, access denied, missing temperature, long app names, empty history and stale readings. These are offscreen renders of the production views with mock data, not screenshots of the running app.
