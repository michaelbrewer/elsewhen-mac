import XCTest
@testable import ElsewhenCore

final class ElsewhenCoreTests: XCTestCase {
    func testBundledDatasetLoadsCoastlinesBordersAndSouthAfricaCities() {
        let dataset = WorldDataset.shared
        XCTAssertGreaterThan(dataset.landRings.count, 500, "50m world.json coastline rings should load")
        XCTAssertGreaterThan(dataset.borderLines.count, 300, "50m borders.json country borders should load")
        XCTAssertGreaterThan(dataset.cities.count, 1000, "expanded 1,100+ city catalog should load")
        XCTAssertNotNil(dataset.city(named: "Cape Town", zoneID: "Africa/Johannesburg"))
        XCTAssertNotNil(dataset.city(named: "Knysna", zoneID: "Africa/Johannesburg"))
        XCTAssertNotNil(dataset.city(named: "Sydney", zoneID: "Australia/Sydney"))

        // Every bundled city must have a valid IANA zone geographically consistent with its longitude
        let jan = Date(timeIntervalSince1970: 1768478400)
        for city in dataset.cities {
            guard let tz = TimeZone(identifier: city.zoneID) else {
                XCTFail("Invalid timezone \(city.zoneID) for \(city.name)")
                continue
            }
            let expectedLon = Double(tz.secondsFromGMT(for: jan)) / 3600.0 * 15.0
            let diff = abs(SolarMath.wrap180(city.lon - expectedLon))
            XCTAssertLessThanOrEqual(diff, 48.0, "TZ/lon mismatch for \(city.name) (\(city.zoneID))")
        }

        let saMatches = dataset.searchZoneOptions(query: "south africa", limit: 35)
        XCTAssertGreaterThanOrEqual(saMatches.count, 25)
        XCTAssertTrue(saMatches.contains { $0.label == "Cape Town" })
        XCTAssertTrue(saMatches.contains { $0.label == "Knysna" })

        let jpMatches = dataset.searchZoneOptions(query: "japan", limit: 15)
        XCTAssertTrue(jpMatches.contains { $0.label == "Tokyo" })
        XCTAssertTrue(jpMatches.contains { $0.label == "Kyoto" })

        let hkMatches = dataset.searchZoneOptions(query: "Hong Kong", limit: 7)
        XCTAssertEqual(hkMatches.first?.label, "Hong Kong")
        XCTAssertEqual(hkMatches.first?.zoneID, "Asia/Hong_Kong")

        // Progressive zoom LOD tightens clutter at 1x and opens detail as zoom increases
        let lod1 = GlobeLOD.forZoom(1.0)
        let lod2 = GlobeLOD.forZoom(2.0)
        let lod3 = GlobeLOD.forZoom(3.2)
        let lod5 = GlobeLOD.forZoom(5.0)
        XCTAssertEqual(lod1.maxCityRank, 1)
        XCTAssertTrue(lod1.hideUnlabeledMinorPins)
        XCTAssertLessThan(lod1.maxCityRank, lod2.maxCityRank)
        XCTAssertLessThan(lod2.maxCityRank, lod3.maxCityRank)
        XCTAssertLessThan(lod3.maxCityRank, lod5.maxCityRank)
        XCTAssertGreaterThan(lod1.minPinDist, lod5.minPinDist)
        XCTAssertLessThan(lod1.borderOpacity, lod5.borderOpacity)
    }

    func testNightHemispherePolygonAndGreatCircle() {
        let juneNoon = Date(timeIntervalSince1970: 1782043200)
        let sub = SolarMath.subsolarPoint(at: juneNoon)
        // Looking at the Americas/Europe terminator around spin = -90°, night should cover western limb
        let poly = SolarMath.nightHemispherePolygon(subsolar: sub, spin: -90, viewLat: 10, radius: 150)
        XCTAssertGreaterThan(poly.count, 20)

        // Looking straight at midnight (sub.lon + 180) -> full disc in night
        let fullNight = SolarMath.nightHemispherePolygon(subsolar: sub, spin: SolarMath.wrap180(sub.lon + 180), viewLat: -sub.lat, radius: 150)
        XCTAssertEqual(fullNight.count, 72)

        // Great circle LA -> Cape Town
        let arc = SolarMath.greatCircle(
            from: GeoPoint(lat: 34.05, lon: -118.24),
            to: GeoPoint(lat: -33.92, lon: 18.42),
            steps: 32
        )
        XCTAssertEqual(arc.count, 33)
        XCTAssertEqual(arc.first?.lat ?? 0, 34.05, accuracy: 0.01)
        XCTAssertEqual(arc.last?.lat ?? 0, -33.92, accuracy: 0.01)
    }

    func testOrthographicProjectionAndShortestTurn() {
        let center = SolarMath.project(lat: 0, lon: 0, spin: 0, viewLat: 0, radius: 100)
        XCTAssertTrue(center.visible)
        XCTAssertEqual(center.x, 0, accuracy: 1e-6)
        XCTAssertEqual(center.y, 0, accuracy: 1e-6)
        XCTAssertEqual(center.cosc, 1, accuracy: 1e-6)

        let back = SolarMath.project(lat: 0, lon: 180, spin: 0, viewLat: 0, radius: 100)
        XCTAssertFalse(back.visible)

        XCTAssertEqual(SolarMath.shortestTurn(from: 170, to: -170), 20, accuracy: 1e-6)
        XCTAssertEqual(SolarMath.shortestTurn(from: -170, to: 170), -20, accuracy: 1e-6)
    }

    func testSubsolarPointAndDaylightAtSolstices() {
        // June 21, 2026 12:00 UTC -> sun near Tropic of Cancer (+23.4°) and ~0° longitude
        let juneNoon = Date(timeIntervalSince1970: 1782043200)
        let sub = SolarMath.subsolarPoint(at: juneNoon)
        XCTAssertEqual(sub.lat, 23.44, accuracy: 0.6)
        XCTAssertEqual(sub.lon, 0, accuracy: 2.0)

        XCTAssertTrue(SolarMath.isDaylight(lat: 51.51, lon: -0.13, subsolar: sub)) // London midday
        XCTAssertFalse(SolarMath.isDaylight(lat: 35.69, lon: 139.69, subsolar: sub)) // Tokyo night

        // Arctic summer = midnight sun; Antarctic winter = polar night
        let arcticSun = SolarMath.sunTimes(lat: 78.22, lon: 15.65, date: juneNoon, offsetMinutes: 120)
        XCTAssertEqual(arcticSun.kind, .midnightSun)
        XCTAssertEqual(SolarMath.litSpans(for: arcticSun), [LitSpan(x0: 0, x1: 1)])

        let antarcticSun = SolarMath.sunTimes(lat: -77.85, lon: 166.67, date: juneNoon, offsetMinutes: 720)
        XCTAssertEqual(antarcticSun.kind, .polarNight)
        XCTAssertTrue(SolarMath.litSpans(for: antarcticSun).isEmpty)
    }

    func testClipRingToDiscProducesClosedVisiblePolygon() {
        guard let largest = WorldDataset.shared.landRings.max(by: { $0.count < $1.count }) else {
            XCTFail("Missing land rings")
            return
        }
        let poly = SolarMath.clipRingToDisc(ring: largest, spin: 20, viewLat: 30, radius: 150)
        XCTAssertGreaterThan(poly.count, 10)
        for pt in poly {
            XCTAssertLessThanOrEqual(hypot(pt.x, pt.y), 150.5)
        }
    }

    func testMoonPhaseAndScrubDelta() {
        let phase = SolarMath.moonPhase(at: Date(timeIntervalSince1970: 1782043200))
        XCTAssertGreaterThanOrEqual(phase, 0.0)
        XCTAssertLessThan(phase, 1.0)

        let outline = SolarMath.moonLitOutline(phase: 0.5, radius: 10, steps: 16)
        XCTAssertEqual(outline.count, 34)

        // Scrubbing from 23:00 (1380 min) to 01:00 (fraction 1/24 = 60 min) -> +120 min (nearest)
        let delta = ClockMath.scrubDeltaMinutes(targetFraction: 1.0 / 24.0, cityLocalMinutes: 1380)
        XCTAssertEqual(delta, 120, accuracy: 1e-6)
        XCTAssertEqual(ClockMath.formatScrubDelta(195), "+3h 15m")
        XCTAssertEqual(ClockMath.formatScrubDelta(-45), "-45m")
        XCTAssertEqual(ClockMath.formatScrubDelta(0), "")
    }

    func testOpenMeteoGeocodingAndForecastDecoders() {
        let geoJSON = """
        {"results":[
          {"name":"Knysna","admin1":"Western Cape","country":"South Africa","timezone":"Africa/Johannesburg","latitude":-34.0363,"longitude":23.0471,"feature_code":"PPLA3"},
          {"name":"Knysna 5","admin1":"Western Cape","country":"South Africa","timezone":"Africa/Johannesburg","latitude":-34.0333,"longitude":23.0167,"feature_code":"AIRF"},
          {"name":"Invalid","timezone":"Not/A_Zone","latitude":0,"longitude":0}
        ]}
        """.data(using: .utf8)!
        let places = OpenMeteoClient.parseGeocodingJSON(geoJSON)
        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places[0].name, "Knysna")
        XCTAssertEqual(places[0].zoneID, "Africa/Johannesburg")
        XCTAssertEqual(places[0].subtitle, "Western Cape, South Africa")

        let singleForecast = """
        {"current":{"temperature_2m":18.44,"weather_code":2}}
        """.data(using: .utf8)!
        let parsedSingle = OpenMeteoClient.parseForecastJSON(
            singleForecast,
            keys: ["Kyoto|Asia/Tokyo"],
            coords: [GeoPoint(lat: 35.01, lon: 135.77)]
        )
        XCTAssertEqual(parsedSingle["Kyoto|Asia/Tokyo"]?.celsius, 18.4)
        XCTAssertEqual(parsedSingle["Kyoto|Asia/Tokyo"]?.kind, .partly)

        let multiForecast = """
        [
          {"current":{"temperature_2m":10.0,"weather_code":61}},
          {"current":{"temperature_2m":-2.6,"weather_code":73}}
        ]
        """.data(using: .utf8)!
        let parsedMulti = OpenMeteoClient.parseForecastJSON(
            multiForecast,
            keys: ["A", "B"],
            coords: [GeoPoint(lat: 1, lon: 2), GeoPoint(lat: 3, lon: 4)]
        )
        XCTAssertEqual(parsedMulti["A"]?.kind, .rain)
        XCTAssertEqual(parsedMulti["B"]?.kind, .snow)
        XCTAssertEqual(ClockMath.formatTemperature(celsius: 0, unit: .fahrenheit), "32°F")
        XCTAssertEqual(ClockMath.formatTemperature(celsius: 20.4, unit: .celsius), "20°C")
    }

    func testTimeAwareLocalGreetings() {
        let g = LocalGreetings.shared
        XCTAssertEqual(g.greeting(forZoneID: "Africa/Johannesburg", localHour: 9).text, "Goeiemôre")
        XCTAssertEqual(g.greeting(forZoneID: "Africa/Johannesburg", localHour: 20).text, "Goeienaand")

        let tokyoMorning = g.greeting(forZoneID: "Asia/Tokyo", localHour: 8)
        XCTAssertEqual(tokyoMorning.text, "おはよう")
        XCTAssertFalse(tokyoMorning.roman.isEmpty)

        XCTAssertEqual(g.greeting(forZoneID: "Europe/Paris", localHour: 19).text, "Bonsoir")
        XCTAssertEqual(g.greeting(forZoneID: "Australia/Sydney", localHour: 13).text, "G'day")
    }

    func testDayDiffLabelAndRelativeOffsetBoundaries() {
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let cairo = TimeZone(identifier: "Africa/Cairo")!
        let joburg = TimeZone(identifier: "Africa/Johannesburg")!
        let kiritimati = TimeZone(identifier: "Pacific/Kiritimati")!
        let pagoPago = TimeZone(identifier: "Pacific/Pago_Pago")!

        // 2026-12-31 20:00 UTC -> LA is Dec 31 12:00 PM; Tokyo is Jan 1, 2027 5:00 AM (year rollover!)
        let nyeUTC = Date(timeIntervalSince1970: 1798747200)
        XCTAssertEqual(ClockMath.dayDiffLabel(at: nyeUTC, zone: tokyo, homeZone: la), "Tomorrow")
        XCTAssertEqual(ClockMath.dayDiffLabel(at: nyeUTC, zone: la, homeZone: tokyo), "Yesterday")
        XCTAssertEqual(ClockMath.dayDiffLabel(at: nyeUTC, zone: cairo, homeZone: joburg), "")
        // Across the international date line: UTC-11 vs UTC+14 = 25h -> +2d when Kiritimati crosses midnight ahead
        let dateLineInstant = Date(timeIntervalSince1970: 1798725600) // 2026-12-31 14:00 UTC -> Pago Pago 03:00 Dec 31, Kiritimati 04:00 Jan 1
        XCTAssertEqual(ClockMath.dayDiffLabel(at: dateLineInstant, zone: kiritimati, homeZone: pagoPago), "Tomorrow")

        // Same UTC+2 offset: only Home prints "Here", non-home prints "Same"
        XCTAssertEqual(ClockMath.relativeOffsetLabel(offsetMinutes: 120, homeOffsetMinutes: 120, isHome: true), "Here")
        XCTAssertEqual(ClockMath.relativeOffsetLabel(offsetMinutes: 120, homeOffsetMinutes: 120, isHome: false), "Same")
        XCTAssertEqual(ClockMath.relativeOffsetLabel(offsetMinutes: 330, homeOffsetMinutes: 0, isHome: false), "+5h 30m")
    }

    func testNormalSunTimesAndMidnightWraparound() {
        // March 21, 2026 12:00 UTC (equinox) in London (UTC+0): sunrise ~6:00, sunset ~18:00
        let equinox = Date(timeIntervalSince1970: 1774094400)
        let londonSun = SolarMath.sunTimes(lat: 51.51, lon: -0.13, date: equinox, offsetMinutes: 0)
        XCTAssertEqual(londonSun.kind, .normal)
        XCTAssertEqual(londonSun.riseMinutes ?? 0, 360, accuracy: 25)
        XCTAssertEqual(londonSun.setMinutes ?? 0, 1080, accuracy: 25)
        XCTAssertTrue(SolarMath.litAt(times: londonSun, minutes: 720))
        XCTAssertFalse(SolarMath.litAt(times: londonSun, minutes: 60))

        // Reykjavik summer (June 21, 2026, UTC+0): sunset near/past midnight wraps litSpans cleanly
        let june = Date(timeIntervalSince1970: 1782043200)
        let reykjavikSun = SolarMath.sunTimes(lat: 64.14, lon: -21.9, date: june, offsetMinutes: 0)
        XCTAssertEqual(reykjavikSun.kind, .normal)
        let spans = SolarMath.litSpans(for: reykjavikSun)
        XCTAssertGreaterThanOrEqual(spans.count, 1)
        XCTAssertTrue(SolarMath.litAt(times: reykjavikSun, minutes: 720))
    }

    func testDeclutterLayoutLabelsAndSeedCities() {
        // Declutter keeps pinned (`keep: true`) even when closer than minDist, drops non-pinned clash
        let cands = [
            DeclutterCandidate(index: 0, x: 0, y: 0, cosc: 1.0, rank: 1, keep: true),
            DeclutterCandidate(index: 1, x: 5, y: 0, cosc: 0.99, rank: 1, keep: true),
            DeclutterCandidate(index: 2, x: 8, y: 0, cosc: 0.98, rank: 2, keep: false),
            DeclutterCandidate(index: 3, x: 40, y: 0, cosc: 0.95, rank: 2, keep: false)
        ]
        let kept = SolarMath.declutter(cands, minDist: 18)
        XCTAssertEqual(kept.map(\.index), [0, 1, 3])

        // Label near right rim flips cleanly inside the disc
        let nearRim = LabelCandidate(index: 0, name: "Cape Town", x: 110, y: 0, rank: 1, cosc: 0.6)
        let placed = SolarMath.layoutLabels([nearRim], charWidth: 6.4, lineHeight: 13.5, limit: 5, gap: 6, discRadius: 130)
        XCTAssertEqual(placed.count, 1)
        XCTAssertLessThan(placed[0].box.maxX, 110, "Right-rim label should flip left of its dot")

        // Seed cities deduplicate offsets and place local zone first
        let seeded = WorldDataset.shared.seedCities(localZoneID: "Africa/Johannesburg")
        XCTAssertEqual(seeded.first?.zoneID, "Africa/Johannesburg")
        XCTAssertEqual(seeded.count, 5)
        let offsets = Set(seeded.map { $0.timeZone.secondsFromGMT() })
        XCTAssertEqual(offsets.count, seeded.count)
    }

    func testTimeZoneAbbreviationsAcrossDST() {
        let dec = Date(timeIntervalSince1970: 1798482000) // Dec 28, 2026
        let jun = Date(timeIntervalSince1970: 1782043200) // Jun 21, 2026

        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Africa/Johannesburg", at: dec), "SAST")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "America/Los_Angeles", at: dec), "PST")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "America/Los_Angeles", at: jun), "PDT")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Europe/London", at: dec), "GMT")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Europe/London", at: jun), "BST")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Europe/Copenhagen", at: dec), "CET")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Europe/Copenhagen", at: jun), "CEST")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Asia/Tokyo", at: dec), "JST")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Australia/Sydney", at: dec), "AEDT")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Australia/Sydney", at: jun), "AEST")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Pacific/Auckland", at: dec), "NZDT")
        XCTAssertEqual(ClockMath.timeZoneAbbreviation(for: "Pacific/Auckland", at: jun), "NZST")
    }

    func testHotkeyRouterBindingsAndModifierGuards() {
        // J jumps to city from both list and globe
        XCTAssertEqual(HotkeyRouter.action(characters: "j", keyCode: 38, globeMode: false), .jumpToCity)
        XCTAssertEqual(HotkeyRouter.action(characters: "J", keyCode: 38, globeMode: true), .jumpToCity)

        // G / Space toggle globe
        XCTAssertEqual(HotkeyRouter.action(characters: "g", keyCode: 5, globeMode: false), .toggleGlobe)
        XCTAssertEqual(HotkeyRouter.action(characters: " ", keyCode: HotkeyRouter.keySpace, globeMode: true), .toggleGlobe)

        // List-only vs Globe-only keys
        XCTAssertEqual(HotkeyRouter.action(characters: "a", keyCode: 0, globeMode: false), .addCity)
        XCTAssertEqual(HotkeyRouter.action(characters: "a", keyCode: 0, globeMode: true), .jumpToCity)
        XCTAssertEqual(HotkeyRouter.action(characters: "w", keyCode: 13, globeMode: false), .setHome)
        XCTAssertNil(HotkeyRouter.action(characters: "w", keyCode: 13, globeMode: true))
        XCTAssertEqual(HotkeyRouter.action(characters: "+", keyCode: 24, globeMode: true), .zoomGlobe(1.45))
        XCTAssertEqual(HotkeyRouter.action(characters: "-", keyCode: 27, globeMode: true), .zoomGlobe(1.0 / 1.45))
        XCTAssertEqual(HotkeyRouter.action(characters: "1", keyCode: 18, globeMode: true), .resetGlobeZoom)

        // Time scrubbing & toggles
        XCTAssertEqual(HotkeyRouter.action(characters: nil, keyCode: HotkeyRouter.keyRightArrow, globeMode: false), .scrubMinutes(60))
        XCTAssertEqual(HotkeyRouter.action(characters: nil, keyCode: HotkeyRouter.keyLeftArrow, shift: true, globeMode: true), .scrubMinutes(-15))
        XCTAssertEqual(HotkeyRouter.action(characters: "0", keyCode: 29, globeMode: false), .resetScrub)
        XCTAssertEqual(HotkeyRouter.action(characters: "t", keyCode: 17, globeMode: false), .toggleHour24)
        XCTAssertEqual(HotkeyRouter.action(characters: "t", keyCode: 17, option: true, globeMode: false), .toggleTempUnit)
        XCTAssertEqual(HotkeyRouter.action(characters: "f", keyCode: 3, globeMode: false), .toggleTempUnit)
        XCTAssertEqual(HotkeyRouter.action(characters: "u", keyCode: 32, globeMode: false), .toggleOffsetMode)
        XCTAssertEqual(HotkeyRouter.action(characters: nil, keyCode: HotkeyRouter.keyEscape, globeMode: true), .escape)

        // Cmd/Ctrl shortcuts pass through untouched to macOS
        XCTAssertNil(HotkeyRouter.action(characters: "q", keyCode: 12, command: true, globeMode: false))
        XCTAssertNil(HotkeyRouter.action(characters: "j", keyCode: 38, command: true, globeMode: false))
        XCTAssertNil(HotkeyRouter.action(characters: "j", keyCode: 38, control: true, globeMode: false))
    }

    func testDominoKnockAndArcTextMath() {
        // At zoom = 0, no row moves; at zoom = 0.5, row 0 has moved further than row 2 and alternates sides
        let r0Rest = TransitionMath.rowKnock(index: 0, zoom: 0)
        XCTAssertEqual(r0Rest.x, 0)
        XCTAssertEqual(r0Rest.y, 0)
        XCTAssertEqual(r0Rest.scale, 1.0)

        let r0Mid = TransitionMath.rowKnock(index: 0, zoom: 0.5)
        let r1Mid = TransitionMath.rowKnock(index: 1, zoom: 0.5)
        let r2Mid = TransitionMath.rowKnock(index: 2, zoom: 0.5)
        XCTAssertLessThan(r0Mid.x, 0)
        XCTAssertGreaterThan(r1Mid.x, 0)
        XCTAssertGreaterThan(r0Mid.y, r2Mid.y, "Upper rows lead lower rows in the domino wave")
        XCTAssertLessThan(r0Mid.rotationDegrees, 0)
        XCTAssertGreaterThan(r1Mid.rotationDegrees, 0)

        // Arc layout is symmetric: outer chars sit lower and tilt opposite directions
        let arc = TransitionMath.layoutArcText(widths: Array(repeating: 8.0, count: 15), rise: 6.0)
        XCTAssertEqual(arc.chars.count, 15)
        XCTAssertGreaterThan(arc.height, 4.0)
        XCTAssertLessThan(arc.chars.first!.rotationDegrees, 0)
        XCTAssertGreaterThan(arc.chars.last!.rotationDegrees, 0)
        XCTAssertEqual(arc.chars[7].rotationDegrees, 0, accuracy: 0.01)
    }

    func testAstronomyCraftPolishHelpers() throws {
        // Southern Hemisphere moon flips the lit limb horizontally relative to Northern Hemisphere
        let dec = Date(timeIntervalSince1970: 1798482000) // Dec 28, 2026 -> Waning Gibbous
        let info = SolarMath.moonPhaseInfo(at: dec)
        XCTAssertEqual(info.name, "Waning Gibbous")
        XCTAssertGreaterThan(info.illuminationPercent, 65)
        XCTAssertLessThan(info.illuminationPercent, 85)

        let northOutline = SolarMath.moonLitOutline(phase: info.phase, radius: 10, steps: 8, southernHemisphere: false)
        let southOutline = SolarMath.moonLitOutline(phase: info.phase, radius: 10, steps: 8, southernHemisphere: true)
        XCTAssertEqual(northOutline[4].x, -southOutline[4].x, accuracy: 1e-6)

        // Geodesic distance LA <-> Cape Town (~16,050 km) & flight estimate
        let km = SolarMath.distanceKm(
            from: GeoPoint(lat: 34.05, lon: -118.24),
            to: GeoPoint(lat: -33.92, lon: 18.42)
        )
        XCTAssertEqual(km, 16050, accuracy: 20)
        let metricStr = SolarMath.formatDistanceAndFlight(km: km, metric: true)
        XCTAssertTrue(metricStr.contains("km"))
        XCTAssertTrue(metricStr.contains("flight"))
        let shortStr = SolarMath.formatDistanceAndFlight(km: 120, metric: true)
        XCTAssertEqual(shortStr, "120 km")
        // Short flight threshold (~350 km) never renders "~0h 45m"
        let hopStr = SolarMath.formatDistanceAndFlight(km: 355, metric: true)
        XCTAssertEqual(hopStr, "355 km · ~1h flight")

        // Upcoming DST notice: 3d, tomorrow (~25h), and <24h before US spring-forward (2026-03-08 10:00 UTC in LA)
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let mar5 = Date(timeIntervalSince1970: 1772712000) // 2026-03-05 12:00 UTC (~2.9d before)
        XCTAssertEqual(ClockMath.upcomingDSTNotice(for: la, at: mar5), "DST +1h in 3d")
        let mar7Morning = Date(timeIntervalSince1970: 1772874000) // 2026-03-07 09:00 UTC (25h before)
        XCTAssertEqual(ClockMath.upcomingDSTNotice(for: la, at: mar7Morning), "DST +1h tomorrow")
        let mar7Evening = Date(timeIntervalSince1970: 1772920800) // 2026-03-07 22:00 UTC (12h before)
        XCTAssertEqual(ClockMath.upcomingDSTNotice(for: la, at: mar7Evening), "DST +1h <24h")
        // No DST in South Africa
        let za = TimeZone(identifier: "Africa/Johannesburg")!
        XCTAssertNil(ClockMath.upcomingDSTNotice(for: za, at: mar5))

        // Legacy TrackedCity JSON without pinnedInMenuBar decodes cleanly to false
        let legacyJSON = """
        {"id":"11111111-1111-1111-1111-111111111111","name":"Knysna","zoneID":"Africa/Johannesburg","lat":-34.04,"lon":23.05}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(TrackedCity.self, from: legacyJSON)
        XCTAssertEqual(decoded.name, "Knysna")
        XCTAssertFalse(decoded.pinnedInMenuBar)
    }

    func testCityListMutationsPinningAndDisambiguation() {
        var list = [TrackedCity(name: "London", zoneID: "Europe/London", lat: 51.51, lon: -0.13)]

        // Exact duplicate rejected before regional suffix
        XCTAssertNil(CityListRules.addCity(to: &list, name: "London", zoneID: "Europe/London", lat: 51.51, lon: -0.13, region: "United Kingdom"))
        XCTAssertEqual(list.count, 1)

        // Homonym in a different timezone gets regional disambiguation
        let londonCA = CityListRules.addCity(to: &list, name: "London", zoneID: "America/Toronto", lat: 42.98, lon: -81.25, region: "Canada")
        XCTAssertEqual(londonCA?.name, "London (Canada)")
        XCTAssertEqual(list.count, 2)

        // Missing coordinates fall back to bundled WorldDataset
        let knysna = CityListRules.addCity(to: &list, name: "Knysna", zoneID: "Africa/Johannesburg", lat: nil, lon: nil, region: "South Africa")
        XCTAssertNotNil(knysna?.lat)
        XCTAssertNotNil(knysna?.lon)
        XCTAssertEqual(list.count, 3)

        // Max-2 menu bar pinning evicts the earliest pinned city when pinning a 3rd
        let id0 = list[0].id
        let id1 = list[1].id
        let id2 = list[2].id
        CityListRules.togglePinned(in: &list, id: id0)
        CityListRules.togglePinned(in: &list, id: id1)
        XCTAssertEqual(list.filter(\.pinnedInMenuBar).map(\.id), [id0, id1])

        CityListRules.togglePinned(in: &list, id: id2)
        XCTAssertEqual(list.filter(\.pinnedInMenuBar).map(\.id), [id1, id2])

        // Reorder moves item cleanly
        XCTAssertTrue(CityListRules.moveCity(in: &list, fromID: id2, toID: id0))
        XCTAssertEqual(list.map(\.id), [id2, id0, id1])

        // Cannot remove the last remaining city
        XCTAssertTrue(CityListRules.removeCity(from: &list, id: id0))
        XCTAssertTrue(CityListRules.removeCity(from: &list, id: id1))
        XCTAssertFalse(CityListRules.removeCity(from: &list, id: id2))
        XCTAssertEqual(list.count, 1)
    }
}
