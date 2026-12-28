import Foundation

public struct WorldCity: Equatable, Hashable, Sendable, Identifiable {
    public let name: String
    public let zoneID: String
    public let lat: Double
    public let lon: Double
    public let rank: Int
    public let country: String

    public var id: String { TrackedCity.canonicalKey(name: name, zoneID: zoneID) }

    public init(name: String, zoneID: String, lat: Double, lon: Double, rank: Int, country: String = "") {
        self.name = name
        self.zoneID = zoneID
        self.lat = lat
        self.lon = lon
        self.rank = rank
        self.country = country
    }
}

public struct ZoneOption: Equatable, Hashable, Sendable, Identifiable {
    public let label: String
    public let zoneID: String
    public let lat: Double?
    public let lon: Double?
    public let country: String
    public let rank: Int

    public var id: String { TrackedCity.canonicalKey(name: label, zoneID: zoneID) }

    public var subtitle: String {
        country.isEmpty ? zoneID : "\(country) · \(zoneID)"
    }

    public init(label: String, zoneID: String, lat: Double? = nil, lon: Double? = nil, country: String = "", rank: Int = 5) {
        self.label = label
        self.zoneID = zoneID
        self.lat = lat
        self.lon = lon
        self.country = country
        self.rank = rank
    }
}

public final class WorldDataset: Sendable {
    public static let shared = WorldDataset()

    public let landRings: [[Double]]
    public let landCoarseRings: [[Double]]
    public let borderLines: [[Double]]
    public let cities: [WorldCity]
    public let zoneOptions: [ZoneOption]

    public init() {
        let rings = Self.loadFlatRings(name: "world")
        self.landRings = rings
        self.landCoarseRings = rings
            .filter { $0.count >= 24 }
            .map { SolarMath.decimateRing($0, keepEvery: 3, minPoints: 10) }
        self.borderLines = Self.loadFlatRings(name: "borders")
        let loadedCities = Self.loadCities()
        self.cities = loadedCities
        self.zoneOptions = Self.buildZoneOptions(from: loadedCities)
    }

    public func city(forZoneID zoneID: String) -> WorldCity? {
        cities.first { $0.zoneID == zoneID }
    }

    public func city(named name: String, zoneID: String) -> WorldCity? {
        let lower = name.lowercased()
        return cities.first { $0.name.lowercased() == lower && $0.zoneID == zoneID }
            ?? cities.first { $0.zoneID == zoneID }
    }

    public func searchZoneOptions(query: String, excluding: Set<String> = [], limit: Int = 8) -> [ZoneOption] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else {
            return zoneOptions
                .filter { !excluding.contains($0.id) }
                .prefix(limit)
                .map { $0 }
        }
        var prefixMatches: [ZoneOption] = []
        var cityContains: [ZoneOption] = []
        var regionMatches: [ZoneOption] = []
        let aliases: [String: String] = [
            "Africa/Johannesburg": "south africa za sa",
            "Europe/London": "uk united kingdom england scotland",
            "Pacific/Auckland": "new zealand nz"
        ]
        for opt in zoneOptions {
            if excluding.contains(opt.id) { continue }
            let labelLower = opt.label.lowercased()
            let countryLower = opt.country.lowercased()
            let zoneLower = opt.zoneID.lowercased().replacingOccurrences(of: "_", with: " ")
            let extra = aliases[opt.zoneID] ?? ""
            if labelLower.hasPrefix(q) {
                prefixMatches.append(opt)
            } else if labelLower.contains(q) {
                cityContains.append(opt)
            } else if countryLower.contains(q) || zoneLower.contains(q) || extra.contains(q) {
                regionMatches.append(opt)
            }
        }
        return Array((prefixMatches + cityContains + regionMatches).prefix(limit))
    }

    public func defaultHomeCity(localZoneID: String = TimeZone.autoupdatingCurrent.identifier) -> TrackedCity {
        if let match = city(forZoneID: localZoneID) {
            return TrackedCity(
                name: match.name,
                zoneID: match.zoneID,
                lat: match.lat,
                lon: match.lon
            )
        }
        return TrackedCity(
            name: Self.labelForZoneID(localZoneID),
            zoneID: localZoneID,
            lat: nil,
            lon: nil
        )
    }

    /// Seeds a balanced set of world cities around the user's local timezone on first launch.
    public func seedCities(localZoneID: String = TimeZone.autoupdatingCurrent.identifier) -> [TrackedCity] {
        let anchors = [
            "America/Los_Angeles",
            "America/New_York",
            "Europe/London",
            "Asia/Tokyo",
            "Australia/Sydney"
        ]
        var result: [TrackedCity] = []
        var seenOffsets = Set<Int>()
        let now = Date()

        func appendZone(_ zoneID: String) {
            guard let tz = TimeZone(identifier: zoneID) else { return }
            let off = tz.secondsFromGMT(for: now)
            guard !seenOffsets.contains(off) else { return }
            seenOffsets.insert(off)
            if let match = city(forZoneID: zoneID) {
                result.append(TrackedCity(name: match.name, zoneID: match.zoneID, lat: match.lat, lon: match.lon))
            } else {
                result.append(TrackedCity(name: Self.labelForZoneID(zoneID), zoneID: zoneID, lat: nil, lon: nil))
            }
        }

        appendZone(localZoneID)
        for anchor in anchors where result.count < 5 {
            appendZone(anchor)
        }
        return result
    }

    public static func labelForZoneID(_ zoneID: String) -> String {
        let last = zoneID.split(separator: "/").last.map(String.init) ?? zoneID
        return last.replacingOccurrences(of: "_", with: " ")
    }

    private static func resourceURL(name: String, ext: String) -> URL? {
        if let url = Bundle.module.url(forResource: name, withExtension: ext) {
            return url
        }
        // Fallback when bundled manually inside Contents/Resources
        return Bundle.main.url(forResource: name, withExtension: ext)
    }

    private static func loadFlatRings(name: String) -> [[Double]] {
        guard let url = resourceURL(name: name, ext: "json"),
              let data = try? Data(contentsOf: url),
              let rings = try? JSONDecoder().decode([[Double]].self, from: data) else {
            return []
        }
        return rings
    }

    private static func loadCities() -> [WorldCity] {
        guard let url = resourceURL(name: "cities", ext: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else {
            return []
        }
        return raw.compactMap { row -> WorldCity? in
            guard row.count >= 5,
                  let name = row[0] as? String,
                  let zone = row[1] as? String,
                  let lat = (row[2] as? NSNumber)?.doubleValue,
                  let lon = (row[3] as? NSNumber)?.doubleValue,
                  let rank = (row[4] as? NSNumber)?.intValue else {
                return nil
            }
            let country = row.count >= 6 ? (row[5] as? String ?? "") : ""
            return WorldCity(name: name, zoneID: zone, lat: lat, lon: lon, rank: rank, country: country)
        }
    }

    private static func buildZoneOptions(from cities: [WorldCity]) -> [ZoneOption] {
        var options: [ZoneOption] = []
        var seenZones = Set<String>()

        for c in cities.sorted(by: { $0.rank != $1.rank ? $0.rank < $1.rank : $0.name < $1.name }) {
            options.append(ZoneOption(
                label: c.name,
                zoneID: c.zoneID,
                lat: c.lat,
                lon: c.lon,
                country: c.country,
                rank: c.rank
            ))
            seenZones.insert(c.zoneID)
        }

        for id in TimeZone.knownTimeZoneIdentifiers.sorted() {
            if seenZones.contains(id) { continue }
            if id.hasPrefix("Etc/") || !id.contains("/") { continue }
            options.append(ZoneOption(label: labelForZoneID(id), zoneID: id))
        }
        return options
    }
}
