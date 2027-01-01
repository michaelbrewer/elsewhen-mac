import Foundation

public struct InspectedCity: Equatable, Identifiable, Sendable {
    public let name: String
    public let zoneID: String
    public let lat: Double?
    public let lon: Double?
    public let country: String
    public let population: Int

    public var id: String { TrackedCity.canonicalKey(name: name, zoneID: zoneID) }
    public var timeZone: TimeZone { TimeZone(identifier: zoneID) ?? .autoupdatingCurrent }

    public init(
        name: String,
        zoneID: String,
        lat: Double?,
        lon: Double?,
        country: String,
        population: Int
    ) {
        self.name = name
        self.zoneID = zoneID
        self.lat = lat
        self.lon = lon
        self.country = country
        self.population = population
    }
}

public struct InspectorStatTile: Equatable, Sendable {
    public let value: String
    public let detail: String

    public init(value: String, detail: String) {
        self.value = value
        self.detail = detail
    }
}

public struct CityInspectorSummary: Equatable, Sendable {
    public let subtitle: String
    public let daylight: InspectorStatTile
    public let distance: InspectorStatTile
    public let population: InspectorStatTile
    public let offlineFallbackFact: String

    public static func build(
        for city: InspectedCity,
        at date: Date,
        referenceCoord: GeoPoint?,
        isCurrentLocation: Bool,
        isHome: Bool,
        tzAbbr: String,
        offsetText: String,
        hour24: Bool,
        metric: Bool
    ) -> CityInspectorSummary {
        let tz = city.timeZone
        let placePart = city.country.isEmpty ? city.zoneID : city.country
        let tzPart = [tzAbbr, offsetText].filter { !$0.isEmpty }.joined(separator: " ")
        let subtitle = [placePart, tzPart].filter { !$0.isEmpty }.joined(separator: " · ")

        let sunTimes: SunTimes? = {
            guard let lat = city.lat, let lon = city.lon else { return nil }
            let off = ClockMath.offsetMinutes(at: date, timeZone: tz)
            return SolarMath.sunTimes(lat: lat, lon: lon, date: date, offsetMinutes: off)
        }()

        let daylight: InspectorStatTile = {
            guard let sun = sunTimes else { return InspectorStatTile(value: "—", detail: city.zoneID) }
            switch sun.kind {
            case .midnightSun:
                return InspectorStatTile(value: "24h", detail: "Midnight sun")
            case .polarNight:
                return InspectorStatTile(value: "0h", detail: "Polar night")
            case .normal:
                let dur = CityFactsClient.formatDaylightDuration(minutes: sun.dayMinutes)
                if let r = sun.riseMinutes, let s = sun.setMinutes {
                    let rStr = CityFactsClient.formatCompactSunTime(r, hour24: hour24)
                    let sStr = CityFactsClient.formatCompactSunTime(s, hour24: hour24)
                    return InspectorStatTile(value: dur, detail: "↑\(rStr) ↓\(sStr)")
                }
                return InspectorStatTile(value: dur, detail: "Solar daylight")
            }
        }()

        let distance: InspectorStatTile = {
            if isCurrentLocation {
                return InspectorStatTile(value: "Here", detail: isHome ? "My Location · Home" : "Current location")
            }
            guard let ref = referenceCoord, let cLat = city.lat, let cLon = city.lon else {
                return InspectorStatTile(value: isHome ? "Home" : "—", detail: "No coords")
            }
            let km = SolarMath.distanceKm(from: ref, to: GeoPoint(lat: cLat, lon: cLon))
            if km < 5.0 {
                if isHome {
                    return InspectorStatTile(value: "Home", detail: "Current base")
                }
                return InspectorStatTile(value: metric ? "0 km" : "0 mi", detail: "Same area")
            }
            let distVal = metric ? km : km * 0.621371
            let distText = "\(Self.groupedInt(Int(distVal.rounded()))) \(metric ? "km" : "mi")"
            let flightText: String
            if km < 350.0 {
                flightText = "Great-circle"
            } else {
                let snapped = max(15, Int((((km / 860.0) * 60.0 + 35.0) / 15.0).rounded()) * 15)
                let hrs = snapped / 60
                let mins = snapped % 60
                if hrs == 0 {
                    flightText = "~\(mins)m flight"
                } else if mins > 0 {
                    flightText = "~\(hrs)h \(mins)m flight"
                } else {
                    flightText = "~\(hrs)h flight"
                }
            }
            return InspectorStatTile(value: distText, detail: flightText)
        }()

        let popValue = CityFactsClient.formatPopulation(city.population)
        let popDetail: String = {
            if let lat = city.lat, let lon = city.lon {
                return CityFactsClient.formatCoordinates(lat: lat, lon: lon)
            }
            return city.zoneID
        }()
        let population = InspectorStatTile(value: popValue, detail: popDetail)

        var bits: [String] = []
        if !city.country.isEmpty { bits.append("Located in \(city.country)") }
        if city.population > 0 { bits.append("population ~\(popValue)") }
        if let sun = sunTimes, sun.kind == .normal {
            bits.append("\(CityFactsClient.formatDaylightDuration(minutes: sun.dayMinutes)) of daylight today")
        }
        let offlineFallback = bits.isEmpty
            ? "Live solar & timezone details for \(city.name)."
            : bits.joined(separator: " · ") + "."

        return CityInspectorSummary(
            subtitle: subtitle,
            daylight: daylight,
            distance: distance,
            population: population,
            offlineFallbackFact: offlineFallback
        )
    }

    private static func groupedInt(_ value: Int) -> String {
        let s = String(abs(value))
        var out = ""
        for (i, ch) in s.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return (value < 0 ? "-" : "") + String(out.reversed())
    }
}

public struct CityFactPayload: Codable, Equatable, Sendable {
    public let facts: [String]
    public let sourceLabel: String
    public let wikiURL: String?
    public let fetchedAt: Date

    public static let cacheTTL: TimeInterval = 14 * 86_400

    public init(facts: [String], sourceLabel: String, wikiURL: String? = nil, fetchedAt: Date = Date()) {
        self.facts = facts
        self.sourceLabel = sourceLabel
        self.wikiURL = wikiURL
        self.fetchedAt = fetchedAt
    }

    public func isExpired(now: Date = Date()) -> Bool {
        now.timeIntervalSince(fetchedAt) >= Self.cacheTTL
    }

    /// Drops expired entries and caps cache size to the `maxEntries` most recent items.
    public static func pruneCache(
        _ cache: [String: CityFactPayload],
        maxEntries: Int = 200,
        now: Date = Date()
    ) -> [String: CityFactPayload] {
        let fresh = cache.filter { !$0.value.isExpired(now: now) }
        guard fresh.count > maxEntries else { return fresh }
        let sorted = fresh.sorted { $0.value.fetchedAt > $1.value.fetchedAt }
        return Dictionary(uniqueKeysWithValues: sorted.prefix(maxEntries).map { ($0.key, $0.value) })
    }
}

/// Offline curated city facts loaded from bundled `facts.json`, matched diacritic-insensitively.
public final class CityFactsStore: Sendable {
    public static let shared = CityFactsStore()

    private let table: [String: [String]]

    public init() {
        self.table = Self.loadFacts()
    }

    public func curatedFacts(name: String, zoneID: String) -> [String]? {
        let key = WorldDataset.foldedKey(name: name, zoneID: zoneID)
        let list = table[key]
        return (list?.isEmpty == false) ? list : nil
    }

    private static func loadFacts() -> [String: [String]] {
        let url = Bundle.module.url(forResource: "facts", withExtension: "json")
            ?? Bundle.main.url(forResource: "facts", withExtension: "json")
        guard let url,
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return [:]
        }
        var folded: [String: [String]] = [:]
        folded.reserveCapacity(raw.count)
        for (k, v) in raw where !v.isEmpty {
            let parts = k.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                folded[WorldDataset.foldedKey(name: parts[0], zoneID: parts[1])] = v
            } else {
                folded[WorldDataset.foldSearchText(k)] = v
            }
        }
        return folded
    }
}

/// Zero-API-key Wikipedia REST summary fetcher + deterministic city stat formatters.
public enum CityFactsClient {
    private struct WikiSummary: Decodable {
        struct URLs: Decodable {
            struct Desktop: Decodable { let page: String? }
            let desktop: Desktop?
        }
        let type: String?
        let extract: String?
        let content_urls: URLs?
    }

    public static func wikipediaSummaryURL(title: String) -> URL? {
        let underscored = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "_")
        guard !underscored.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        guard let encoded = underscored.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(encoded)")
    }

    /// Only permits HTTPS external links before passing cached/remote URLs to NSWorkspace.
    public static func safeExternalURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            return nil
        }
        return url
    }

    /// Parses Wikipedia REST summary JSON, skipping disambiguation pages and trimming cleanly to 1-2 sentences.
    public static func parseWikipediaSummaryJSON(_ data: Data) -> (fact: String, url: String?)? {
        guard let decoded = try? JSONDecoder().decode(WikiSummary.self, from: data) else { return nil }
        if decoded.type?.lowercased() == "disambiguation" { return nil }
        guard let rawExtract = decoded.extract?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawExtract.isEmpty else {
            return nil
        }
        let cleaned = trimToConciseSummary(rawExtract, maxChars: 220)
        guard !cleaned.isEmpty else { return nil }
        let safeURL = safeExternalURL(decoded.content_urls?.desktop?.page)?.absoluteString
        return (cleaned, safeURL)
    }

    /// Removes noisy pronunciation parentheticals and trims cleanly on a sentence boundary.
    public static func trimToConciseSummary(_ text: String, maxChars: Int = 220) -> String {
        var s = text.replacingOccurrences(of: #"\s*\([^)]*(?:listen|\/|ˈ|ˌ|ɑ|ə|ɪ)[^)]*\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " .", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard s.count > maxChars else { return s }

        let chars = Array(s)
        var lastBoundary: Int? = nil
        var i = 0
        while i < min(chars.count - 1, maxChars) {
            let c = chars[i]
            if (c == "." || c == "!" || c == "?") && chars[i + 1] == " " && i >= 24 {
                lastBoundary = i + 1
            }
            i += 1
        }
        if let end = lastBoundary {
            return String(chars[0..<end])
        }
        var cut = maxChars - 1
        while cut > 40 && chars[cut] != " " { cut -= 1 }
        return String(chars[0..<cut]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// Fetches a concise Wikipedia summary for any town; tries "City, Country" first and stops immediately on cancellation.
    public static func fetchWikipediaFact(
        city: String,
        country: String,
        session: URLSession = .shared
    ) async -> CityFactPayload? {
        var candidates: [String] = []
        let trimmedCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCountry.isEmpty && trimmedCountry.lowercased() != city.lowercased() {
            candidates.append("\(city), \(trimmedCountry)")
        }
        candidates.append(city)

        for title in candidates {
            guard !Task.isCancelled else { return nil }
            guard let url = wikipediaSummaryURL(title: title) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 7)
            req.setValue("Elsewhen-macOS/1.1 (https://github.com/michaelbrewer/elsewhen-mac)", forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (data, resp) = try await session.data(for: req)
                guard !Task.isCancelled else { return nil }
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { continue }
                if let parsed = parseWikipediaSummaryJSON(data) {
                    return CityFactPayload(
                        facts: [parsed.fact],
                        sourceLabel: "Wikipedia",
                        wikiURL: parsed.url
                    )
                }
            } catch is CancellationError {
                return nil
            } catch {
                if Task.isCancelled { return nil }
                continue
            }
        }
        return nil
    }

    public static func formatPopulation(_ population: Int) -> String {
        guard population > 0 else { return "—" }
        if population >= 1_000_000 {
            return String(format: "%.1fM", Double(population) / 1_000_000.0)
        }
        if population >= 10_000 {
            return "\(Int((Double(population) / 1_000.0).rounded()))k"
        }
        if population >= 1_000 {
            return String(format: "%.1fk", Double(population) / 1_000.0)
        }
        return "\(population)"
    }

    public static func formatCoordinates(lat: Double, lon: Double) -> String {
        let ns = lat >= 0 ? "N" : "S"
        let ew = lon >= 0 ? "E" : "W"
        return String(format: "%.1f°%@, %.1f°%@", abs(lat), ns, abs(lon), ew)
    }

    public static func formatDaylightDuration(minutes: Double) -> String {
        let total = max(0, min(1440, Int(minutes.rounded())))
        let h = total / 60
        let m = total % 60
        if m == 0 { return "\(h)h" }
        return "\(h)h \(m)m"
    }

    /// Compact sunrise/sunset string that always fits inside a 100pt stat tile (`5:37a` / `05:37`).
    public static func formatCompactSunTime(_ minute: Double, hour24: Bool) -> String {
        var m = Int(minute.rounded()) % 1440
        if m < 0 { m += 1440 }
        let hour = m / 60
        let min = m % 60
        let mm = String(format: "%02d", min)
        if hour24 { return String(format: "%02d:%@", hour, mm) }
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        return "\(h12):\(mm)\(hour < 12 ? "a" : "p")"
    }
}
