#if DEBUG
import AppKit
import ElsewhenCore
import SwiftUI

@MainActor
enum SnapshotRenderer {
    static func renderAll(to outputDir: String) {
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        // Isolated non-persisting store so snapshots never mutate live UserDefaults, CoreLocation, or hit the network.
        let store = ElsewhenStore(persist: false)
        let capeTown = TrackedCity(
            name: "Cape Town",
            zoneID: "Africa/Johannesburg",
            lat: -33.92,
            lon: 18.42,
            region: "South Africa"
        )
        let carlsbad = TrackedCity(
            name: "Carlsbad",
            zoneID: "America/Los_Angeles",
            lat: 33.16,
            lon: -117.35,
            region: "United States",
            pinnedInMenuBar: true
        )
        let knysna = TrackedCity(
            name: "Knysna",
            zoneID: "Africa/Johannesburg",
            lat: -34.04,
            lon: 23.05,
            region: "South Africa"
        )
        let newYork = TrackedCity(
            name: "New York",
            zoneID: "America/New_York",
            lat: 40.71,
            lon: -74.01,
            region: "United States"
        )
        let london = TrackedCity(
            name: "London",
            zoneID: "Europe/London",
            lat: 51.51,
            lon: -0.13,
            region: "United Kingdom"
        )
        let tokyo = TrackedCity(
            name: "Tokyo",
            zoneID: "Asia/Tokyo",
            lat: 35.68,
            lon: 139.69,
            region: "Japan"
        )

        // Pin a deterministic late-afternoon Cape Town timestamp (2026-12-30 16:00 UTC) so
        // snapshots show sunlit coastlines, a dramatic terminator, and repeatable times.
        let sampleNow = Date(timeIntervalSince1970: 1_798_646_400)
        store.now = sampleNow
        let baseHourEpoch = Int64(floor(sampleNow.timeIntervalSince1970 / 3600.0)) * 3600
        func sampleHourly(base: Double, code: Int) -> [HourlyWeatherPoint] {
            (-48...72).map { offset in
                let temp = base + sin(Double(offset) * .pi / 12.0) * 4.5
                let hourCode = (offset >= 3 && offset <= 7 && code == 0) ? 2 : code
                return HourlyWeatherPoint(
                    unixTime: baseHourEpoch + Int64(offset) * 3600,
                    celsius: (temp * 10.0).rounded() / 10.0,
                    weatherCode: hourCode
                )
            }
        }
        let sampleWeatherSpecs: [(TrackedCity, Double, Int)] = [
            (capeTown, 21.0, 1),
            (carlsbad, 19.0, 0),
            (knysna, 22.0, 0),
            (newYork, 6.0, 2),
            (london, 8.0, 61),
            (tokyo, 11.0, 1)
        ]
        for (city, celsius, code) in sampleWeatherSpecs {
            guard let lat = city.lat, let lon = city.lon else { continue }
            store.weather[city.factsKey] = WeatherReading(
                celsius: celsius,
                weatherCode: code,
                fetchedAt: sampleNow,
                lat: lat,
                lon: lon,
                hourly: sampleHourly(base: celsius, code: code)
            )
        }

        // Configure Travelling state: Cape Town (Current Location) + Carlsbad (Home) + Knysna, London, Tokyo
        store.currentLocation = capeTown
        store.currentLocationSource = .coreLocation
        store.locationAuthState = .authorized
        store.homeCity = carlsbad
        store.cities = [knysna, london, tokyo]

        // 1. Dark List View (Travelling: Current Location -> Home -> Saved Cities)
        store.globeMode = false
        store.scrubMinutes = 0
        render(
            view: ElsewhenPopoverView(store: store),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_list_dark.png")
        )

        // 1b. Light List View (Travelling: Current Location -> Home -> Saved Cities)
        render(
            view: ElsewhenPopoverView(store: store),
            appearance: .aqua,
            to: dirURL.appendingPathComponent("app_list_light.png")
        )

        // 1c. Dark List View (At-Home merged state: single "My Location · Home" top card + saved cities)
        store.currentLocation = carlsbad
        store.cities = [knysna, newYork, london, tokyo]
        render(
            view: ElsewhenPopoverView(store: store),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_list_at_home_dark.png")
        )

        // Restore Travelling state for scrubbed, globe, inspector, and settings snapshots
        store.currentLocation = capeTown
        store.cities = [knysna, london, tokyo]

        // 2. Dark List View (Scrubbed +4h 30m — shows live time-aware local greetings & hourly forecast!)
        store.scrubMinutes = 270
        render(
            view: ElsewhenPopoverView(store: store),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_list_scrubbed_dark.png")
        )

        // 3. 1.0x Global Overview (calm, Tier-1 only, faint borders, zero mystery dots)
        store.scrubMinutes = 0
        store.globeMode = true
        render(
            view: ElsewhenPopoverView(store: store, globeSpinOverride: 12, globeLatOverride: 10, globeZoomOverride: 1.0),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_globe_v2_world_dark.png")
        )

        // 4. 2.4x Regional View (Southern Africa capitals & hubs)
        render(
            view: ElsewhenPopoverView(store: store, globeSpinOverride: 24.0, globeLatOverride: -27.5, globeZoomOverride: 2.4),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_globe_lod_2x_dark.png")
        )

        // 5. 5.0x Local Coastal View (South Africa: Cape Town, Stellenbosch, Hermanus, Knysna, George, Gqeberha)
        render(
            view: ElsewhenPopoverView(store: store, globeSpinOverride: 23.05, globeLatOverride: -33.2, globeZoomOverride: 5.0),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_globe_v2_sa_zoom_dark.png")
        )

        // 6. Mid-flight Domino Tumble + Descending Globe (zoom = 0.56)
        render(
            view: ElsewhenPopoverView(
                store: store,
                globeSpinOverride: -102,
                globeLatOverride: 28,
                globeZoomOverride: 1.0,
                transitionZoomOverride: 0.56
            ),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_transition_mid_dark.png")
        )

        // 7. Light Mode Local View (South Africa)
        render(
            view: ElsewhenPopoverView(store: store, globeSpinOverride: 23.05, globeLatOverride: -33.2, globeZoomOverride: 5.0),
            appearance: .aqua,
            to: dirURL.appendingPathComponent("app_globe_v2_sa_zoom_light.png")
        )

        // 8. Jump-to-City active dropdown overlay verification
        store.activeSearch = .jumpOnGlobe
        render(
            view: ElsewhenPopoverView(store: store, globeSpinOverride: -118.24, globeLatOverride: 34.05, globeZoomOverride: 1.0),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_globe_jump_dark.png")
        )
        store.activeSearch = nil

        // 9. Slide-Up City Inspector Sheet (Cape Town curated fact + stat tiles)
        if let capeTown = store.dataset.city(named: "Cape Town", zoneID: "Africa/Johannesburg") {
            store.inspect(worldCity: capeTown)
            render(
                view: ElsewhenPopoverView(store: store, globeSpinOverride: 23.05, globeLatOverride: -33.2, globeZoomOverride: 5.0),
                appearance: .darkAqua,
                to: dirURL.appendingPathComponent("app_inspector_sheet_dark.png")
            )
            store.closeInspector()
        }

        // 10. 6.5x Ultra-Zoom Rank-5 GeoNames towns over Western Cape
        render(
            view: ElsewhenPopoverView(store: store, globeSpinOverride: 19.2, globeLatOverride: -33.9, globeZoomOverride: 6.5),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_globe_ultra_zoom_dark.png")
        )

        // 11. In-Popover Settings View (Location, Feature Toggles, Menu Bar Display, Clock & Units)
        store.globeMode = false
        store.scrubMinutes = 0
        store.showingSettings = true
        render(
            view: ElsewhenPopoverView(store: store),
            appearance: .darkAqua,
            to: dirURL.appendingPathComponent("app_settings_dark.png")
        )
        store.showingSettings = false

        print("SNAPSHOTS_OK \(outputDir)")
    }

    private static func render<V: View>(view: V, appearance: NSAppearance.Name, to url: URL) {
        let size = NSSize(width: 374, height: 556)
        let bgColor: Color = appearance == .darkAqua
            ? Color(red: 0.11, green: 0.115, blue: 0.13)
            : Color(red: 0.96, green: 0.965, blue: 0.975)

        let wrapped = view
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(bgColor)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(appearance == .darkAqua ? 0.16 : 0.12), lineWidth: 1)
            )
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: appearance)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Let onAppear & Canvas layout settle briefly
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        hosting.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }

        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            hosting.displayIgnoringOpacity(hosting.bounds, in: ctx)
        }
        NSGraphicsContext.restoreGraphicsState()

        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
#endif
