# Elsewhen for macOS

A native SwiftUI & AppKit macOS menu bar world clock and spinnable 3D orthographic globe, inspired by Jason Fried's [Elsewhen](https://github.com/basecamp/omarchy/tree/quattro/shell/plugins/panels/elsewhen) for Omarchy.

Requires **macOS 14 (Sonoma) or later** (Apple Silicon & Intel universal binary). Zero third-party Swift dependencies and zero macOS privacy prompts.

<table>
  <tr>
    <th width="50%">City List &amp; Daylight Strips</th>
    <th width="50%">±48h Scrubbed Hourly Weather</th>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/list.png" alt="City List &amp; Daylight Strips" width="340" /></td>
    <td align="center"><img src="docs/screenshots/list-scrubbed.png" alt="Scrubbed Hourly Weather" width="340" /></td>
  </tr>
  <tr>
    <th width="50%">Domino-Tumble Transition</th>
    <th width="50%">Slide-Up City Inspector</th>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/transition.png" alt="Domino-Tumble Transition" width="340" /></td>
    <td align="center"><img src="docs/screenshots/inspector.png" alt="Slide-Up City Inspector" width="340" /></td>
  </tr>
  <tr>
    <th width="50%">1× Global Overview</th>
    <th width="50%">5× Coastal Zoom</th>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/globe-world.png" alt="1× Global Overview" width="340" /></td>
    <td align="center"><img src="docs/screenshots/globe-zoom.png" alt="5× South Africa Coastal Zoom" width="340" /></td>
  </tr>
</table>

## Features
- **23.4° tilted menu bar globe + pinned clocks**: toggle between **Globe Only** and **Date, Time & Globe** in **Settings** (`,`), plus pin up to 2 extra city clocks directly in the menu bar (`📌` on hover; unpin from hover, Settings, or right-click).
- **Scrubbable 24h solar daylight strips**: live sunrise/sunset spans (including midnight sun & polar night), golden sun by day, hemisphere-accurate real moon phase by night (flipped in the Southern Hemisphere) with instant hover tooltips (`Waning Gibbous · 77%`), drag-to-reorder cards, and upcoming DST shift badges (`DST +1h in 3d`).
- **True DST-aware timezone names & hover greetings**: reads macOS's native TZif zoneinfo (`PST`/`PDT`, `GMT`/`BST`, `SAST`, `JST`, `AEDT`, `NZDT`) and reveals time-of-day local-language greetings on hover.
- **Spinnable, zoomable (`1×–8×`) 3D orthographic globe**: Natural Earth 1:50m coastlines and country borders, real night-hemisphere shadow with golden terminator, progressive 5-tier zoom LOD across **33,700+ bundled offline cities**, great-circle arcs, geodesic distance & estimated flight time, click-to-fly, Jump-to-City search (`J`), and `-12h…+12h` live scrubbing.
- **Slide-up City Inspector Sheet (`ⓘ` / `I`)**: click `ⓘ` on any city card or the globe footer (or press `I`) to inspect curated interesting facts (with on-demand Wikipedia summary fallback), local greetings, today's daylight duration + sunrise/sunset, flight distance, population, and coordinates.
- **Domino-tumble transition**: clicking the tilted hero globe scatters city cards out of the way as the globe drops in (`Shift`-click for 3× slow-motion; respects macOS **Reduce Motion**).
- **Open-Meteo town search & live + scrubbed weather**: search any town worldwide and view live temperatures (`°F`/`°C`) plus interpolated ±48h past/future hourly weather as you scrub time — toggleable on/off in **Settings** along with **City Facts & Inspector**, with zero API keys.

## Install

### Download DMG (Recommended)
1. Download `Elsewhen-<version>-universal.dmg` from [GitHub Releases](https://github.com/michaelbrewer/elsewhen-mac/releases).
2. Drag **Elsewhen.app** into **Applications**.
3. Because this open-source build is ad-hoc signed (not notarized with an Apple Developer ID), clear the quarantine attribute once if macOS Gatekeeper warns on first launch:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Elsewhen.app
   ```

### Homebrew Cask
```bash
brew install --cask https://raw.githubusercontent.com/michaelbrewer/elsewhen-mac/main/Casks/elsewhen.rb
xattr -dr com.apple.quarantine /Applications/Elsewhen.app
```

### Build from Source
```bash
./scripts/build-app.sh
open Elsewhen.app
```

Build a universal (`arm64` + `x86_64`) DMG + SHA-256 checksum:
```bash
./scripts/build-dmg.sh
```

Run the unit test suite:
```bash
swift test
```

## Keyboard Shortcuts
| Key | Action |
|---|---|
| `J` | Jump to any city or town on the globe |
| `G` / `Space` | Toggle between Globe and City List |
| `A` / `/` | Add a city or town (or Jump in Globe mode) |
| `W` | Set your home location |
| `←` / `→` | Scrub time ±1h (`⇧←` / `⇧→` for ±15m) |
| `0` | Reset scrubbed time to now |
| `↑` / `↓` | Select city (`⌫` to remove) |
| `+` / `−` / `1` | Zoom globe in / out / reset to `1×` |
| `T` / `U` / `F` | Toggle 12h·24h / Relative·UTC / °F·°C |
| `I` | Open / close City Inspector Sheet (facts & solar stats) |
| `,` / `⌘,` | Open / close Settings (Weather & Facts toggles, Menu Bar, Units) |
| `R` / `Esc` | Refresh weather / unwind settings, inspector, search, scrub, or view |

## Pairing with macOS's Built-in Clock
macOS doesn't allow removing the built-in top-right clock, so if you enable **Clock + Globe** in **Settings**:
1. Open **Settings** (`,`) in Elsewhen → **Open macOS Clock Settings…**
2. Set Clock style to **Analog** and turn off **Show date** and **Show the day of the week**.
3. Hold `⌘` and drag Elsewhen next to the tiny analog clock icon.

## Privacy & Network
Elsewhen works offline out of the box using bundled Natural Earth maps, **33,700+ GeoNames/Natural Earth cities**, local greetings, and curated city facts. Optional network requests go only to [Open-Meteo](https://open-meteo.com/) for live weather forecasts and remote town search (CC BY 4.0, non-commercial use) and [Wikipedia](https://en.wikipedia.org/) for on-demand city summaries when inspecting cities not in the bundled facts table (CC BY-SA 4.0, cached locally for 14 days; see [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)). No telemetry, no analytics, and no system permission prompts.

## License
MIT — see [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
