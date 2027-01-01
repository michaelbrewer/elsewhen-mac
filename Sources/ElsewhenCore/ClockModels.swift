import Foundation

public struct TrackedCity: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var zoneID: String
    public var lat: Double?
    public var lon: Double?
    public var region: String?
    public var pinnedInMenuBar: Bool
    public var population: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        zoneID: String,
        lat: Double? = nil,
        lon: Double? = nil,
        region: String? = nil,
        pinnedInMenuBar: Bool = false,
        population: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.zoneID = zoneID
        self.lat = lat
        self.lon = lon
        self.region = region
        self.pinnedInMenuBar = pinnedInMenuBar
        self.population = population
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, zoneID, lat, lon, region, pinnedInMenuBar, population
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.zoneID = try c.decode(String.self, forKey: .zoneID)
        self.lat = try c.decodeIfPresent(Double.self, forKey: .lat)
        self.lon = try c.decodeIfPresent(Double.self, forKey: .lon)
        self.region = try c.decodeIfPresent(String.self, forKey: .region)
        self.pinnedInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .pinnedInMenuBar) ?? false
        self.population = try c.decodeIfPresent(Int.self, forKey: .population)
    }

    public static func canonicalKey(name: String, zoneID: String) -> String {
        "\(name.lowercased())|\(zoneID.lowercased())"
    }

    public var factsKey: String {
        Self.canonicalKey(name: name, zoneID: zoneID)
    }

    public var timeZone: TimeZone {
        TimeZone(identifier: zoneID) ?? .autoupdatingCurrent
    }
}

public enum LocationSource: String, Codable, Equatable, Sendable {
    case coreLocation
    case manual
    case timezoneFallback

    public func statusSubtitle(
        cityName: String,
        enabled: Bool,
        authState: LocationAuthState
    ) -> String {
        if !enabled {
            return "Off · Hidden from city list"
        }
        if self == .manual {
            return "\(cityName) · Pinned manually"
        }
        if self == .coreLocation {
            return "\(cityName) · via macOS Location Services"
        }
        switch authState {
        case .denied, .restricted:
            return "\(cityName) · Location access off (using timezone)"
        case .unavailable:
            return "\(cityName) · Timezone fallback"
        case .notDetermined:
            return "\(cityName) · Allow Location Services to auto-detect"
        case .authorized:
            return "\(cityName) · Updating location…"
        }
    }
}

public enum LocationPrecision: String, Codable, CaseIterable, Sendable {
    case neighborhood
    case metro
}

public enum LocationAuthState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
    case unavailable
}

public struct DisplayCityItem: Equatable, Identifiable, Sendable {
    public let city: TrackedCity
    public let isCurrentLocation: Bool
    public let isHome: Bool

    public init(city: TrackedCity, isCurrentLocation: Bool, isHome: Bool) {
        self.city = city
        self.isCurrentLocation = isCurrentLocation
        self.isHome = isHome
    }

    public var id: String {
        if isCurrentLocation { return "current" }
        if isHome { return "home" }
        return city.id.uuidString
    }

    public var canPin: Bool { !isCurrentLocation || isHome }
    public var canRemove: Bool { !isCurrentLocation && !isHome }
    public var canReorder: Bool { !isCurrentLocation && !isHome }

    public static func roleLabel(isCurrentLocation: Bool, isHome: Bool) -> String? {
        if isCurrentLocation && isHome { return "My Location · Home" }
        if isCurrentLocation { return "My Location" }
        if isHome { return "Home" }
        return nil
    }

    public var roleLabel: String? {
        Self.roleLabel(isCurrentLocation: isCurrentLocation, isHome: isHome)
    }
}

/// Pure city-list mutation rules shared between ElsewhenStore and unit tests.
public enum CityListRules {
    /// Builds a `TrackedCity` with bundled coordinate & population fallback when missing.
    public static func resolvedCity(
        name: String,
        lookupName: String? = nil,
        zoneID: String,
        lat: Double?,
        lon: Double?,
        region: String? = nil,
        population: Int? = nil,
        pinnedInMenuBar: Bool = false,
        dataset: WorldDataset = .shared
    ) -> TrackedCity {
        let queryName = lookupName ?? name
        let exactMatch = dataset.exactCity(named: queryName, zoneID: zoneID)
        var resolvedLat = lat
        var resolvedLon = lon
        if resolvedLat == nil || resolvedLon == nil,
           let match = exactMatch ?? dataset.city(forZoneID: zoneID) {
            resolvedLat = match.lat
            resolvedLon = match.lon
        }
        let resolvedPop = (population ?? 0) > 0
            ? population
            : exactMatch.flatMap { $0.population > 0 ? $0.population : nil }
        return TrackedCity(
            name: name,
            zoneID: zoneID,
            lat: resolvedLat,
            lon: resolvedLon,
            region: region,
            pinnedInMenuBar: pinnedInMenuBar,
            population: resolvedPop
        )
    }

    /// Appends a city with duplicate rejection, homonym disambiguation ("Name (Region)"),
    /// and bundled coordinate fallback. Returns the added city, or nil if duplicate.
    @discardableResult
    public static func addCity(
        to cities: inout [TrackedCity],
        name: String,
        zoneID: String,
        lat: Double?,
        lon: Double?,
        region: String? = nil,
        population: Int? = nil,
        existingCities: [TrackedCity] = [],
        dataset: WorldDataset = .shared
    ) -> TrackedCity? {
        let baseKey = TrackedCity.canonicalKey(name: name, zoneID: zoneID)
        let allCities = cities + existingCities
        if allCities.contains(where: { $0.factsKey == baseKey }) {
            return nil
        }

        var finalName = name
        if let region, !region.isEmpty,
           allCities.contains(where: { $0.name.lowercased() == name.lowercased() }) {
            finalName = "\(name) (\(region))"
        }
        let finalKey = TrackedCity.canonicalKey(name: finalName, zoneID: zoneID)
        if allCities.contains(where: { $0.factsKey == finalKey }) {
            return nil
        }

        let city = resolvedCity(
            name: finalName,
            lookupName: name,
            zoneID: zoneID,
            lat: lat,
            lon: lon,
            region: region,
            population: population,
            dataset: dataset
        )
        cities.append(city)
        return city
    }

    public static func isSamePlace(_ a: TrackedCity, _ b: TrackedCity, thresholdKm: Double = 35.0) -> Bool {
        if a.factsKey == b.factsKey { return true }
        guard a.zoneID.lowercased() == b.zoneID.lowercased(),
              let aLat = a.lat, let aLon = a.lon,
              let bLat = b.lat, let bLon = b.lon else {
            return false
        }
        return SolarMath.distanceKm(from: GeoPoint(lat: aLat, lon: aLon), to: GeoPoint(lat: bLat, lon: bLon)) <= thresholdKm
    }

    public static func displayItems(
        currentLocation: TrackedCity?,
        homeCity: TrackedCity,
        trackedCities: [TrackedCity]
    ) -> [DisplayCityItem] {
        guard let currentLocation else {
            var items: [DisplayCityItem] = []
            items.reserveCapacity(trackedCities.count + 1)
            items.append(DisplayCityItem(city: homeCity, isCurrentLocation: false, isHome: true))
            for city in trackedCities where city.factsKey != homeCity.factsKey {
                items.append(DisplayCityItem(city: city, isCurrentLocation: false, isHome: false))
            }
            return items
        }

        let atHome = isSamePlace(currentLocation, homeCity)
        let activeCurrent = atHome ? homeCity : currentLocation
        var items: [DisplayCityItem] = []
        items.reserveCapacity(trackedCities.count + (atHome ? 1 : 2))
        if atHome {
            // Use homeCity so reduced-accuracy jitter around home never flickers to a suburb and keeps homeCity.pinnedInMenuBar.
            items.append(DisplayCityItem(city: homeCity, isCurrentLocation: true, isHome: true))
        } else {
            items.append(DisplayCityItem(city: currentLocation, isCurrentLocation: true, isHome: false))
            items.append(DisplayCityItem(city: homeCity, isCurrentLocation: false, isHome: true))
        }
        for city in trackedCities {
            if city.factsKey == activeCurrent.factsKey || city.factsKey == homeCity.factsKey { continue }
            items.append(DisplayCityItem(city: city, isCurrentLocation: false, isHome: false))
        }
        return items
    }

    @discardableResult
    public static func removeCity(from cities: inout [TrackedCity], id: UUID) -> Bool {
        guard let idx = cities.firstIndex(where: { $0.id == id }) else {
            return false
        }
        cities.remove(at: idx)
        return true
    }

    @discardableResult
    public static func moveCity(in cities: inout [TrackedCity], fromID: UUID, toID: UUID) -> Bool {
        guard fromID != toID,
              let fromIndex = cities.firstIndex(where: { $0.id == fromID }),
              let toIndex = cities.firstIndex(where: { $0.id == toID }) else {
            return false
        }
        let item = cities.remove(at: fromIndex)
        cities.insert(item, at: toIndex)
        return true
    }

    @discardableResult
    public static func migrateHomePin(
        homeCity: inout TrackedCity,
        cities: inout [TrackedCity]
    ) -> Bool {
        guard !homeCity.pinnedInMenuBar,
              cities.contains(where: { $0.pinnedInMenuBar && isSamePlace($0, homeCity) }) else {
            return false
        }
        homeCity.pinnedInMenuBar = true
        for idx in cities.indices where isSamePlace(cities[idx], homeCity) {
            cities[idx].pinnedInMenuBar = false
        }
        return true
    }

    /// Toggles menu-bar pinning across homeCity and tracked cities while enforcing
    /// at most `maxPinned` pinned items (evicting oldest in order: homeCity, then cities).
    public static func togglePinned(
        targetID: UUID,
        homeCity: inout TrackedCity,
        cities: inout [TrackedCity],
        maxPinned: Int = 2
    ) {
        let homeKey = homeCity.factsKey
        for idx in cities.indices where cities[idx].factsKey == homeKey {
            cities[idx].pinnedInMenuBar = false
        }

        enum Slot {
            case home
            case city(Int)
        }

        let target: Slot
        if targetID == homeCity.id {
            target = .home
        } else if let idx = cities.firstIndex(where: { $0.id == targetID && $0.factsKey != homeKey }) {
            target = .city(idx)
        } else {
            return
        }

        func isPinned(_ slot: Slot) -> Bool {
            switch slot {
            case .home: return homeCity.pinnedInMenuBar
            case .city(let idx): return cities[idx].pinnedInMenuBar
            }
        }

        func setPinned(_ slot: Slot, _ value: Bool) {
            switch slot {
            case .home: homeCity.pinnedInMenuBar = value
            case .city(let idx): cities[idx].pinnedInMenuBar = value
            }
        }

        if isPinned(target) {
            setPinned(target, false)
            return
        }

        guard maxPinned > 0 else { return }

        var pinned: [Slot] = []
        if homeCity.pinnedInMenuBar {
            pinned.append(.home)
        }
        for i in cities.indices where cities[i].pinnedInMenuBar {
            pinned.append(.city(i))
        }

        let evictCount = max(0, pinned.count - (maxPinned - 1))
        for i in 0..<evictCount {
            setPinned(pinned[i], false)
        }
        setPinned(target, true)
    }
}

public enum MenuBarMode: String, Codable, CaseIterable, Sendable {
    case globeOnly
    case clockAndGlobe
}

public enum OffsetMode: String, Codable, CaseIterable, Sendable {
    case home
    case utc
}

public enum TempUnit: String, Codable, CaseIterable, Sendable {
    case fahrenheit = "F"
    case celsius = "C"

    public static var systemDefault: TempUnit {
        Locale.current.measurementSystem == .us ? .fahrenheit : .celsius
    }
}

public enum DayPhase: Equatable, Sendable {
    case day
    case twilight
    case night
}

public enum WeatherKind: String, Equatable, Sendable {
    case sunny
    case partly
    case cloudy
    case rain
    case snow

    public var symbolName: String {
        switch self {
        case .sunny: return "sun.max.fill"
        case .partly: return "cloud.sun.fill"
        case .cloudy: return "cloud.fill"
        case .rain: return "cloud.rain.fill"
        case .snow: return "cloud.snow.fill"
        }
    }

    public static func from(wmoCode: Int?) -> WeatherKind? {
        guard let c = wmoCode else { return nil }
        if c <= 1 { return .sunny }
        if c == 2 { return .partly }
        if c == 3 || c == 45 || c == 48 { return .cloudy }
        if (71...77).contains(c) || c == 85 || c == 86 { return .snow }
        if (51...67).contains(c) || (80...82).contains(c) || (95...99).contains(c) { return .rain }
        return nil
    }
}

public struct HourlyWeatherPoint: Equatable, Sendable {
    public let unixTime: Int64
    public let celsius: Double
    public let weatherCode: Int?

    public init(unixTime: Int64, celsius: Double, weatherCode: Int?) {
        self.unixTime = unixTime
        self.celsius = celsius
        self.weatherCode = weatherCode
    }
}

public struct WeatherSnapshot: Equatable, Sendable {
    public let celsius: Double
    public let weatherCode: Int?
    public let isForecast: Bool

    public init(celsius: Double, weatherCode: Int?, isForecast: Bool) {
        self.celsius = celsius
        self.weatherCode = weatherCode
        self.isForecast = isForecast
    }

    public var kind: WeatherKind? { WeatherKind.from(wmoCode: weatherCode) }
}

public struct WeatherReading: Equatable, Sendable {
    public let celsius: Double
    public let weatherCode: Int?
    public let fetchedAt: Date
    public let lat: Double
    public let lon: Double
    public let hourly: [HourlyWeatherPoint]

    public static let ttl: TimeInterval = 20 * 60

    public init(
        celsius: Double,
        weatherCode: Int?,
        fetchedAt: Date,
        lat: Double,
        lon: Double,
        hourly: [HourlyWeatherPoint] = []
    ) {
        self.celsius = celsius
        self.weatherCode = weatherCode
        self.fetchedAt = fetchedAt
        self.lat = lat
        self.lon = lon
        self.hourly = hourly
    }

    public var kind: WeatherKind? { WeatherKind.from(wmoCode: weatherCode) }

    public func isStale(now: Date, coords: GeoPoint?) -> Bool {
        if now.timeIntervalSince(fetchedAt) >= Self.ttl { return true }
        if let coords, abs(coords.lat - lat) > 0.1 || abs(coords.lon - lon) > 0.1 { return true }
        return false
    }

    /// Returns the live current reading when not scrubbed, or an O(log n) interpolated hourly
    /// forecast/past reading when scrubbed within the fetched hourly window (nil if out of range).
    public func snapshot(at date: Date, isScrubbed: Bool) -> WeatherSnapshot? {
        guard isScrubbed else {
            return WeatherSnapshot(celsius: celsius, weatherCode: weatherCode, isForecast: false)
        }
        guard let first = hourly.first, let last = hourly.last else { return nil }
        let target = date.timeIntervalSince1970
        guard target >= Double(first.unixTime) - 1800.0 && target <= Double(last.unixTime) + 1800.0 else {
            return nil
        }

        // Binary search for the first point with unixTime >= target
        var lo = 0
        var hi = hourly.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if Double(hourly[mid].unixTime) < target {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        if lo == 0 {
            return WeatherSnapshot(celsius: first.celsius, weatherCode: first.weatherCode, isForecast: true)
        }
        let p0 = hourly[lo - 1]
        let p1 = hourly[lo]
        let span = Double(p1.unixTime - p0.unixTime)
        guard span > 0 else {
            return WeatherSnapshot(celsius: p1.celsius, weatherCode: p1.weatherCode, isForecast: true)
        }
        let t = max(0.0, min(1.0, (target - Double(p0.unixTime)) / span))
        let interp = ((p0.celsius + (p1.celsius - p0.celsius) * t) * 10.0).rounded() / 10.0
        let code = t >= 0.5 ? p1.weatherCode : p0.weatherCode
        return WeatherSnapshot(celsius: interp, weatherCode: code, isForecast: true)
    }
}

public enum ClockMath {
    public static let dayMinutes: Double = 1440.0

    public static func offsetMinutes(at date: Date, timeZone: TimeZone) -> Int {
        timeZone.secondsFromGMT(for: date) / 60
    }

    public static func localCalendar(for timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    public static func minuteOfDay(at date: Date, timeZone: TimeZone) -> Double {
        let cal = localCalendar(for: timeZone)
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        let h = Double(comps.hour ?? 0)
        let m = Double(comps.minute ?? 0)
        let s = Double(comps.second ?? 0)
        return h * 60.0 + m + s / 60.0
    }

    public static func dayProgress(at date: Date, timeZone: TimeZone) -> Double {
        minuteOfDay(at: date, timeZone: timeZone) / dayMinutes
    }

    public static func formatTime(at date: Date, timeZone: TimeZone, hour24: Bool) -> (digits: String, meridiem: String) {
        let cal = localCalendar(for: timeZone)
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let mm = String(format: "%02d", minute)
        if hour24 {
            return (String(format: "%02d:%@", hour, mm), "")
        }
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        let mer = hour < 12 ? "AM" : "PM"
        return ("\(h12):\(mm)", mer)
    }

    public static func formatClockString(at date: Date, timeZone: TimeZone, hour24: Bool) -> String {
        let t = formatTime(at: date, timeZone: timeZone, hour24: hour24)
        return t.meridiem.isEmpty ? t.digits : "\(t.digits) \(t.meridiem)"
    }

    public static func formatMenuBarClock(
        at date: Date,
        timeZone: TimeZone = .autoupdatingCurrent,
        hour24: Bool
    ) -> String {
        let cal = localCalendar(for: timeZone)
        let comps = cal.dateComponents([.weekday, .month, .day, .hour, .minute], from: date)
        let wd = shortWeekdays[max(0, min(6, (comps.weekday ?? 1) - 1))]
        let mo = shortMonths[max(0, min(11, (comps.month ?? 1) - 1))]
        let day = comps.day ?? 1
        let clock = formatClockString(at: date, timeZone: timeZone, hour24: hour24)
        return "\(wd) \(mo) \(day)  \(clock)"
    }

    public static func formatDateLabel(at date: Date, timeZone: TimeZone) -> String {
        let cal = localCalendar(for: timeZone)
        let comps = cal.dateComponents([.weekday, .month, .day], from: date)
        let wd = shortWeekdays[max(0, min(6, (comps.weekday ?? 1) - 1))]
        let mo = shortMonths[max(0, min(11, (comps.month ?? 1) - 1))]
        return "\(wd), \(mo) \(comps.day ?? 1)"
    }

    private static let shortWeekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let shortMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// Returns "Tomorrow", "Yesterday", or "" relative to `referenceZone`.
    public static func dayDiffLabel(at date: Date, zone: TimeZone, referenceZone: TimeZone) -> String {
        let calCity = localCalendar(for: zone)
        let calRef = localCalendar(for: referenceZone)
        let cCity = calCity.dateComponents([.year, .month, .day], from: date)
        let cRef = calRef.dateComponents([.year, .month, .day], from: date)
        guard let y1 = cCity.year, let m1 = cCity.month, let d1 = cCity.day,
              let y2 = cRef.year, let m2 = cRef.month, let d2 = cRef.day else {
            return ""
        }
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let dt1 = utcCal.date(from: DateComponents(year: y1, month: m1, day: d1)),
              let dt2 = utcCal.date(from: DateComponents(year: y2, month: m2, day: d2)) else {
            return ""
        }
        let days = utcCal.dateComponents([.day], from: dt2, to: dt1).day ?? 0
        if days == 1 { return "Tomorrow" }
        if days == -1 { return "Yesterday" }
        if days > 1 { return "+\(days)d" }
        if days < -1 { return "\(days)d" }
        return ""
    }

    public static func relativeOffsetLabel(offsetMinutes: Int, referenceOffsetMinutes: Int, isCurrent: Bool = false) -> String {
        let diff = offsetMinutes - referenceOffsetMinutes
        if diff == 0 { return isCurrent ? "Here" : "Same" }
        return formatSignedHoursMinutes(diff)
    }

    public static func utcOffsetLabel(offsetMinutes: Int) -> String {
        if offsetMinutes == 0 { return "UTC" }
        let sign = offsetMinutes > 0 ? "+" : "-"
        let absM = abs(offsetMinutes)
        let h = absM / 60
        let m = absM % 60
        if m == 0 { return "UTC\(sign)\(h)" }
        return String(format: "UTC%@%d:%02d", sign, h, m)
    }

    public static func formatSignedHoursMinutes(_ minutes: Int) -> String {
        let sign = minutes > 0 ? "+" : "-"
        let absM = abs(minutes)
        let h = absM / 60
        let m = absM % 60
        if h > 0 && m > 0 { return "\(sign)\(h)h \(m)m" }
        if h > 0 { return "\(sign)\(h)h" }
        return "\(sign)\(m)m"
    }

    public static func formatMinuteOfDay(_ minute: Double, hour24: Bool) -> String {
        var m = Int(minute.rounded()) % 1440
        if m < 0 { m += 1440 }
        let hour = m / 60
        let min = m % 60
        let mm = String(format: "%02d", min)
        if hour24 { return String(format: "%02d:%@", hour, mm) }
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        return "\(h12):\(mm) \(hour < 12 ? "AM" : "PM")"
    }

    /// Maps a 0...1 position along a city's 24h daylight strip monotonically onto that city's
    /// currently displayed day (`00:00` left edge to `23:59` right edge) without wrapping backwards by 24h.
    public static func scrubDeltaMinutes(
        targetFraction: Double,
        cityDisplayedMinutes: Double,
        currentScrubMinutes: Double = 0
    ) -> Double {
        let clamped = max(0.0, min(1.0, targetFraction)) * (dayMinutes - 1.0)
        let dayStartScrub = currentScrubMinutes - cityDisplayedMinutes
        let next = dayStartScrub + clamped
        return abs(next) < 1.0 ? 0.0 : next
    }

    public static func formatScrubDelta(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        if m == 0 { return "" }
        let sign = m > 0 ? "+" : "-"
        let a = abs(m)
        let d = a / 1440
        let h = (a % 1440) / 60
        let rem = a % 60
        var parts: [String] = []
        if d > 0 { parts.append("\(d)d") }
        if h > 0 { parts.append("\(h)h") }
        if rem > 0 { parts.append("\(rem)m") }
        return sign + parts.joined(separator: " ")
    }

    public static func formatTemperature(celsius: Double, unit: TempUnit) -> String {
        switch unit {
        case .celsius:
            return "\(Int(celsius.rounded()))°C"
        case .fahrenheit:
            return "\(Int((celsius * 9.0 / 5.0 + 32.0).rounded()))°F"
        }
    }

    public static func dayPhase(at date: Date, lat: Double?, lon: Double?, timeZone: TimeZone) -> DayPhase {
        if let lat, let lon {
            let sub = SolarMath.subsolarPoint(at: date)
            let elev = SolarMath.solarElevation(lat: lat, lon: lon, subsolar: sub)
            if elev > 4.0 { return .day }
            if elev > -6.0 { return .twilight }
            return .night
        }
        let hour = minuteOfDay(at: date, timeZone: timeZone) / 60.0
        if hour >= 7.0 && hour < 19.0 { return .day }
        if (hour >= 5.5 && hour < 7.0) || (hour >= 19.0 && hour < 21.0) { return .twilight }
        return .night
    }

    public static func systemUses24Hour() -> Bool {
        let fmt = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: Locale.current) ?? ""
        return !fmt.contains("a")
    }

    /// Returns a compact warning badge when a timezone shifts DST within `withinDays` (e.g. "DST +1h in 3d").
    public static func upcomingDSTNotice(for timeZone: TimeZone, at date: Date, withinDays: Int = 7) -> String? {
        guard let next = timeZone.nextDaylightSavingTimeTransition(after: date) else { return nil }
        let delta = next.timeIntervalSince(date)
        guard delta > 0, delta <= Double(withinDays) * 86_400.0 else { return nil }

        let beforeOff = timeZone.secondsFromGMT(for: next.addingTimeInterval(-60))
        let afterOff = timeZone.secondsFromGMT(for: next.addingTimeInterval(60))
        let shiftMin = (afterOff - beforeOff) / 60
        guard shiftMin != 0 else { return nil }

        let shiftStr = formatSignedHoursMinutes(shiftMin)
        if delta < 86_400.0 {
            return "DST \(shiftStr) <24h"
        }
        let days = max(1, Int((delta / 86_400.0).rounded()))
        if days == 1 {
            return "DST \(shiftStr) tomorrow"
        }
        return "DST \(shiftStr) in \(days)d"
    }

    /// Compact city clock string for pinned menu bar clocks (e.g. "Knysna 9:15 PM" or "NYC 2:15 PM").
    public static func compactMenuBarLabel(cityName: String, at date: Date, timeZone: TimeZone, hour24: Bool) -> String {
        let short = cityName.count <= 10 ? cityName : String(cityName.prefix(9)) + "…"
        let clock = formatClockString(at: date, timeZone: timeZone, hour24: hour24)
        return "\(short) \(clock)"
    }

    /// Returns the true DST-aware IANA timezone abbreviation (e.g. PST/PDT, GMT/BST, CET/CEST, SAST, JST, NZDT)
    /// directly from macOS's TZif zoneinfo binary, avoiding Foundation's en_US `GMT+X` collapse.
    public static func timeZoneAbbreviation(for zoneID: String, at date: Date) -> String {
        if let raw = TZifLookup.shared.abbreviation(for: zoneID, at: date) {
            let isNumeric = raw.hasPrefix("+") || raw.hasPrefix("-")
            if !isNumeric { return raw }
            if let friendly = numericAbbreviationFallback[zoneID] { return friendly }
            return raw
        }
        let tz = TimeZone(identifier: zoneID) ?? .autoupdatingCurrent
        return tz.abbreviation(for: date) ?? ""
    }

    private static let numericAbbreviationFallback: [String: String] = [
        "Asia/Dubai": "GST",
        "Asia/Singapore": "SGT",
        "Asia/Bangkok": "ICT",
        "Asia/Jakarta": "WIB",
        "Asia/Kuala_Lumpur": "MYT",
        "Asia/Manila": "PHT",
        "Asia/Taipei": "CST",
        "Asia/Ho_Chi_Minh": "ICT",
        "America/Sao_Paulo": "BRT",
        "America/Argentina/Buenos_Aires": "ART",
        "America/Bogota": "COT",
        "America/Lima": "PET",
        "America/Santiago": "CLT",
        "Europe/Istanbul": "TRT",
        "Europe/Moscow": "MSK"
    ]
}

/// Minimal, thread-safe RFC 8536 TZif reader for exact IANA timezone abbreviations on macOS.
private final class TZifLookup: @unchecked Sendable {
    static let shared = TZifLookup()

    private struct ZoneTable {
        let transitions: [Int64]
        let typeIndices: [UInt8]
        let abbrs: [String]
    }

    private let lock = NSLock()
    private var cache: [String: ZoneTable?] = [:]

    func abbreviation(for zoneID: String, at date: Date) -> String? {
        guard !zoneID.isEmpty, !zoneID.contains("..") else { return nil }
        let table: ZoneTable? = lock.withLock {
            if let existing = cache[zoneID] { return existing }
            let parsed = Self.loadZoneTable(zoneID: zoneID)
            cache[zoneID] = parsed
            return parsed
        }
        guard let table, !table.abbrs.isEmpty else { return nil }
        let epoch = Int64(floor(date.timeIntervalSince1970))

        // Binary search for the last transition <= epoch
        var lo = 0
        var hi = table.transitions.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if table.transitions[mid] <= epoch { lo = mid + 1 } else { hi = mid }
        }
        let typeIdx: Int
        if lo > 0 {
            typeIdx = Int(table.typeIndices[lo - 1])
        } else {
            typeIdx = 0
        }
        guard table.abbrs.indices.contains(typeIdx) else { return table.abbrs.first }
        return table.abbrs[typeIdx]
    }

    private static func loadZoneTable(zoneID: String) -> ZoneTable? {
        let roots = ["/var/db/timezone/zoneinfo/", "/usr/share/zoneinfo/"]
        var fileData: Data?
        for root in roots {
            if let d = try? Data(contentsOf: URL(fileURLWithPath: root + zoneID)) {
                fileData = d
                break
            }
        }
        guard let data = fileData, data.count >= 44 else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x54, bytes[1] == 0x5A, bytes[2] == 0x69, bytes[3] == 0x66 else { return nil } // "TZif"

        func readU32(_ off: Int) -> Int {
            Int(bytes[off]) << 24 | Int(bytes[off + 1]) << 16 | Int(bytes[off + 2]) << 8 | Int(bytes[off + 3])
        }
        func readI64(_ off: Int) -> Int64 {
            var v: UInt64 = 0
            for i in 0..<8 { v = (v << 8) | UInt64(bytes[off + i]) }
            return Int64(bitPattern: v)
        }

        let version = bytes[4]
        var offset = 0
        var is64 = false
        if version == 0x32 || version == 0x33 { // '2' or '3': skip v1 block to reach 64-bit v2 header
            let isut1 = readU32(20)
            let isstd1 = readU32(24)
            let leap1 = readU32(28)
            let time1 = readU32(32)
            let type1 = readU32(36)
            let char1 = readU32(40)
            let v2Start = 44 + time1 * 4 + time1 + type1 * 6 + char1 + leap1 * 8 + isstd1 + isut1
            if v2Start + 44 <= bytes.count,
               bytes[v2Start] == 0x54, bytes[v2Start + 1] == 0x5A, bytes[v2Start + 2] == 0x69, bytes[v2Start + 3] == 0x66 {
                offset = v2Start
                is64 = true
            }
        }

        let timecnt = readU32(offset + 32)
        let typecnt = readU32(offset + 36)
        let charcnt = readU32(offset + 40)
        let timeSize = is64 ? 8 : 4
        let timesStart = offset + 44
        let idxStart = timesStart + timecnt * timeSize
        let ttStart = idxStart + timecnt
        let charStart = ttStart + typecnt * 6
        guard charStart + charcnt <= bytes.count, typecnt > 0 else { return nil }

        var transitions: [Int64] = []
        transitions.reserveCapacity(timecnt)
        for i in 0..<timecnt {
            let off = timesStart + i * timeSize
            if is64 {
                transitions.append(readI64(off))
            } else {
                transitions.append(Int64(Int32(bitPattern: UInt32(truncatingIfNeeded: readU32(off)))))
            }
        }

        let typeIndices = Array(bytes[idxStart..<(idxStart + timecnt)])
        var abbrs: [String] = []
        abbrs.reserveCapacity(typecnt)
        for i in 0..<typecnt {
            let abbrIdx = Int(bytes[ttStart + i * 6 + 5])
            var p = charStart + abbrIdx
            var chars: [UInt8] = []
            while p < charStart + charcnt && bytes[p] != 0 {
                chars.append(bytes[p])
                p += 1
            }
            abbrs.append(String(bytes: chars, encoding: .ascii) ?? "")
        }

        return ZoneTable(transitions: transitions, typeIndices: typeIndices, abbrs: abbrs)
    }
}
