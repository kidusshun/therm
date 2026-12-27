# Interface

One design, called Midnight, chosen on 2026-12-27 from ten earlier drafts. The drafts are in the git history up to commit `1d4435be`.

![The panel, light](images/panel-light.png)
![The panel, dark](images/panel-dark.png)
![The panel with the battery graph open](images/panel-battery.png)

- **Numbers first.** The panel is 330 points wide and opens on plain readings: temperature, one explanation, CPU, memory, battery, network, disk and the five busiest apps.
- **One graph at a time.** Clicking a card opens its graph underneath and closes the last one, so the panel stays short and the cards beside it stay put. It always starts closed up. If a graph still wouldn't fit a small screen, the panel scrolls.
- **More in Details** opens the full window at that section.
- **Any card can be turned off** in Settings, General. An odd one out takes the whole row.
- **Menu-bar readings** carry small names above them, which can be turned off.

## Color

The base is deep blue in dark mode, and pale blue with white cards in light mode. The details, settings and welcome windows share it.

Blue and pink separate the two series in every graph: apps and macOS, performance and efficiency cores, on power and on battery, down and up, read and write. Amber is only compressed memory, and orange is only temperature. All of them keep at least 3:1 contrast against the cards in both appearances, and the blue and pink pair was checked for color-vision separation. The graphs take the general approach of iStat Menus as a reference; all drawing, colors and code are Therm's own.

## Rules

- A missing temperature is a dash with its reason. It is never replaced by another sensor.
- Only the macOS thermal state uses status colors, always with a symbol and a word.
- Temperature and load never share one axis.
- Upload and download have separate scales, named by the peaks underneath, because upload would otherwise be invisible. Writing and reading do too.
- Labels are sentence case, and each reading has a spoken name and value.

## Reproduce

`swift run ThermGallery build/gallery` renders the panel in nine mock situations and with each graph open, in both appearances (30 images). The situations are normal, busy, serious thermal state, charging, access denied, missing temperature, long app names, empty history and stale readings. Add `--windows` for the other windows. These are offscreen renders of the production views with mock data, not screenshots of the running app.

The popover doesn't use `hasFullSizeContent`. On macOS 27 that mode can come out 26 points too small, or place the panel 13 points off, and both cut off the panel's edges. A plain backdrop colors the arrow instead. `make acceptance` compares the panel with the outline macOS really shows, with every graph open.
