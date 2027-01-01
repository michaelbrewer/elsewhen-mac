import XCTest
@testable import ElsewhenCore

final class ElsewhenCoreTests: XCTestCase {
    func testBundledDatasetLoadsCoastlinesBordersAndSouthAfricaCities() {
        let dataset = WorldDataset.shared
        XCTAssertGreaterThan(dataset.landRings.count, 500, "50m world.json coastline rings should load")
        XCTAssertGreaterThan(dataset.borderLines.count, 300, "50m borders.json country borders should load")
        XCTAssertGreaterThan(dataset.cities.count, 30_000, "expanded 33,000+ GeoNames city catalog should load")
        XCTAssertNotNil(dataset.city(named: "Cape Town", zoneID: "Africa/Johannesburg"))
        XCTAssertNotNil(dataset.city(named: "Knysna", zoneID: "Africa/Johannesburg"))
        XCTAssertNotNil(dataset.city(named: "Sydney", zoneID: "Australia/Sydney"))

        // Every bundled city must have a valid IANA zone geographically consistent with its longitude
        let jan = Date(timeIntervalSince1970: 1768478400)
        var tzLonCache: [String: Double] = [:]
        for city in dataset.cities {
            let expectedLon: Double
            if let cached = tzLonCache[city.zoneID] {
                expectedLon = cached
            } else {
                guard let tz = TimeZone(identifier: city.zoneID) else {
                    XCTFail("Invalid timezone \(city.zoneID) for \(city.name)")
                    continue
                }
                expectedLon = Double(tz.secondsFromGMT(for: jan)) / 3600.0 * 15.0
                tzLonCache[city.zoneID] = expectedLon
            }
            let diff = abs(SolarMath.wrap180(city.lon - expectedLon))
            XCTAssertLessThanOrEqual(diff, 48.0, "TZ/lon mismatch for \(city.name) (\(city.zoneID))")
        }

        let saMatches = dataset.searchZoneOptions(query: "south africa", limit: 35)
        XCTAssertGreaterThanOrEqual(saMatches.count, 25)
        XCTAssertTrue(saMatches.contains { $0.label == "Cape Town" })
        XCTAssertTrue(dataset.searchZoneOptions(query: "Knysna", limit: 5).contains { $0.label == "Knysna" })
        XCTAssertTrue(dataset.searchZoneOptions(query: "Paarl", limit: 5).contains { $0.label == "Paarl" })

        let jpMatches = dataset.searchZoneOptions(query: "japan", limit: 15)
        XCTAssertTrue(jpMatches.contains { $0.label == "Tokyo" })
        XCTAssertTrue(jpMatches.contains { $0.label == "Kyoto" })

        let hkMatches = dataset.searchZoneOptions(query: "Hong Kong", limit: 7)
        XCTAssertEqual(hkMatches.first?.label, "Hong Kong")
        XCTAssertEqual(hkMatches.first?.zoneID, "Asia/Hong_Kong")

        // Progressive 5-tier zoom LOD tightens clutter at 1x and unlocks rank-5 GeoNames towns at >= 5.5x
        let lod1 = GlobeLOD.forZoom(1.0)
        let lod2 = GlobeLOD.forZoom(2.0)
        let lod3 = GlobeLOD.forZoom(3.2)
        let lod4 = GlobeLOD.forZoom(4.5)
        let lod5 = GlobeLOD.forZoom(6.0)
        XCTAssertEqual(lod1.maxCityRank, 1)
        XCTAssertTrue(lod1.hideUnlabeledMinorPins)
        XCTAssertLessThan(lod1.maxCityRank, lod2.maxCityRank)
        XCTAssertLessThan(lod2.maxCityRank, lod3.maxCityRank)
        XCTAssertLessThan(lod3.maxCityRank, lod4.maxCityRank)
        XCTAssertLessThan(lod4.maxCityRank, lod5.maxCityRank)
        XCTAssertEqual(lod5.maxCityRank, 5)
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

        // Monotonic same-day scrubbing: at 1:13 AM Tue Dec 29 in Carlsbad (73 min), dragging right past
        // 1:13 PM (+12h) to 1:43 PM and 8:52 PM must advance smoothly on Tue Dec 29 (never jumping back to Mon Dec 28)
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let za = TimeZone(identifier: "Africa/Johannesburg")!
        // 2026-12-29 01:13 PST == 2026-12-29 09:13 UTC
        let carlsbad113AM = Date(timeIntervalSince1970: 1798535580)
        let baseMin = ClockMath.minuteOfDay(at: carlsbad113AM, timeZone: la)
        XCTAssertEqual(baseMin, 73.0, accuracy: 0.1)

        // Dragging to ~1:43 PM (823 / 1439) -> +750m (+12h 30m), still Tue Dec 29 in Carlsbad & Knysna
        let scrub143PM = ClockMath.scrubDeltaMinutes(targetFraction: 823.0 / 1439.0, cityDisplayedMinutes: baseMin)
        XCTAssertEqual(scrub143PM, 750.0, accuracy: 0.5)
        let date143PM = carlsbad113AM.addingTimeInterval(scrub143PM * 60.0)
        XCTAssertEqual(ClockMath.formatDateLabel(at: date143PM, timeZone: la), "Tue, Dec 29")
        XCTAssertEqual(ClockMath.formatDateLabel(at: date143PM, timeZone: za), "Tue, Dec 29")
        XCTAssertEqual(ClockMath.dayDiffLabel(at: date143PM, zone: za, referenceZone: la), "")

        // Dragging to ~8:52 PM (1252 / 1439) -> +1179m (+19h 39m), Tue Dec 29 in Carlsbad & Wed Dec 30 Tomorrow in Knysna
        let scrub852PM = ClockMath.scrubDeltaMinutes(targetFraction: 1252.0 / 1439.0, cityDisplayedMinutes: baseMin)
        XCTAssertEqual(scrub852PM, 1179.0, accuracy: 0.5)
        let date852PM = carlsbad113AM.addingTimeInterval(scrub852PM * 60.0)
        XCTAssertEqual(ClockMath.formatDateLabel(at: date852PM, timeZone: la), "Tue, Dec 29")
        XCTAssertEqual(ClockMath.formatDateLabel(at: date852PM, timeZone: za), "Wed, Dec 30")
        XCTAssertEqual(ClockMath.dayDiffLabel(at: date852PM, zone: za, referenceZone: la), "Tomorrow")

        // Dragging Knysna's strip while it's already showing Wed Dec 30 stays on Wed Dec 30
        let knysnaMin = ClockMath.minuteOfDay(at: date852PM, timeZone: za)
        let scrubKnysna3PM = ClockMath.scrubDeltaMinutes(
            targetFraction: 900.0 / 1439.0,
            cityDisplayedMinutes: knysnaMin,
            currentScrubMinutes: scrub852PM
        )
        let dateKnysna3PM = carlsbad113AM.addingTimeInterval(scrubKnysna3PM * 60.0)
        XCTAssertEqual(ClockMath.formatDateLabel(at: dateKnysna3PM, timeZone: za), "Wed, Dec 30")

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

        // Forecast URL requests hourly series covering -48h past through +72h+ future
        let url = OpenMeteoClient.forecastURL(coords: [GeoPoint(lat: -34.04, lon: 23.05)])
        XCTAssertNotNil(url)
        let query = url?.query ?? ""
        XCTAssertTrue(query.contains("hourly=temperature_2m,weather_code"))
        XCTAssertTrue(query.contains("past_days=2"))
        XCTAssertTrue(query.contains("forecast_days=4"))
        XCTAssertTrue(query.contains("timeformat=unixtime"))

        // Hourly forecast decoding + O(log n) interpolation for live, future, past, and out-of-range dates
        let t0: TimeInterval = 1_800_000_000
        let hourlyForecast = """
        {
          "current": {"temperature_2m": 20.0, "weather_code": 0},
          "hourly": {
            "time": [\(Int(t0 - 7200)), \(Int(t0 - 3600)), \(Int(t0)), \(Int(t0 + 3600)), \(Int(t0 + 7200))],
            "temperature_2m": [14.0, 16.0, 20.0, 24.0, 22.0],
            "weather_code": [61, 3, 0, 2, 63]
          }
        }
        """.data(using: .utf8)!
        let parsedHourly = OpenMeteoClient.parseForecastJSON(
            hourlyForecast,
            keys: ["Knysna|Africa/Johannesburg"],
            coords: [GeoPoint(lat: -34.04, lon: 23.05)]
        )
        guard let reading = parsedHourly["Knysna|Africa/Johannesburg"] else {
            XCTFail("Expected hourly reading")
            return
        }
        XCTAssertEqual(reading.hourly.count, 5)

        // Live mode returns current observation (not forecast)
        let liveSnap = reading.snapshot(at: Date(timeIntervalSince1970: t0 + 1800), isScrubbed: false)
        XCTAssertEqual(liveSnap?.celsius, 20.0)
        XCTAssertEqual(liveSnap?.weatherCode, 0)
        XCTAssertEqual(liveSnap?.isForecast, false)

        // Scrubbed forward +1h 15m -> 25% between 24.0 (+1h, code 2) and 22.0 (+2h, code 63) -> 23.5°C, nearest code 2
        let futureSnap = reading.snapshot(at: Date(timeIntervalSince1970: t0 + 4500), isScrubbed: true)
        XCTAssertEqual(futureSnap?.celsius ?? 0, 23.5, accuracy: 0.05)
        XCTAssertEqual(futureSnap?.weatherCode, 2)
        XCTAssertEqual(futureSnap?.isForecast, true)

        // Scrubbed backward -1h 45m -> 25% from -2h (14.0, code 61) toward -1h (16.0, code 3) -> 14.5°C, nearest code 61
        let pastSnap = reading.snapshot(at: Date(timeIntervalSince1970: t0 - 6300), isScrubbed: true)
        XCTAssertEqual(pastSnap?.celsius ?? 0, 14.5, accuracy: 0.05)
        XCTAssertEqual(pastSnap?.weatherCode, 61)
        XCTAssertEqual(pastSnap?.isForecast, true)

        // Boundary endpoints + 30-minute edge grace stay valid; beyond grace returns nil
        XCTAssertEqual(reading.snapshot(at: Date(timeIntervalSince1970: t0 - 7200), isScrubbed: true)?.celsius, 14.0)
        XCTAssertEqual(reading.snapshot(at: Date(timeIntervalSince1970: t0 + 7200), isScrubbed: true)?.celsius, 22.0)
        XCTAssertEqual(reading.snapshot(at: Date(timeIntervalSince1970: t0 + 7200 + 1800), isScrubbed: true)?.celsius, 22.0)
        XCTAssertNil(reading.snapshot(at: Date(timeIntervalSince1970: t0 - 7200 - 1801), isScrubbed: true))
        XCTAssertNil(reading.snapshot(at: Date(timeIntervalSince1970: t0 + 7200 + 1801), isScrubbed: true))
        XCTAssertNil(parsedSingle["Kyoto|Asia/Tokyo"]?.snapshot(at: Date(timeIntervalSince1970: t0), isScrubbed: true))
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
        XCTAssertEqual(ClockMath.dayDiffLabel(at: nyeUTC, zone: tokyo, referenceZone: la), "Tomorrow")
        XCTAssertEqual(ClockMath.dayDiffLabel(at: nyeUTC, zone: la, referenceZone: tokyo), "Yesterday")
        XCTAssertEqual(ClockMath.dayDiffLabel(at: nyeUTC, zone: cairo, referenceZone: joburg), "")
        // Across the international date line: UTC-11 vs UTC+14 = 25h -> +2d when Kiritimati crosses midnight ahead
        let dateLineInstant = Date(timeIntervalSince1970: 1798725600) // 2026-12-31 14:00 UTC -> Pago Pago 03:00 Dec 31, Kiritimati 04:00 Jan 1
        XCTAssertEqual(ClockMath.dayDiffLabel(at: dateLineInstant, zone: kiritimati, referenceZone: pagoPago), "Tomorrow")

        // Same UTC+2 offset: only Current Location prints "Here", non-current prints "Same"
        XCTAssertEqual(ClockMath.relativeOffsetLabel(offsetMinutes: 120, referenceOffsetMinutes: 120, isCurrent: true), "Here")
        XCTAssertEqual(ClockMath.relativeOffsetLabel(offsetMinutes: 120, referenceOffsetMinutes: 120, isCurrent: false), "Same")
        XCTAssertEqual(ClockMath.relativeOffsetLabel(offsetMinutes: 330, referenceOffsetMinutes: 0, isCurrent: false), "+5h 30m")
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
        XCTAssertEqual(HotkeyRouter.action(characters: "i", keyCode: 34, globeMode: false), .inspectCity)
        XCTAssertEqual(HotkeyRouter.action(characters: "I", keyCode: 34, globeMode: true), .inspectCity)
        XCTAssertEqual(HotkeyRouter.action(characters: ",", keyCode: 43, globeMode: false), .toggleSettings)
        XCTAssertEqual(HotkeyRouter.action(characters: ",", keyCode: 43, globeMode: true), .toggleSettings)
        XCTAssertEqual(HotkeyRouter.action(characters: ",", keyCode: 43, command: true, globeMode: false), .toggleSettings)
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
        var home = TrackedCity(name: "Carlsbad", zoneID: "America/Los_Angeles", lat: 33.16, lon: -117.35)
        let id0 = list[0].id
        let id1 = list[1].id
        let id2 = list[2].id
        CityListRules.togglePinned(targetID: id0, homeCity: &home, cities: &list)
        CityListRules.togglePinned(targetID: id1, homeCity: &home, cities: &list)
        XCTAssertEqual(list.filter(\.pinnedInMenuBar).map(\.id), [id0, id1])

        CityListRules.togglePinned(targetID: id2, homeCity: &home, cities: &list)
        XCTAssertEqual(list.filter(\.pinnedInMenuBar).map(\.id), [id1, id2])

        // Reorder moves item cleanly
        XCTAssertTrue(CityListRules.moveCity(in: &list, fromID: id2, toID: id0))
        XCTAssertEqual(list.map(\.id), [id2, id0, id1])

        // Can remove all saved cities down to 0 (Current Location & Home stay pinned outside `cities`)
        XCTAssertTrue(CityListRules.removeCity(from: &list, id: id0))
        XCTAssertTrue(CityListRules.removeCity(from: &list, id: id1))
        XCTAssertTrue(CityListRules.removeCity(from: &list, id: id2))
        XCTAssertTrue(list.isEmpty)
        XCTAssertFalse(CityListRules.removeCity(from: &list, id: id2))

        // existingCities (Current Location / Home) trigger duplicate rejection & homonym disambiguation
        let homeLondonUK = TrackedCity(name: "London", zoneID: "Europe/London", lat: 51.51, lon: -0.13)
        let currentTokyo = TrackedCity(name: "Tokyo", zoneID: "Asia/Tokyo", lat: 35.69, lon: 139.69)
        var saved: [TrackedCity] = []
        XCTAssertNil(CityListRules.addCity(
            to: &saved,
            name: "London",
            zoneID: "Europe/London",
            lat: 51.51,
            lon: -0.13,
            region: "United Kingdom",
            existingCities: [currentTokyo, homeLondonUK]
        ))
        XCTAssertNil(CityListRules.addCity(
            to: &saved,
            name: "Tokyo",
            zoneID: "Asia/Tokyo",
            lat: 35.69,
            lon: 139.69,
            region: "Japan",
            existingCities: [currentTokyo, homeLondonUK]
        ))
        XCTAssertTrue(saved.isEmpty)

        let disambigLondonCA = CityListRules.addCity(
            to: &saved,
            name: "London",
            zoneID: "America/Toronto",
            lat: 42.98,
            lon: -81.25,
            region: "Canada",
            existingCities: [currentTokyo, homeLondonUK]
        )
        XCTAssertEqual(disambigLondonCA?.name, "London (Canada)")
        XCTAssertEqual(saved.count, 1)
    }

    func testExpandedCitiesPerformanceAndSpatialFilter() {
        let dataset = WorldDataset.shared

        // 1. O(1) rank slicing keeps global zoom scanning <= 35 cities
        XCTAssertLessThanOrEqual(dataset.citiesSlice(maxRank: 1).count, 40)
        XCTAssertLessThanOrEqual(dataset.citiesSlice(maxRank: 2).count, 120)
        XCTAssertGreaterThan(dataset.citiesSlice(maxRank: 5).count, 30_000)

        // 2. Spatial bounding-cone filter at 6.5x ultra-zoom over Western Cape prunes >98% of 33k+ cities
        let tCone = CFAbsoluteTimeGetCurrent()
        let halfAngle = GlobeLOD.visibleHalfAngleDegrees(forZoom: 6.5)
        let coneIndices = dataset.candidateCityIndices(
            maxRank: 5,
            viewLat: -33.9,
            viewLon: 19.2,
            halfAngleDeg: halfAngle
        )
        let coneMs = (CFAbsoluteTimeGetCurrent() - tCone) * 1000.0
        XCTAssertGreaterThan(coneIndices.count, 15, "Western Cape should have 15+ GeoNames towns at 6.5x")
        XCTAssertLessThan(coneIndices.count, 400, "Bounding cone should reject >98% of global cities before projection")
        XCTAssertLessThan(coneMs, 25.0, "Spatial cone filtering took \(coneMs)ms")

        // Multi-turn unwrapped spin (+720° / -720°) returns identical candidates — cities never vanish after spinning
        let spunPlus = dataset.candidateCityIndices(maxRank: 5, viewLat: -33.9, viewLon: 19.2 + 720.0, halfAngleDeg: halfAngle)
        let spunMinus = dataset.candidateCityIndices(maxRank: 5, viewLat: -33.9, viewLon: 19.2 - 720.0, halfAngleDeg: halfAngle)
        XCTAssertEqual(spunPlus, coneIndices)
        XCTAssertEqual(spunMinus, coneIndices)

        // High-latitude cone around Reykjavik (64.1°N) includes Reykjavik without poleward cosine clipping
        let northIndices = dataset.candidateCityIndices(maxRank: 5, viewLat: 64.1, viewLon: -21.9, halfAngleDeg: halfAngle)
        XCTAssertTrue(northIndices.contains { dataset.cities[$0].name == "Reykjavík" || dataset.cities[$0].name == "Reykjavik" })

        // 3. Warm offline search across 33k+ cities stays fast (< 25ms) & supports diacritic-insensitive matching
        _ = dataset.searchZoneOptions(query: "init", limit: 7)
        let tSearch = CFAbsoluteTimeGetCurrent()
        let capeHits = dataset.searchZoneOptions(query: "Cape", limit: 7)
        let sbHits = dataset.searchZoneOptions(query: "Santa Barbara", limit: 7)
        let montrealHits = dataset.searchZoneOptions(query: "montreal", limit: 7)
        let saoHits = dataset.searchZoneOptions(query: "sao paulo", limit: 7)
        let searchMs = (CFAbsoluteTimeGetCurrent() - tSearch) * 1000.0
        XCTAssertTrue(capeHits.contains { $0.label == "Cape Town" })
        XCTAssertTrue(sbHits.contains { $0.label == "Santa Barbara" })
        XCTAssertTrue(montrealHits.contains { $0.zoneID == "America/Toronto" && WorldDataset.foldSearchText($0.label).hasPrefix("montreal") })
        XCTAssertTrue(saoHits.contains { $0.zoneID == "America/Sao_Paulo" })
        XCTAssertLessThan(searchMs, 120.0, "Four 33k-city searches took \(searchMs)ms")

        // 4. Exact city lookup never leaks timezone-capital metadata onto unknown remote towns,
        //    and New York merges GeoNames population cleanly without diacritic/alias duplicates
        XCTAssertNil(dataset.exactCity(named: "Hout Bay", zoneID: "Africa/Johannesburg"))
        let nyc = dataset.exactCity(named: "New York", zoneID: "America/New_York")
        XCTAssertGreaterThan(nyc?.population ?? 0, 5_000_000)

        // 5. Direct parseCitiesTSV edge cases (valid, negative coords, malformed lines ignored)
        let sampleTSV = """
        Z\tAfrica/Johannesburg\tAmerica/New_York
        C\tSouth Africa\tUnited States
        Knysna\t0\t-34.04\t23.05\t4\t0\t77000
        BadRowOnlyTwoCols\t0
        OutOfRangeIdx\t99\t0\t0\t5\t0\t1000
        """.data(using: .utf8)!
        let parsedTSV = WorldDataset.parseCitiesTSV(sampleTSV)
        XCTAssertEqual(parsedTSV.count, 1)
        XCTAssertEqual(parsedTSV[0].name, "Knysna")
        XCTAssertEqual(parsedTSV[0].lat, -34.04, accuracy: 0.001)
        XCTAssertEqual(parsedTSV[0].population, 77_000)
    }

    func testCityFactsCuratedWikipediaAndFormatters() {
        // Curated offline facts load cleanly with diacritic-insensitive matching
        let knysnaFacts = CityFactsStore.shared.curatedFacts(name: "Knysna", zoneID: "Africa/Johannesburg")
        XCTAssertEqual(knysnaFacts?.count, 2)
        XCTAssertTrue(knysnaFacts?.first?.contains("Knysna Heads") == true)
        XCTAssertNotNil(CityFactsStore.shared.curatedFacts(name: "Montréal", zoneID: "America/Toronto"))
        XCTAssertNotNil(CityFactsStore.shared.curatedFacts(name: "Bogota", zoneID: "America/Bogota"))
        XCTAssertNotNil(CityFactsStore.shared.curatedFacts(name: "Ōsaka", zoneID: "Asia/Tokyo"))

        // URL construction & strict HTTPS validation
        XCTAssertEqual(
            CityFactsClient.wikipediaSummaryURL(title: "Cape Town, South Africa")?.absoluteString,
            "https://en.wikipedia.org/api/rest_v1/page/summary/Cape_Town,_South_Africa"
        )
        XCTAssertNil(CityFactsClient.wikipediaSummaryURL(title: "   "))
        XCTAssertNotNil(CityFactsClient.safeExternalURL("https://en.wikipedia.org/wiki/Paarl"))
        XCTAssertNil(CityFactsClient.safeExternalURL("http://en.wikipedia.org/wiki/Paarl"))
        XCTAssertNil(CityFactsClient.safeExternalURL("file:///etc/passwd"))
        XCTAssertNil(CityFactsClient.safeExternalURL("javascript:alert(1)"))

        // Wikipedia summary parser strips pronunciation clutter, trims cleanly, and rejects disambiguations
        let wikiJSON = """
        {
          "type": "standard",
          "title": "Paarl",
          "extract": "Paarl (/pɑːrl/ listen) is a city with 112,045 inhabitants in the Western Cape province of South Africa. It is the third-oldest town and European settlement in South Africa. This third sentence pushes past the short character limit so it should be trimmed cleanly on a sentence boundary without breaking mid-word.",
          "content_urls": { "desktop": { "page": "https://en.wikipedia.org/wiki/Paarl" } }
        }
        """.data(using: .utf8)!
        let parsed = CityFactsClient.parseWikipediaSummaryJSON(wikiJSON)
        XCTAssertNotNil(parsed)
        XCTAssertFalse(parsed!.fact.contains("/pɑːrl/"))
        XCTAssertFalse(parsed!.fact.contains("listen"))
        XCTAssertTrue(parsed!.fact.hasSuffix("South Africa."))
        XCTAssertEqual(parsed?.url, "https://en.wikipedia.org/wiki/Paarl")

        let disambigJSON = """
        {"type": "disambiguation", "title": "George", "extract": "George may refer to many things."}
        """.data(using: .utf8)!
        XCTAssertNil(CityFactsClient.parseWikipediaSummaryJSON(disambigJSON))

        // Cache expiry (14d TTL) and LRU pruning
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = CityFactPayload(facts: ["Fresh"], sourceLabel: "Wikipedia", fetchedAt: now.addingTimeInterval(-3600))
        let older = CityFactPayload(facts: ["Older"], sourceLabel: "Wikipedia", fetchedAt: now.addingTimeInterval(-7200))
        let expired = CityFactPayload(facts: ["Old"], sourceLabel: "Wikipedia", fetchedAt: now.addingTimeInterval(-15 * 86_400))
        XCTAssertFalse(fresh.isExpired(now: now))
        XCTAssertTrue(expired.isExpired(now: now))
        let pruned = CityFactPayload.pruneCache(["a": fresh, "b": older, "c": expired], maxEntries: 1, now: now)
        XCTAssertEqual(Array(pruned.keys), ["a"])

        // Pure CityInspectorSummary builds compact non-truncating daylight, distance & population tiles
        let dec = Date(timeIntervalSince1970: 1798482000)
        let ct = InspectedCity(name: "Cape Town", zoneID: "Africa/Johannesburg", lat: -33.92, lon: 18.42, country: "South Africa", population: 4_800_000)
        let summary = CityInspectorSummary.build(
            for: ct,
            at: dec,
            referenceCoord: GeoPoint(lat: 34.05, lon: -118.24),
            isCurrentLocation: false,
            isHome: false,
            tzAbbr: "SAST",
            offsetText: "+10h",
            hour24: false,
            metric: false
        )
        XCTAssertEqual(summary.subtitle, "South Africa · SAST +10h")
        XCTAssertTrue(summary.daylight.detail.contains("↑"))
        XCTAssertTrue(summary.daylight.detail.contains("a"))
        XCTAssertTrue(summary.daylight.detail.contains("p"))
        XCTAssertTrue(summary.distance.value.hasSuffix("mi"))
        XCTAssertTrue(summary.distance.detail.contains("flight"))
        XCTAssertEqual(summary.population.value, "4.8M")
        XCTAssertTrue(summary.offlineFallbackFact.contains("South Africa"))

        // Formatters
        XCTAssertEqual(CityFactsClient.formatPopulation(4_900_000), "4.9M")
        XCTAssertEqual(CityFactsClient.formatPopulation(77_400), "77k")
        XCTAssertEqual(CityFactsClient.formatPopulation(0), "—")
        XCTAssertEqual(CityFactsClient.formatCoordinates(lat: -34.04, lon: 23.05), "34.0°S, 23.1°E")
        XCTAssertEqual(CityFactsClient.formatDaylightDuration(minutes: 864), "14h 24m")
        XCTAssertEqual(CityFactsClient.formatCompactSunTime(337, hour24: false), "5:37a")
        XCTAssertEqual(CityFactsClient.formatCompactSunTime(1200, hour24: false), "8:00p")
        XCTAssertEqual(CityFactsClient.formatCompactSunTime(1200, hour24: true), "20:00")
    }

    func testNearestCityAndResolvedCurrentCity() {
        let dataset = WorldDataset.shared

        // Exact & near-city resolution (Cape Town never collapses to timezone hub Johannesburg)
        let ct = dataset.nearestCity(lat: -33.9249, lon: 18.4241)
        XCTAssertEqual(ct?.name, "Cape Town")
        XCTAssertEqual(ct?.zoneID, "Africa/Johannesburg")

        let carlsbad = dataset.nearestCity(lat: 33.1581, lon: -117.3506)
        XCTAssertEqual(carlsbad?.name, "Carlsbad")
        XCTAssertEqual(carlsbad?.zoneID, "America/Los_Angeles")

        let knysna = dataset.nearestCity(lat: -34.0363, lon: 23.0471)
        XCTAssertEqual(knysna?.name, "Knysna")
        XCTAssertEqual(knysna?.zoneID, "Africa/Johannesburg")

        // Mid-ocean returns nil within 250 km
        XCTAssertNil(dataset.nearestCity(lat: 0.0, lon: -30.0, maxDistanceKm: 250.0))
        XCTAssertNil(dataset.nearestCity(lat: -48.8767, lon: -123.3933, maxDistanceKm: 250.0))

        // Dateline safety: Funafuti (-8.52, 179.22) matched from western side of ±180° (-8.52, -179.8)
        let dateline = dataset.nearestCity(lat: -8.52, lon: -179.8)
        XCTAssertEqual(dateline?.name, "Funafuti")

        // High-latitude safety: Longyearbyen (78.22, 15.55) matched ~101 km east at 78.22°N
        let arctic = dataset.nearestCity(lat: 78.22, lon: 20.0)
        XCTAssertEqual(arctic?.name, "Longyearbyen")

        // Midpoint nearer Algeciras (36.13, -5.45) than Gibraltar (36.13, -5.38)
        XCTAssertEqual(dataset.nearestCity(lat: 36.13, lon: -5.42)?.name, "Algeciras")

        // resolvedCurrentCity ignores locked Mac timezone and coarsens coordinates to 2 decimals (~1 km neighborhood privacy)
        let resolvedCT = dataset.resolvedCurrentCity(lat: -33.9249, lon: 18.4241, fallbackZoneID: "America/Los_Angeles")
        XCTAssertEqual(resolvedCT.name, "Cape Town")
        XCTAssertEqual(resolvedCT.zoneID, "Africa/Johannesburg")
        XCTAssertEqual(resolvedCT.lat ?? 0, -33.92, accuracy: 1e-9)
        XCTAssertEqual(resolvedCT.lon ?? 0, 18.42, accuracy: 1e-9)
        XCTAssertEqual(resolvedCT.region, "South Africa")
        XCTAssertGreaterThan(resolvedCT.population ?? 0, 1_000_000)

        // Exact neighborhood (default) vs Metro precision both coarsen stored coordinates to ~1 km
        let rondeboschExact = dataset.resolvedCurrentCity(lat: -33.9587, lon: 18.4762, precision: .neighborhood)
        XCTAssertEqual(rondeboschExact.name, "Rondebosch")
        XCTAssertEqual(rondeboschExact.zoneID, "Africa/Johannesburg")
        XCTAssertEqual(rondeboschExact.lat ?? 0, -33.96, accuracy: 1e-9)
        XCTAssertEqual(rondeboschExact.lon ?? 0, 18.48, accuracy: 1e-9)

        let rondeboschMetro = dataset.resolvedCurrentCity(lat: -33.9587, lon: 18.4762, precision: .metro)
        XCTAssertEqual(rondeboschMetro.name, "Cape Town")
        XCTAssertEqual(rondeboschMetro.zoneID, "Africa/Johannesburg")
        XCTAssertEqual(rondeboschMetro.lat ?? 0, -33.96, accuracy: 1e-9)
        XCTAssertEqual(rondeboschMetro.lon ?? 0, 18.48, accuracy: 1e-9)

        // Towns >35 km from a major hub (Carlsbad is ~41 km from San Diego) keep their own name in Metro mode
        let carlsbadMetro = dataset.resolvedCurrentCity(lat: 33.16, lon: -117.35, precision: .metro)
        XCTAssertEqual(carlsbadMetro.name, "Carlsbad")

        // resolvedCurrentCity mid-ocean fallback preserves real coordinates with fallback timezone city
        let resolvedOcean = dataset.resolvedCurrentCity(lat: 0.0, lon: -30.0, fallbackZoneID: "America/Los_Angeles")
        XCTAssertEqual(resolvedOcean.zoneID, "America/Los_Angeles")
        XCTAssertEqual(resolvedOcean.lat, 0.0)
        XCTAssertEqual(resolvedOcean.lon, -30.0)
    }

    func testIsSamePlaceAndDisplayItems() {
        let carlsbadHome = TrackedCity(
            name: "Carlsbad",
            zoneID: "America/Los_Angeles",
            lat: 33.16,
            lon: -117.35,
            pinnedInMenuBar: true
        )
        let oceansideJitter = TrackedCity(name: "Oceanside", zoneID: "America/Los_Angeles", lat: 33.20, lon: -117.38)
        let seattle = TrackedCity(name: "Seattle", zoneID: "America/Los_Angeles", lat: 47.61, lon: -122.33)
        let capeTown = TrackedCity(name: "Cape Town", zoneID: "Africa/Johannesburg", lat: -33.92, lon: 18.42)
        let london = TrackedCity(name: "London", zoneID: "Europe/London", lat: 51.51, lon: -0.13)
        let tokyo = TrackedCity(name: "Tokyo", zoneID: "Asia/Tokyo", lat: 35.69, lon: 139.69)

        // isSamePlace rules
        let carlsbadNoCoords = TrackedCity(name: "carlsbad", zoneID: "america/los_angeles")
        XCTAssertTrue(CityListRules.isSamePlace(carlsbadHome, carlsbadNoCoords))
        XCTAssertTrue(CityListRules.isSamePlace(carlsbadHome, oceansideJitter))
        XCTAssertFalse(CityListRules.isSamePlace(carlsbadHome, seattle))
        let gibraltar = TrackedCity(name: "Gibraltar", zoneID: "Europe/Gibraltar", lat: 36.13, lon: -5.38)
        let algeciras = TrackedCity(name: "Algeciras", zoneID: "Europe/Madrid", lat: 36.13, lon: -5.45)
        XCTAssertFalse(CityListRules.isSamePlace(gibraltar, algeciras))

        // At home (including ~5 km reduced-accuracy suburb jitter): merges into slot 0 using homeCity,
        // deduplicates exact saved copy of homeCity, but keeps nearby distinct cities (e.g. Oceanside ~5 km away) visible
        let savedCarlsbad = TrackedCity(name: "Carlsbad", zoneID: "America/Los_Angeles", lat: 33.16, lon: -117.35)
        let savedOceanside = TrackedCity(name: "Oceanside", zoneID: "America/Los_Angeles", lat: 33.20, lon: -117.38)
        let atHomeItems = CityListRules.displayItems(
            currentLocation: oceansideJitter,
            homeCity: carlsbadHome,
            trackedCities: [savedCarlsbad, savedOceanside, london, seattle]
        )
        XCTAssertEqual(atHomeItems.count, 4)
        XCTAssertEqual(atHomeItems[0].id, "current")
        XCTAssertEqual(atHomeItems[0].city, carlsbadHome)
        XCTAssertTrue(atHomeItems[0].city.pinnedInMenuBar)
        XCTAssertTrue(atHomeItems[0].isCurrentLocation)
        XCTAssertTrue(atHomeItems[0].isHome)
        XCTAssertEqual(atHomeItems[0].roleLabel, "My Location · Home")
        XCTAssertTrue(atHomeItems[0].canPin)
        XCTAssertFalse(atHomeItems[0].canRemove)
        XCTAssertFalse(atHomeItems[0].canReorder)
        XCTAssertEqual(atHomeItems[1].city.name, "Oceanside")
        XCTAssertTrue(atHomeItems[1].canPin)
        XCTAssertTrue(atHomeItems[1].canRemove)
        XCTAssertTrue(atHomeItems[1].canReorder)
        XCTAssertNil(atHomeItems[1].roleLabel)
        XCTAssertEqual(atHomeItems[2].city.name, "London")
        XCTAssertEqual(atHomeItems[3].city.name, "Seattle")

        // Travelling: Current Location slot 0 (not pinnable), Home slot 1 (pinnable),
        // nearby saved cities within 35 km (Yokohama ~28 km from Tokyo) remain visible
        let yokohama = TrackedCity(name: "Yokohama", zoneID: "Asia/Tokyo", lat: 35.4437, lon: 139.6380)
        let travelItems = CityListRules.displayItems(
            currentLocation: tokyo,
            homeCity: carlsbadHome,
            trackedCities: [savedCarlsbad, tokyo, yokohama, capeTown, london]
        )
        XCTAssertEqual(travelItems.count, 5)
        XCTAssertEqual(travelItems[0].id, "current")
        XCTAssertEqual(travelItems[0].city.name, "Tokyo")
        XCTAssertTrue(travelItems[0].isCurrentLocation)
        XCTAssertFalse(travelItems[0].isHome)
        XCTAssertEqual(travelItems[0].roleLabel, "My Location")
        XCTAssertFalse(travelItems[0].canPin)
        XCTAssertFalse(travelItems[0].canRemove)
        XCTAssertEqual(travelItems[1].id, "home")
        XCTAssertEqual(travelItems[1].city.name, "Carlsbad")
        XCTAssertFalse(travelItems[1].isCurrentLocation)
        XCTAssertTrue(travelItems[1].isHome)
        XCTAssertEqual(travelItems[1].roleLabel, "Home")
        XCTAssertTrue(travelItems[1].canPin)
        XCTAssertFalse(travelItems[1].canRemove)
        XCTAssertEqual(travelItems[2].city.name, "Yokohama")
        XCTAssertEqual(travelItems[3].city.name, "Cape Town")
        XCTAssertEqual(travelItems[4].city.name, "London")

        // Nearby city within 35 km also stays visible when Home is Tokyo
        let atHomeTokyo = CityListRules.displayItems(
            currentLocation: tokyo,
            homeCity: tokyo,
            trackedCities: [tokyo, yokohama, london]
        )
        XCTAssertEqual(atHomeTokyo.map(\.city.name), ["Tokyo", "Yokohama", "London"])

        // Current Location disabled (nil): removed completely; Home is slot 0 followed by deduplicated saved cities
        let hiddenCurrentItems = CityListRules.displayItems(
            currentLocation: nil,
            homeCity: carlsbadHome,
            trackedCities: [savedCarlsbad, capeTown, london]
        )
        XCTAssertEqual(hiddenCurrentItems.map(\.city.name), ["Carlsbad", "Cape Town", "London"])
        XCTAssertEqual(hiddenCurrentItems[0].id, "home")
        XCTAssertFalse(hiddenCurrentItems[0].isCurrentLocation)
        XCTAssertTrue(hiddenCurrentItems[0].isHome)
        XCTAssertEqual(hiddenCurrentItems[0].roleLabel, "Home")
        XCTAssertTrue(hiddenCurrentItems[0].canPin)
        XCTAssertFalse(hiddenCurrentItems[0].canRemove)

        // Static roleLabel helper & CityListRules.resolvedCity coordinate/population enrichment
        XCTAssertEqual(DisplayCityItem.roleLabel(isCurrentLocation: true, isHome: true), "My Location · Home")
        XCTAssertEqual(DisplayCityItem.roleLabel(isCurrentLocation: true, isHome: false), "My Location")
        XCTAssertEqual(DisplayCityItem.roleLabel(isCurrentLocation: false, isHome: true), "Home")
        XCTAssertNil(DisplayCityItem.roleLabel(isCurrentLocation: false, isHome: false))

        let enriched = CityListRules.resolvedCity(
            name: "Cape Town",
            zoneID: "Africa/Johannesburg",
            lat: nil,
            lon: nil,
            region: "South Africa",
            pinnedInMenuBar: true
        )
        XCTAssertEqual(enriched.lat ?? 0, -33.92, accuracy: 0.1)
        XCTAssertEqual(enriched.lon ?? 0, 18.42, accuracy: 0.1)
        XCTAssertGreaterThan(enriched.population ?? 0, 1_000_000)
        XCTAssertTrue(enriched.pinnedInMenuBar)
    }

    func testTogglePinnedMigrateHomePinAndLocationStatusSubtitle() {
        var home = TrackedCity(name: "Carlsbad", zoneID: "America/Los_Angeles", lat: 33.16, lon: -117.35)
        var cities = [
            TrackedCity(name: "Cape Town", zoneID: "Africa/Johannesburg", lat: -33.92, lon: 18.42),
            TrackedCity(name: "London", zoneID: "Europe/London", lat: 51.51, lon: -0.13),
            TrackedCity(name: "Tokyo", zoneID: "Asia/Tokyo", lat: 35.69, lon: 139.69)
        ]

        // Pin home and Cape Town (max 2)
        CityListRules.togglePinned(targetID: home.id, homeCity: &home, cities: &cities)
        CityListRules.togglePinned(targetID: cities[0].id, homeCity: &home, cities: &cities)
        XCTAssertTrue(home.pinnedInMenuBar)
        XCTAssertTrue(cities[0].pinnedInMenuBar)

        // Pinning London evicts earliest pinned (home)
        CityListRules.togglePinned(targetID: cities[1].id, homeCity: &home, cities: &cities)
        XCTAssertFalse(home.pinnedInMenuBar)
        XCTAssertTrue(cities[0].pinnedInMenuBar)
        XCTAssertTrue(cities[1].pinnedInMenuBar)

        // Travel case: Cape Town matches currentLocation so it is hidden in displayItems,
        // yet pinning Tokyo must still evict Cape Town so total pinned flags never exceed 2 on return home
        let capeTownCurrent = TrackedCity(name: "Cape Town", zoneID: "Africa/Johannesburg", lat: -33.92, lon: 18.42)
        let hiddenDisplay = CityListRules.displayItems(currentLocation: capeTownCurrent, homeCity: home, trackedCities: cities)
        XCTAssertFalse(hiddenDisplay.dropFirst().contains { $0.city.id == cities[0].id })

        CityListRules.togglePinned(targetID: cities[2].id, homeCity: &home, cities: &cities)
        XCTAssertFalse(cities[0].pinnedInMenuBar)
        XCTAssertTrue(cities[1].pinnedInMenuBar)
        XCTAssertTrue(cities[2].pinnedInMenuBar)
        XCTAssertEqual(([home] + cities).filter(\.pinnedInMenuBar).count, 2)

        // Unpinning London leaves only Tokyo
        CityListRules.togglePinned(targetID: cities[1].id, homeCity: &home, cities: &cities)
        XCTAssertFalse(cities[1].pinnedInMenuBar)
        XCTAssertTrue(cities[2].pinnedInMenuBar)

        // Hidden duplicate of homeCity in cities has its pin cleared and never lingers or double-counts
        var dupHome = TrackedCity(name: "Carlsbad", zoneID: "America/Los_Angeles", lat: 33.16, lon: -117.35, pinnedInMenuBar: true)
        var citiesWithDup = [dupHome, cities[1], cities[2]]
        CityListRules.togglePinned(targetID: home.id, homeCity: &home, cities: &citiesWithDup)
        XCTAssertTrue(home.pinnedInMenuBar)
        XCTAssertFalse(citiesWithDup[0].pinnedInMenuBar)
        XCTAssertTrue(citiesWithDup[2].pinnedInMenuBar)
        XCTAssertEqual(([home] + citiesWithDup).filter(\.pinnedInMenuBar).count, 2)

        // migrateHomePin transfers legacy pin from duplicate in cities onto homeCity and clears all matching entries
        var unpinnedHome = TrackedCity(name: "Carlsbad", zoneID: "America/Los_Angeles", lat: 33.16, lon: -117.35, pinnedInMenuBar: false)
        dupHome.pinnedInMenuBar = true
        let nearbyHomeSuburb = TrackedCity(name: "Oceanside", zoneID: "America/Los_Angeles", lat: 33.20, lon: -117.38, pinnedInMenuBar: true)
        let pinnedLondon = TrackedCity(name: "London", zoneID: "Europe/London", lat: 51.51, lon: -0.13, pinnedInMenuBar: true)
        var legacyCities = [dupHome, nearbyHomeSuburb, pinnedLondon]
        XCTAssertTrue(CityListRules.migrateHomePin(homeCity: &unpinnedHome, cities: &legacyCities))
        XCTAssertTrue(unpinnedHome.pinnedInMenuBar)
        XCTAssertFalse(legacyCities[0].pinnedInMenuBar)
        XCTAssertFalse(legacyCities[1].pinnedInMenuBar)
        XCTAssertTrue(legacyCities[2].pinnedInMenuBar)
        // Idempotent once homeCity is already pinned, and returns false when no matching pinned city exists
        XCTAssertFalse(CityListRules.migrateHomePin(homeCity: &unpinnedHome, cities: &legacyCities))
        unpinnedHome.pinnedInMenuBar = false
        XCTAssertFalse(CityListRules.migrateHomePin(homeCity: &unpinnedHome, cities: &legacyCities))
        XCTAssertFalse(unpinnedHome.pinnedInMenuBar)

        // LocationSource.statusSubtitle covers every branch
        XCTAssertEqual(
            LocationSource.manual.statusSubtitle(cityName: "Cape Town", enabled: true, authState: .authorized),
            "Cape Town · Pinned manually"
        )
        XCTAssertEqual(
            LocationSource.manual.statusSubtitle(cityName: "Cape Town", enabled: false, authState: .denied),
            "Off · Hidden from city list"
        )
        XCTAssertEqual(
            LocationSource.coreLocation.statusSubtitle(cityName: "Carlsbad", enabled: false, authState: .authorized),
            "Off · Hidden from city list"
        )
        XCTAssertEqual(
            LocationSource.timezoneFallback.statusSubtitle(cityName: "Carlsbad", enabled: false, authState: .denied),
            "Off · Hidden from city list"
        )
        XCTAssertEqual(
            LocationSource.coreLocation.statusSubtitle(cityName: "Carlsbad", enabled: true, authState: .authorized),
            "Carlsbad · via macOS Location Services"
        )
        XCTAssertEqual(
            LocationSource.timezoneFallback.statusSubtitle(cityName: "Carlsbad", enabled: true, authState: .denied),
            "Carlsbad · Location access off (using timezone)"
        )
        XCTAssertEqual(
            LocationSource.timezoneFallback.statusSubtitle(cityName: "Carlsbad", enabled: true, authState: .restricted),
            "Carlsbad · Location access off (using timezone)"
        )
        XCTAssertEqual(
            LocationSource.timezoneFallback.statusSubtitle(cityName: "Carlsbad", enabled: true, authState: .unavailable),
            "Carlsbad · Timezone fallback"
        )
        XCTAssertEqual(
            LocationSource.timezoneFallback.statusSubtitle(cityName: "Carlsbad", enabled: true, authState: .notDetermined),
            "Carlsbad · Allow Location Services to auto-detect"
        )
        XCTAssertEqual(
            LocationSource.timezoneFallback.statusSubtitle(cityName: "Carlsbad", enabled: true, authState: .authorized),
            "Carlsbad · Updating location…"
        )
    }

    func testFormatMenuBarClockWithExplicitTimeZone() {
        // 2026-12-31 20:00 UTC -> LA is Thu Dec 31 12:00 PM / 12:00; Tokyo is Fri Jan 1 5:00 AM / 05:00
        let nyeUTC = Date(timeIntervalSince1970: 1798747200)
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!

        XCTAssertEqual(ClockMath.formatMenuBarClock(at: nyeUTC, timeZone: la, hour24: false), "Thu Dec 31  12:00 PM")
        XCTAssertEqual(ClockMath.formatMenuBarClock(at: nyeUTC, timeZone: la, hour24: true), "Thu Dec 31  12:00")
        XCTAssertEqual(ClockMath.formatMenuBarClock(at: nyeUTC, timeZone: tokyo, hour24: false), "Fri Jan 1  5:00 AM")
        XCTAssertEqual(ClockMath.formatMenuBarClock(at: nyeUTC, timeZone: tokyo, hour24: true), "Fri Jan 1  05:00")
    }

    func testCityInspectorSummaryCurrentAndHomeRoles() {
        let dec = Date(timeIntervalSince1970: 1798482000)
        let capeTown = InspectedCity(name: "Cape Town", zoneID: "Africa/Johannesburg", lat: -33.92, lon: 18.42, country: "South Africa", population: 4_800_000)
        let carlsbad = InspectedCity(name: "Carlsbad", zoneID: "America/Los_Angeles", lat: 33.16, lon: -117.35, country: "United States", population: 114_746)

        // Current Location while travelling
        let currentTravelling = CityInspectorSummary.build(
            for: capeTown,
            at: dec,
            referenceCoord: GeoPoint(lat: -33.92, lon: 18.42),
            isCurrentLocation: true,
            isHome: false,
            tzAbbr: "SAST",
            offsetText: "Here",
            hour24: false,
            metric: true
        )
        XCTAssertEqual(currentTravelling.distance, InspectorStatTile(value: "Here", detail: "Current location"))

        // At Home (Current Location + Home)
        let atHome = CityInspectorSummary.build(
            for: carlsbad,
            at: dec,
            referenceCoord: GeoPoint(lat: 33.16, lon: -117.35),
            isCurrentLocation: true,
            isHome: true,
            tzAbbr: "PST",
            offsetText: "Here",
            hour24: false,
            metric: false
        )
        XCTAssertEqual(atHome.distance, InspectorStatTile(value: "Here", detail: "My Location · Home"))

        // Home while travelling shows geodesic distance & flight time from Current Location
        let homeWhileTravelling = CityInspectorSummary.build(
            for: carlsbad,
            at: dec,
            referenceCoord: GeoPoint(lat: -33.92, lon: 18.42),
            isCurrentLocation: false,
            isHome: true,
            tzAbbr: "PST",
            offsetText: "-10h",
            hour24: false,
            metric: true
        )
        XCTAssertTrue(homeWhileTravelling.distance.value.hasSuffix("km"))
        XCTAssertTrue(homeWhileTravelling.distance.detail.contains("flight"))

        // Missing coords fallback preserves "Home" vs "—"
        let homeNoCoords = CityInspectorSummary.build(
            for: carlsbad,
            at: dec,
            referenceCoord: nil,
            isCurrentLocation: false,
            isHome: true,
            tzAbbr: "PST",
            offsetText: "-10h",
            hour24: false,
            metric: true
        )
        XCTAssertEqual(homeNoCoords.distance, InspectorStatTile(value: "Home", detail: "No coords"))

        let otherNoCoords = CityInspectorSummary.build(
            for: capeTown,
            at: dec,
            referenceCoord: nil,
            isCurrentLocation: false,
            isHome: false,
            tzAbbr: "SAST",
            offsetText: "+10h",
            hour24: false,
            metric: true
        )
        XCTAssertEqual(otherNoCoords.distance, InspectorStatTile(value: "—", detail: "No coords"))
    }
}
