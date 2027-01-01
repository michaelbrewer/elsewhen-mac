import Foundation

public struct WorldCity: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let zoneID: String
    public let lat: Double
    public let lon: Double
    public let rank: Int
    public let country: String
    public let population: Int

    public init(
        name: String,
        zoneID: String,
        lat: Double,
        lon: Double,
        rank: Int,
        country: String = "",
        population: Int = 0
    ) {
        self.id = TrackedCity.canonicalKey(name: name, zoneID: zoneID)
        self.name = name
        self.zoneID = zoneID
        self.lat = lat
        self.lon = lon
        self.rank = rank
        self.country = country
        self.population = population
    }
}

public struct ZoneOption: Equatable, Hashable, Sendable, Identifiable {
    public let label: String
    public let zoneID: String
    public let lat: Double?
    public let lon: Double?
    public let country: String
    public let rank: Int
    public let population: Int

    public var id: String { TrackedCity.canonicalKey(name: label, zoneID: zoneID) }

    public var subtitle: String {
        country.isEmpty ? zoneID : "\(country) · \(zoneID)"
    }

    public init(
        label: String,
        zoneID: String,
        lat: Double? = nil,
        lon: Double? = nil,
        country: String = "",
        rank: Int = 5,
        population: Int = 0
    ) {
        self.label = label
        self.zoneID = zoneID
        self.lat = lat
        self.lon = lon
        self.country = country
        self.rank = rank
        self.population = population
    }
}

public final class WorldDataset: @unchecked Sendable {
    public static let shared = WorldDataset()

    public let landRings: [[Double]]
    public let landCoarseRings: [[Double]]
    public let borderLines: [[Double]]
    /// All bundled cities pre-sorted by (rank ASC, population DESC, name ASC).
    public let cities: [WorldCity]

    /// Exclusive end index into `cities` for rank <= r (indices 0...5).
    private let rankEndIndices: [Int]
    /// O(1) lookup of the primary (highest-ranked) city for each IANA timezone.
    private let primaryCityByZone: [String: WorldCity]
    /// Diacritic-insensitive lookup of exact bundled city index by folded `name|zoneID`.
    private let indexByFoldedKey: [String: Int]

    private struct SearchEntry {
        let option: ZoneOption
        let id: String
        let labelUTF8: [UInt8]
        let countryID: UInt16
        let zoneIDIdx: UInt16
    }

    private struct SearchIndexData {
        let entries: [SearchEntry]
        let countriesLower: [[UInt8]]
        let zonesSearchable: [[UInt8]]
    }

    private let searchLock = NSLock()
    private var cachedSearchIndex: SearchIndexData?

    public var zoneOptions: [ZoneOption] {
        searchIndex().entries.map(\.option)
    }

    public init() {
        let rings = Self.loadFlatRings(name: "world")
        self.landRings = rings
        self.landCoarseRings = rings
            .filter { $0.count >= 24 }
            .map { SolarMath.decimateRing($0, keepEvery: 3, minPoints: 10) }
        self.borderLines = Self.loadFlatRings(name: "borders")

        let loadedCities = Self.loadCities()
        self.cities = loadedCities

        // Precompute O(1) rank boundaries, primary timezone anchors, and exact folded-key index.
        var ends = Array(repeating: 0, count: 6)
        var byZone: [String: WorldCity] = [:]
        byZone.reserveCapacity(420)
        var byKey: [String: Int] = [:]
        byKey.reserveCapacity(loadedCities.count)
        for (idx, city) in loadedCities.enumerated() {
            let r = max(1, min(5, city.rank))
            for k in r...5 {
                ends[k] = idx + 1
            }
            if byZone[city.zoneID] == nil {
                byZone[city.zoneID] = city
            }
            let fKey = Self.foldedKey(name: city.name, zoneID: city.zoneID)
            if byKey[fKey] == nil {
                byKey[fKey] = idx
            }
        }
        self.rankEndIndices = ends
        self.primaryCityByZone = byZone
        self.indexByFoldedKey = byKey
    }

    public static func foldSearchText(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func foldedKey(name: String, zoneID: String) -> String {
        "\(foldSearchText(name))|\(zoneID.lowercased())"
    }

    /// O(1) slice of all bundled cities with `rank <= maxRank`.
    public func citiesSlice(maxRank: Int) -> ArraySlice<WorldCity> {
        let clamped = max(0, min(5, maxRank))
        return cities[0..<rankEndIndices[clamped]]
    }

    /// Fast rank-sliced + bounding-cone pre-filter for 60fps globe plotting across 33,000+ cities.
    /// Wraps `viewLon` cleanly so arbitrary multi-turn spins never drop cities, and uses poleward
    /// latitude for longitude span so high-latitude cities are never clipped.
    public func candidateCityIndices(
        maxRank: Int,
        viewLat: Double,
        viewLon: Double,
        halfAngleDeg: Double
    ) -> [Int] {
        let end = rankEndIndices[max(0, min(5, maxRank))]
        guard end > 0 else { return [] }

        let useTightCone = halfAngleDeg < 60.0
        let normViewLon = SolarMath.wrap180(viewLon)
        let polewardLat = min(85.0, abs(viewLat) + halfAngleDeg)
        let cosLat = useTightCone ? max(0.08, cos(polewardLat * SolarMath.deg)) : 1.0
        let maxLonDeg = useTightCone ? min(180.0, halfAngleDeg / cosLat + 2.0) : 180.0

        var out: [Int] = []
        out.reserveCapacity(min(end, 220))
        for i in 0..<end {
            let c = cities[i]
            if useTightCone {
                if abs(c.lat - viewLat) > halfAngleDeg { continue }
                let dLon = SolarMath.wrap180(c.lon - normViewLon)
                if abs(dLon) > maxLonDeg { continue }
            }
            out.append(i)
        }
        return out
    }

    public func city(forZoneID zoneID: String) -> WorldCity? {
        primaryCityByZone[zoneID]
    }

    /// O(1) exact city lookup (diacritic-insensitive) WITHOUT falling back to the timezone capital.
    /// Use this when enriching metadata (population/country) so unknown remote towns never inherit a hub's stats.
    public func exactCity(named name: String, zoneID: String) -> WorldCity? {
        guard let idx = indexByFoldedKey[Self.foldedKey(name: name, zoneID: zoneID)] else { return nil }
        return cities[idx]
    }

    /// O(1) exact dataset index lookup for a city key.
    public func exactCityIndex(named name: String, zoneID: String) -> Int? {
        indexByFoldedKey[Self.foldedKey(name: name, zoneID: zoneID)]
    }

    public func city(named name: String, zoneID: String) -> WorldCity? {
        exactCity(named: name, zoneID: zoneID) ?? primaryCityByZone[zoneID]
    }

    public func nearestCity(
        lat: Double,
        lon: Double,
        maxDistanceKm: Double = 250.0,
        maxRank: Int = 5
    ) -> WorldCity? {
        guard maxDistanceKm >= 0, lat.isFinite, lon.isFinite else { return nil }
        let normLon = SolarMath.wrap180(lon)
        let target = GeoPoint(lat: lat, lon: normLon)
        let latSpanDeg = maxDistanceKm / 111.0
        let polewardLat = min(89.0, abs(lat) + latSpanDeg)
        let cosLat = max(0.08, cos(polewardLat * SolarMath.deg))
        let lonSpanDeg = polewardLat >= 86.0 ? 180.0 : min(180.0, latSpanDeg / cosLat + 0.5)

        var bestCity: WorldCity?
        var bestDist = Double.infinity

        for city in citiesSlice(maxRank: maxRank) {
            if abs(city.lat - lat) > latSpanDeg { continue }
            if abs(SolarMath.wrap180(city.lon - normLon)) > lonSpanDeg { continue }
            let dist = SolarMath.distanceKm(from: target, to: GeoPoint(lat: city.lat, lon: city.lon))
            if dist <= maxDistanceKm && dist < bestDist {
                bestDist = dist
                bestCity = city
            }
        }
        return bestCity
    }

    /// Resolves coordinates offline against the bundled catalog, coarsening stored coords to ~1 km
    /// (2 decimal places) so neighborhood weather & solar strips stay accurate without persisting exact GPS coordinates.
    public func resolvedCurrentCity(
        lat: Double,
        lon: Double,
        precision: LocationPrecision = .neighborhood,
        fallbackZoneID: String = TimeZone.autoupdatingCurrent.identifier
    ) -> TrackedCity {
        let coarseLat = (lat * 100.0).rounded() / 100.0
        let coarseLon = (lon * 100.0).rounded() / 100.0
        let match: WorldCity? = switch precision {
        case .neighborhood:
            nearestCity(lat: lat, lon: lon)
        case .metro:
            nearestCity(lat: lat, lon: lon, maxDistanceKm: 35.0, maxRank: 3)
                ?? nearestCity(lat: lat, lon: lon)
        }
        if let match {
            return TrackedCity(
                name: match.name,
                zoneID: match.zoneID,
                lat: coarseLat,
                lon: coarseLon,
                region: match.country.isEmpty ? nil : match.country,
                population: match.population > 0 ? match.population : nil
            )
        }
        var fallback = defaultHomeCity(localZoneID: fallbackZoneID)
        fallback.lat = coarseLat
        fallback.lon = coarseLon
        return fallback
    }

    public func searchZoneOptions(query: String, excluding: Set<String> = [], limit: Int = 8) -> [ZoneOption] {
        let idx = searchIndex()
        let q = Self.foldSearchText(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else {
            var out: [ZoneOption] = []
            out.reserveCapacity(limit)
            for entry in idx.entries {
                if !excluding.isEmpty && excluding.contains(entry.id) { continue }
                out.append(entry.option)
                if out.count >= limit { break }
            }
            return out
        }

        let qBytes = Array(q.utf8)
        let qFirst = qBytes[0]
        let qCount = qBytes.count
        let checkExcl = !excluding.isEmpty

        // Pre-match the tiny ~230 country and ~390 timezone tables once (O(600)) instead of inside the 33.8k loop.
        var matchedCountries = Set<UInt16>()
        for (i, cBytes) in idx.countriesLower.enumerated() where !cBytes.isEmpty {
            if Self.bytesContain(cBytes, needle: qBytes, firstByte: qFirst) {
                matchedCountries.insert(UInt16(i))
            }
        }
        var matchedZones = Set<UInt16>()
        for (i, zBytes) in idx.zonesSearchable.enumerated() where !zBytes.isEmpty {
            if Self.bytesContain(zBytes, needle: qBytes, firstByte: qFirst) {
                matchedZones.insert(UInt16(i))
            }
        }
        let hasRegionHits = !matchedCountries.isEmpty || !matchedZones.isEmpty

        var prefixMatches: [ZoneOption] = []
        var cityContains: [ZoneOption] = []
        var regionMatches: [ZoneOption] = []
        prefixMatches.reserveCapacity(limit)

        for entry in idx.entries {
            if checkExcl && excluding.contains(entry.id) { continue }
            let nameBytes = entry.labelUTF8
            if nameBytes.count >= qCount && nameBytes[0] == qFirst && Self.bytesHavePrefix(nameBytes, prefix: qBytes) {
                prefixMatches.append(entry.option)
                // Entries are pre-sorted by (rank ASC, pop DESC), so `limit` prefix hits are already optimal.
                if prefixMatches.count >= limit {
                    return prefixMatches
                }
            } else if cityContains.count < limit && Self.bytesContain(nameBytes, needle: qBytes, firstByte: qFirst) {
                cityContains.append(entry.option)
            } else if hasRegionHits && regionMatches.count < limit &&
                        (matchedCountries.contains(entry.countryID) || matchedZones.contains(entry.zoneIDIdx)) {
                regionMatches.append(entry.option)
            }
        }
        return Array((prefixMatches + cityContains + regionMatches).prefix(limit))
    }

    @inline(__always)
    private static func bytesHavePrefix(_ hay: [UInt8], prefix: [UInt8]) -> Bool {
        for i in 1..<prefix.count {
            if hay[i] != prefix[i] { return false }
        }
        return true
    }

    @inline(__always)
    private static func bytesContain(_ hay: [UInt8], needle: [UInt8], firstByte: UInt8) -> Bool {
        let n = needle.count
        let h = hay.count
        if n == 0 || h < n { return false }
        let lastStart = h - n
        var i = 0
        while i <= lastStart {
            if hay[i] == firstByte {
                var matched = true
                var j = 1
                while j < n {
                    if hay[i + j] != needle[j] {
                        matched = false
                        break
                    }
                    j += 1
                }
                if matched { return true }
            }
            i += 1
        }
        return false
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

    private func searchIndex() -> SearchIndexData {
        searchLock.lock()
        if let existing = cachedSearchIndex {
            searchLock.unlock()
            return existing
        }
        searchLock.unlock()

        let built = Self.buildSearchIndex(from: cities)
        searchLock.lock()
        if cachedSearchIndex == nil {
            cachedSearchIndex = built
        }
        let result = cachedSearchIndex!
        searchLock.unlock()
        return result
    }

    private static func buildSearchIndex(from cities: [WorldCity]) -> SearchIndexData {
        let aliases: [String: String] = [
            "Africa/Johannesburg": " south africa za sa",
            "Europe/London": " uk united kingdom england scotland",
            "Pacific/Auckland": " new zealand nz"
        ]

        var countryTable: [[UInt8]] = [[]]
        var countryToID: [String: UInt16] = ["": 0]
        var zoneTable: [[UInt8]] = [[]]
        var zoneToID: [String: UInt16] = ["": 0]
        var zoneLowerRaw: [String: String] = [:]

        func internCountry(_ c: String) -> UInt16 {
            if let id = countryToID[c] { return id }
            let id = UInt16(countryTable.count)
            countryToID[c] = id
            countryTable.append(Array(c.lowercased().utf8))
            return id
        }

        func internZone(_ z: String) -> (id: UInt16, lower: String) {
            if let id = zoneToID[z], let lower = zoneLowerRaw[z] { return (id, lower) }
            let id = UInt16(zoneTable.count)
            let lower = z.lowercased()
            zoneToID[z] = id
            zoneLowerRaw[z] = lower
            let searchable = lower.replacingOccurrences(of: "_", with: " ") + (aliases[z] ?? "")
            zoneTable.append(Array(searchable.utf8))
            return (id, lower)
        }

        var entries: [SearchEntry] = []
        entries.reserveCapacity(cities.count + 120)
        var seenZones = Set<String>()
        seenZones.reserveCapacity(450)

        for c in cities {
            let opt = ZoneOption(
                label: c.name,
                zoneID: c.zoneID,
                lat: c.lat,
                lon: c.lon,
                country: c.country,
                rank: c.rank,
                population: c.population
            )
            let cID = internCountry(c.country)
            let zInfo = internZone(c.zoneID)
            let labelFolded = Self.foldSearchText(c.name)
            entries.append(SearchEntry(
                option: opt,
                id: c.id,
                labelUTF8: Array(labelFolded.utf8),
                countryID: cID,
                zoneIDIdx: zInfo.id
            ))
            seenZones.insert(c.zoneID)
        }

        for id in TimeZone.knownTimeZoneIdentifiers.sorted() {
            if seenZones.contains(id) { continue }
            if id.hasPrefix("Etc/") || !id.contains("/") { continue }
            let label = labelForZoneID(id)
            let opt = ZoneOption(label: label, zoneID: id, rank: 6)
            let zInfo = internZone(id)
            let labelFolded = Self.foldSearchText(label)
            entries.append(SearchEntry(
                option: opt,
                id: opt.id,
                labelUTF8: Array(labelFolded.utf8),
                countryID: 0,
                zoneIDIdx: zInfo.id
            ))
        }
        return SearchIndexData(entries: entries, countriesLower: countryTable, zonesSearchable: zoneTable)
    }

    private static func resourceURL(name: String, ext: String) -> URL? {
        if let url = Bundle.module.url(forResource: name, withExtension: ext) {
            return url
        }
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

    /// Zero-JSON UTF-8 byte parser for interned `cities.tsv` (~10-15ms for 33,840 cities).
    private static func loadCities() -> [WorldCity] {
        guard let url = resourceURL(name: "cities", ext: "tsv"),
              let data = try? Data(contentsOf: url) else {
            return []
        }
        return parseCitiesTSV(data)
    }

    public static func parseCitiesTSV(_ data: Data) -> [WorldCity] {
        var zones: [String] = []
        var countries: [String] = []
        var cities: [WorldCity] = []
        cities.reserveCapacity(34_000)

        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = raw.count
            var i = 0
            let tab: UInt8 = 9
            let nl: UInt8 = 10
            let cr: UInt8 = 13

            func parseInt(_ start: Int, _ end: Int) -> Int {
                var idx = start
                var neg = false
                if idx < end && base[idx] == 45 { neg = true; idx += 1 }
                var val = 0
                while idx < end {
                    let b = base[idx]
                    if b >= 48 && b <= 57 {
                        val = val * 10 + Int(b - 48)
                    } else {
                        break
                    }
                    idx += 1
                }
                return neg ? -val : val
            }

            func parseDouble(_ start: Int, _ end: Int) -> Double {
                var idx = start
                var neg = false
                if idx < end && base[idx] == 45 { neg = true; idx += 1 }
                var intPart: Double = 0
                while idx < end {
                    let b = base[idx]
                    if b >= 48 && b <= 57 {
                        intPart = intPart * 10.0 + Double(b - 48)
                        idx += 1
                    } else {
                        break
                    }
                }
                var fracPart: Double = 0
                if idx < end && base[idx] == 46 {
                    idx += 1
                    var scale = 0.1
                    while idx < end {
                        let b = base[idx]
                        if b >= 48 && b <= 57 {
                            fracPart += Double(b - 48) * scale
                            scale *= 0.1
                            idx += 1
                        } else {
                            break
                        }
                    }
                }
                let res = intPart + fracPart
                return neg ? -res : res
            }

            func makeString(_ start: Int, _ end: Int) -> String {
                if start >= end { return "" }
                return String(decoding: UnsafeBufferPointer(start: base.advanced(by: start), count: end - start), as: UTF8.self)
            }

            while i < count {
                let lineStart = i
                var lineEnd = i
                while lineEnd < count && base[lineEnd] != nl {
                    lineEnd += 1
                }
                i = lineEnd < count ? lineEnd + 1 : count
                while lineEnd > lineStart && base[lineEnd - 1] == cr {
                    lineEnd -= 1
                }
                guard lineEnd > lineStart else { continue }

                // Header lines: Z\t... (zones) and C\t... (countries)
                if lineEnd - lineStart >= 2 && base[lineStart + 1] == tab {
                    let tag = base[lineStart]
                    if tag == 90 || tag == 67 { // 'Z' or 'C'
                        var table: [String] = []
                        var p = lineStart + 2
                        while p <= lineEnd {
                            var q = p
                            while q < lineEnd && base[q] != tab { q += 1 }
                            table.append(makeString(p, q))
                            p = q + 1
                        }
                        if tag == 90 { zones = table } else { countries = table }
                        continue
                    }
                }

                // Data row: name \t zoneIdx \t lat \t lon \t rank \t countryIdx \t pop
                var f0 = lineStart, f1 = 0, f2 = 0, f3 = 0, f4 = 0, f5 = 0, f6 = 0
                var field = 0
                var p = lineStart
                while p < lineEnd {
                    if base[p] == tab {
                        field += 1
                        switch field {
                        case 1: f1 = p
                        case 2: f2 = p
                        case 3: f3 = p
                        case 4: f4 = p
                        case 5: f5 = p
                        case 6: f6 = p
                        default: break
                        }
                    }
                    p += 1
                }
                guard field >= 6 else { continue }

                let zIdx = parseInt(f1 + 1, f2)
                let cIdx = parseInt(f5 + 1, f6)
                guard zones.indices.contains(zIdx), countries.indices.contains(cIdx) else { continue }

                let name = makeString(f0, f1)
                let lat = parseDouble(f2 + 1, f3)
                let lon = parseDouble(f3 + 1, f4)
                let rank = parseInt(f4 + 1, f5)
                let pop = parseInt(f6 + 1, lineEnd)
                cities.append(WorldCity(
                    name: name,
                    zoneID: zones[zIdx],
                    lat: lat,
                    lon: lon,
                    rank: rank,
                    country: countries[cIdx],
                    population: pop
                ))
            }
        }
        return cities
    }
}
