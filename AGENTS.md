# AGENTS.md

## Architecture
- `Sources/ElsewhenCore/`: pure Swift library (zero UI imports) containing solar/lunar ephemeris & orthographic projection (`SolarMath.swift`), models, TZif zoneinfo reader & city-list rules (`ClockModels.swift`), offline 50m world/borders & 33,700+ city TSV loader (`WorldData.swift`), curated + Wikipedia city facts & inspector stats (`CityFacts.swift`), local greetings (`LocalGreetings.swift`), Open-Meteo decoders (`OpenMeteoClient.swift`), hotkey router (`Hotkeys.swift`), and domino/arc math (`TransitionMath.swift`).
- `Sources/Elsewhen/`: native macOS 14+ AppKit/SwiftUI menu bar app (`ElsewhenApp.swift`, `ElsewhenStore.swift`, popover/globe/row/strip/search/inspector views).
- `Tests/ElsewhenCoreTests/`: XCTest suite covering all pure core math, TZif parsing, dataset integrity, hotkeys, and city-list mutations.

## Commands
- Test: `swift test`
- Build local app: `./scripts/build-app.sh`
- Build universal release DMG: `./scripts/build-dmg.sh`
- Render Retina debug snapshots: `swift build && .build/debug/Elsewhen --snapshot /tmp/elsewhen-shots`

## Conventions
- Keep zero third-party Swift dependencies and minimal optional permissions: optional macOS Location Services only (one-shot fix stopped immediately, coarsened to ~1 km), matched offline against `WorldDataset` with zero third-party location APIs.
- Keep `CurrentLocationMonitor` at `kCLLocationAccuracyBest` plus an immediate `manager.location` check (stopped on first valid fix); lower accuracies trigger macOS `locationd` `#cblsPowerSaver` delays and `CLError.locationUnknown`. For local Location Services testing, sign with a stable local cert via `CODESIGN_IDENTITY="<cert>" ./scripts/build-app.sh` (ad-hoc builds rotate `cdhash` and reset permissions) without committing personal certs or emails.
- Put pure logic in `ElsewhenCore` with unit tests before wiring it into SwiftUI views.
- Keep `#if DEBUG` snapshot code and unit tests isolated so release builds never include test harnesses, mutate live `UserDefaults`, or trigger CoreLocation.
- Verify any UI change visually via `--snapshot` and ensure `swift test` passes before finishing.
- Releasing a version, writing release notes, or refreshing screenshots/social preview: read [docs/RELEASING.md](docs/RELEASING.md).
