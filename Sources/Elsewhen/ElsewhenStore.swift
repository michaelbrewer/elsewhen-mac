import AppKit
import Combine
import ElsewhenCore
import Foundation
import SwiftUI

@MainActor
final class ElsewhenStore: ObservableObject {
    private enum Keys {
        static let cities = "elsewhen.cities.v1"
        static let home = "elsewhen.home.v1"
        static let menuBarMode = "elsewhen.menuBarMode.v1"
        static let hour24 = "elsewhen.hour24.v1"
        static let offsetMode = "elsewhen.offsetMode.v1"
        static let tempUnit = "elsewhen.tempUnit.v1"
        static let showWeather = "elsewhen.showWeather.v1"
        static let showInterestingFacts = "elsewhen.showInterestingFacts.v1"
        static let factsCache = "elsewhen.cityFactsCache.v1"
    }

    let dataset = WorldDataset.shared
    private let persist: Bool

    @Published var cities: [TrackedCity] {
        didSet {
            rebuildPriorityGlobeCities()
            if persist { saveCities() }
        }
    }
    @Published var homeCity: TrackedCity {
        didSet {
            rebuildPriorityGlobeCities()
            if persist { saveHome() }
        }
    }
    @Published var menuBarMode: MenuBarMode {
        didSet { if persist { UserDefaults.standard.set(menuBarMode.rawValue, forKey: Keys.menuBarMode) } }
    }
    @Published var hour24: Bool {
        didSet { if persist { UserDefaults.standard.set(hour24, forKey: Keys.hour24) } }
    }
    @Published var offsetMode: OffsetMode {
        didSet { if persist { UserDefaults.standard.set(offsetMode.rawValue, forKey: Keys.offsetMode) } }
    }
    @Published var tempUnit: TempUnit {
        didSet { if persist { UserDefaults.standard.set(tempUnit.rawValue, forKey: Keys.tempUnit) } }
    }
    @Published var showWeather: Bool {
        didSet {
            if persist { UserDefaults.standard.set(showWeather, forKey: Keys.showWeather) }
            if showWeather {
                if persist { refreshWeatherAndCoordinates() }
            } else {
                weatherTask?.cancel()
            }
        }
    }
    @Published var showInterestingFacts: Bool {
        didSet {
            if persist { UserDefaults.standard.set(showInterestingFacts, forKey: Keys.showInterestingFacts) }
            if !showInterestingFacts {
                closeInspector()
            }
        }
    }
    @Published var showingSettings: Bool = false

    @Published var now: Date = Date()
    @Published var scrubMinutes: Double = 0
    @Published var globeMode: Bool = false
    @Published var slowMotionTransition: Bool = false
    @Published var focusCityID: UUID? = nil
    @Published var weather: [String: WeatherReading] = [:]
    @Published var sessionCities: [WorldCity] = [] {
        didSet { rebuildPriorityGlobeCities() }
    }
    @Published var isPopoverOpen: Bool = false

    // Cached small priority list (~5-10 home/tracked/session cities) so 60fps globe frames never copy 33k cities.
    private(set) var priorityGlobeCities: [WorldCity] = []
    private(set) var priorityCityKeySet: Set<String> = []
    var selectedGlobeCity: WorldCity? = nil

    // Slide-up City Inspector Sheet state & cached Wikipedia facts
    @Published var inspectedCity: InspectedCity? = nil
    @Published var inspectedFactIndex: Int = 0
    @Published var isLoadingFact: Bool = false
    @Published var remoteFactsCache: [String: CityFactPayload] = [:]
    private var factTask: Task<Void, Never>?

    // Shared UI search & globe command state (driven by clicks and hotkeys)
    @Published var addingCity: Bool = false
    @Published var choosingHome: Bool = false
    @Published var jumpSearchActive: Bool = false
    @Published var globeZoomCommand: (factor: Double, reset: Bool, id: Int)? = nil
    private var zoomCommandCounter: Int = 0

    // Shared debounced geocoding state
    @Published var geocodedPlaces: [GeocodedPlace] = []
    @Published var isGeocoding: Bool = false
    private var geocodeTask: Task<Void, Never>?
    private var lastGeocodeQuery: String = ""
    private var geocodeCache: [String: [GeocodedPlace]] = [:]

    private var minuteTimer: Timer?
    private var systemObservers: [NSObjectProtocol] = []
    private var weatherTask: Task<Void, Never>?
    private var geocodeBackfillInFlight = Set<String>()

    init(persist: Bool = true) {
        self.persist = persist
        let defaults = UserDefaults.standard
        let dataset = WorldDataset.shared

        if persist,
           let data = defaults.data(forKey: Keys.cities),
           let decoded = try? JSONDecoder().decode([TrackedCity].self, from: data),
           !decoded.isEmpty {
            self.cities = decoded
        } else {
            self.cities = dataset.seedCities()
        }

        if persist,
           let data = defaults.data(forKey: Keys.home),
           let decoded = try? JSONDecoder().decode(TrackedCity.self, from: data) {
            self.homeCity = decoded
        } else {
            self.homeCity = dataset.defaultHomeCity()
        }

        if persist,
           let raw = defaults.string(forKey: Keys.menuBarMode),
           let mode = MenuBarMode(rawValue: raw) {
            self.menuBarMode = mode
        } else {
            self.menuBarMode = .globeOnly
        }

        if persist, defaults.object(forKey: Keys.hour24) != nil {
            self.hour24 = defaults.bool(forKey: Keys.hour24)
        } else {
            self.hour24 = ClockMath.systemUses24Hour()
        }

        if persist,
           let raw = defaults.string(forKey: Keys.offsetMode),
           let mode = OffsetMode(rawValue: raw) {
            self.offsetMode = mode
        } else {
            self.offsetMode = .home
        }

        if persist,
           let raw = defaults.string(forKey: Keys.tempUnit),
           let unit = TempUnit(rawValue: raw) {
            self.tempUnit = unit
        } else {
            self.tempUnit = TempUnit.systemDefault
        }

        if persist, defaults.object(forKey: Keys.showWeather) != nil {
            self.showWeather = defaults.bool(forKey: Keys.showWeather)
        } else {
            self.showWeather = true
        }

        if persist, defaults.object(forKey: Keys.showInterestingFacts) != nil {
            self.showInterestingFacts = defaults.bool(forKey: Keys.showInterestingFacts)
        } else {
            self.showInterestingFacts = true
        }

        if persist,
           let data = defaults.data(forKey: Keys.factsCache),
           let decoded = try? JSONDecoder().decode([String: CityFactPayload].self, from: data) {
            let now = Date()
            self.remoteFactsCache = decoded.filter { !$0.value.isExpired(now: now) }
        }

        rebuildPriorityGlobeCities()

        if persist {
            scheduleNextMinuteTick()
            observeSystemClockEvents()
            refreshWeatherAndCoordinates()
        }
    }

    deinit {
        minuteTimer?.invalidate()
        for obs in systemObservers {
            NotificationCenter.default.removeObserver(obs)
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    var effectiveNow: Date {
        scrubMinutes == 0 ? now : now.addingTimeInterval(scrubMinutes * 60.0)
    }

    var homeOffsetMinutes: Int {
        ClockMath.offsetMinutes(at: effectiveNow, timeZone: homeCity.timeZone)
    }

    var moonPhaseInfo: MoonPhaseInfo {
        SolarMath.moonPhaseInfo(at: effectiveNow)
    }

    var pinnedCities: [TrackedCity] {
        Array(cities.filter(\.pinnedInMenuBar).prefix(2))
    }

    var focusCity: TrackedCity? {
        guard let id = focusCityID else { return nil }
        return cities.first { $0.id == id }
    }

    var heroTargetCity: TrackedCity {
        focusCity ?? homeCity
    }

    var heroCaption: String {
        let timeStr = ClockMath.formatClockString(at: effectiveNow, timeZone: homeCity.timeZone, hour24: hour24)
        let base = "It's \(timeStr) here in \(homeCity.name)"
        let delta = ClockMath.formatScrubDelta(scrubMinutes)
        return delta.isEmpty ? base : "\(base)  \(delta)"
    }

    var homeKey: String {
        homeCity.factsKey
    }

    var trackedKeySet: Set<String> {
        Set(cities.map(\.factsKey))
    }

    var isSearchActive: Bool {
        addingCity || choosingHome || jumpSearchActive
    }

    func timeZoneAbbreviation(forZoneID zoneID: String) -> String {
        let abbr = ClockMath.timeZoneAbbreviation(for: zoneID, at: effectiveNow)
        // Avoid redundant "+04 UTC+4" when a numeric-only TZif code has no lettered fallback.
        if offsetMode == .utc && (abbr.hasPrefix("+") || abbr.hasPrefix("-")) { return "" }
        return abbr
    }

    func offsetLabel(forZoneID zoneID: String, isHome: Bool) -> String {
        let tz = TimeZone(identifier: zoneID) ?? .autoupdatingCurrent
        let off = ClockMath.offsetMinutes(at: effectiveNow, timeZone: tz)
        switch offsetMode {
        case .home:
            return ClockMath.relativeOffsetLabel(
                offsetMinutes: off,
                homeOffsetMinutes: homeOffsetMinutes,
                isHome: isHome
            )
        case .utc:
            return ClockMath.utcOffsetLabel(offsetMinutes: off)
        }
    }

    /// Rebuilds only the tiny priority city list (home + tracked + session jumps) on mutation,
    /// keeping 60fps globe drawing O(1) with respect to the 33,840-city dataset.
    private func rebuildPriorityGlobeCities() {
        var result: [WorldCity] = []
        var seen = Set<String>()

        func append(_ c: WorldCity) {
            guard seen.insert(c.id).inserted else { return }
            result.append(c)
        }

        if let lat = homeCity.lat, let lon = homeCity.lon {
            let exact = dataset.exactCity(named: homeCity.name, zoneID: homeCity.zoneID)
            append(WorldCity(
                name: homeCity.name,
                zoneID: homeCity.zoneID,
                lat: lat,
                lon: lon,
                rank: 0,
                country: exact?.country ?? homeCity.region ?? "",
                population: homeCity.population ?? exact?.population ?? 0
            ))
        }
        for c in cities {
            let exact = dataset.exactCity(named: c.name, zoneID: c.zoneID)
            if let lat = c.lat, let lon = c.lon {
                append(WorldCity(
                    name: c.name,
                    zoneID: c.zoneID,
                    lat: lat,
                    lon: lon,
                    rank: 0,
                    country: exact?.country ?? c.region ?? "",
                    population: c.population ?? exact?.population ?? 0
                ))
            } else if let match = exact ?? dataset.city(forZoneID: c.zoneID) {
                append(WorldCity(
                    name: c.name,
                    zoneID: c.zoneID,
                    lat: match.lat,
                    lon: match.lon,
                    rank: 0,
                    country: exact?.country ?? c.region ?? "",
                    population: c.population ?? exact?.population ?? 0
                ))
            }
        }
        for c in sessionCities {
            append(c)
        }
        priorityGlobeCities = result
        priorityCityKeySet = seen
    }

    // MARK: - City Inspector & Facts

    func inspect(tracked city: TrackedCity) {
        let exact = dataset.exactCity(named: city.name, zoneID: city.zoneID)
        let target = InspectedCity(
            name: city.name,
            zoneID: city.zoneID,
            lat: city.lat ?? exact?.lat,
            lon: city.lon ?? exact?.lon,
            country: exact?.country ?? city.region ?? "",
            population: city.population ?? exact?.population ?? 0
        )
        openInspector(for: target)
    }

    func inspect(worldCity city: WorldCity) {
        let target = InspectedCity(
            name: city.name,
            zoneID: city.zoneID,
            lat: city.lat,
            lon: city.lon,
            country: city.country,
            population: city.population
        )
        openInspector(for: target)
    }

    func openInspector(for target: InspectedCity) {
        guard showInterestingFacts else { return }
        addingCity = false
        choosingHome = false
        jumpSearchActive = false
        clearPlaceSearch()
        factTask?.cancel()
        inspectedFactIndex = 0

        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            withAnimation(.easeOut(duration: 0.22)) {
                inspectedCity = target
            }
        } else {
            inspectedCity = target
        }

        // Fast path: curated offline facts or fresh Wikipedia cache hit
        if factPayload(for: target) != nil {
            isLoadingFact = false
            return
        }

        guard persist else {
            isLoadingFact = false
            return
        }

        isLoadingFact = true
        let key = target.id
        factTask = Task { [weak self] in
            let fetched = await CityFactsClient.fetchWikipediaFact(city: target.name, country: target.country)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let fetched {
                    self.remoteFactsCache[key] = fetched
                    self.pruneAndSaveFactsCache()
                }
                if self.inspectedCity?.id == key {
                    self.isLoadingFact = false
                }
            }
        }
    }

    func closeInspector() {
        factTask?.cancel()
        isLoadingFact = false
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            withAnimation(.easeOut(duration: 0.18)) {
                inspectedCity = nil
            }
        } else {
            inspectedCity = nil
        }
    }

    func nextInspectedFact() {
        inspectedFactIndex += 1
    }

    func factPayload(for city: InspectedCity) -> CityFactPayload? {
        if let curated = CityFactsStore.shared.curatedFacts(name: city.name, zoneID: city.zoneID) {
            return CityFactPayload(facts: curated, sourceLabel: "Curated")
        }
        if let cached = remoteFactsCache[city.id], !cached.isExpired() {
            return cached
        }
        return nil
    }

    private func pruneAndSaveFactsCache() {
        guard persist else { return }
        remoteFactsCache = CityFactPayload.pruneCache(remoteFactsCache, maxEntries: 200)
        if let data = try? JSONEncoder().encode(remoteFactsCache) {
            UserDefaults.standard.set(data, forKey: Keys.factsCache)
        }
    }

    // MARK: - Popover lifecycle & minute-aligned timer

    func openSettings() {
        addingCity = false
        choosingHome = false
        jumpSearchActive = false
        closeInspector()
        clearPlaceSearch()
        withAnimation(.easeOut(duration: 0.16)) {
            showingSettings = true
        }
    }

    func closeSettings() {
        withAnimation(.easeOut(duration: 0.16)) {
            showingSettings = false
        }
    }

    func setPopoverOpen(_ open: Bool) {
        isPopoverOpen = open
        now = Date()
        if open {
            scheduleNextMinuteTick()
            refreshWeatherAndCoordinates()
        } else {
            addingCity = false
            choosingHome = false
            jumpSearchActive = false
            showingSettings = false
            closeInspector()
            clearPlaceSearch()
        }
    }

    /// Fires once at the top of each minute instead of waking the CPU every second.
    private func scheduleNextMinuteTick() {
        minuteTimer?.invalidate()
        let current = Date()
        let secs = current.timeIntervalSince1970
        let nextMinute = floor(secs / 60.0) * 60.0 + 60.05
        let delay = max(0.5, nextMinute - secs)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                self.scheduleNextMinuteTick()
            }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    private func observeSystemClockEvents() {
        let onClockShift: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                self.scheduleNextMinuteTick()
            }
        }
        let nc = NotificationCenter.default
        systemObservers.append(nc.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main, using: onClockShift))
        systemObservers.append(nc.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: onClockShift))
        systemObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main,
            using: onClockShift
        ))
    }

    // MARK: - City mutations

    private func resolveBundledCoords(name: String, zoneID: String, lat: Double?, lon: Double?) -> (Double?, Double?) {
        if let lat, let lon { return (lat, lon) }
        if let match = dataset.city(named: name, zoneID: zoneID) {
            return (match.lat, match.lon)
        }
        return (lat, lon)
    }

    func addCity(name: String, zoneID: String, lat: Double?, lon: Double?, region: String? = nil, population: Int? = nil) {
        guard let city = CityListRules.addCity(
            to: &cities,
            name: name,
            zoneID: zoneID,
            lat: lat,
            lon: lon,
            region: region,
            population: population,
            dataset: dataset
        ) else {
            return
        }
        focusCityID = city.id
        refreshWeatherAndCoordinates()
    }

    func removeCity(_ city: TrackedCity) {
        guard CityListRules.removeCity(from: &cities, id: city.id) else { return }
        if focusCityID == city.id { focusCityID = nil }
    }

    func moveCity(fromID: UUID, toID: UUID) {
        withAnimation(.easeOut(duration: 0.16)) {
            _ = CityListRules.moveCity(in: &cities, fromID: fromID, toID: toID)
        }
    }

    func setHome(name: String, zoneID: String, lat: Double?, lon: Double?, region: String? = nil, population: Int? = nil) {
        let (rLat, rLon) = resolveBundledCoords(name: name, zoneID: zoneID, lat: lat, lon: lon)
        let exact = dataset.exactCity(named: name, zoneID: zoneID)
        let resolvedPop = (population ?? 0) > 0 ? population : (exact.flatMap { $0.population > 0 ? $0.population : nil })
        homeCity = TrackedCity(name: name, zoneID: zoneID, lat: rLat, lon: rLon, region: region, population: resolvedPop)
        focusCityID = nil
        refreshWeatherAndCoordinates()
    }

    func addSessionCity(_ city: WorldCity) {
        if !sessionCities.contains(where: { $0.id == city.id }) {
            sessionCities.append(city)
        }
    }

    func togglePinnedInMenuBar(_ city: TrackedCity) {
        CityListRules.togglePinned(in: &cities, id: city.id, maxPinned: 2)
    }

    func unpinAllMenuBarCities() {
        for idx in cities.indices where cities[idx].pinnedInMenuBar {
            cities[idx].pinnedInMenuBar = false
        }
    }

    func toggleHour24() { hour24.toggle() }
    func toggleOffsetMode() { offsetMode = offsetMode == .home ? .utc : .home }
    func toggleTempUnit() { tempUnit = tempUnit == .fahrenheit ? .celsius : .fahrenheit }
    func toggleMenuBarMode() { menuBarMode = menuBarMode == .globeOnly ? .clockAndGlobe : .globeOnly }
    func resetScrub() {
        withAnimation(.easeOut(duration: 0.25)) {
            scrubMinutes = 0
        }
    }

    func toggleGlobeMode(slow: Bool = false) {
        addingCity = false
        choosingHome = false
        jumpSearchActive = false
        closeInspector()
        clearPlaceSearch()
        slowMotionTransition = slow
        globeMode.toggle()
    }

    func moveFocus(by delta: Int) {
        guard !cities.isEmpty else { return }
        if let currentID = focusCityID, let idx = cities.firstIndex(where: { $0.id == currentID }) {
            let next = max(0, min(cities.count - 1, idx + delta))
            focusCityID = cities[next].id
        } else {
            focusCityID = delta > 0 ? cities.first?.id : cities.last?.id
        }
    }

    func removeFocusedCity() {
        guard let city = focusCity, cities.count > 1 else { return }
        let idx = cities.firstIndex(where: { $0.id == city.id }) ?? 0
        withAnimation(.easeOut(duration: 0.16)) {
            cities.removeAll { $0.id == city.id }
            if !cities.isEmpty {
                focusCityID = cities[min(idx, cities.count - 1)].id
            } else {
                focusCityID = nil
            }
        }
    }

    func perform(_ action: HotkeyAction, closePopover: () -> Void) {
        // While Settings is open, only Escape or ',' dismisses it cleanly.
        if showingSettings {
            switch action {
            case .escape, .toggleSettings:
                closeSettings()
            default:
                break
            }
            return
        }

        // While the modal City Inspector Sheet is open, only I and Esc dismiss it so hidden rows cannot be mutated.
        if inspectedCity != nil {
            switch action {
            case .escape, .inspectCity:
                closeInspector()
            default:
                break
            }
            return
        }

        switch action {
        case .jumpToCity:
            closeInspector()
            addingCity = false
            choosingHome = false
            clearPlaceSearch()
            if !globeMode {
                withAnimation(.easeOut(duration: 0.35)) {
                    globeMode = true
                }
            }
            jumpSearchActive = true
        case .addCity:
            closeInspector()
            choosingHome = false
            jumpSearchActive = false
            clearPlaceSearch()
            if globeMode {
                withAnimation(.easeOut(duration: 0.35)) { globeMode = false }
            }
            withAnimation(.easeOut(duration: 0.14)) { addingCity = true }
        case .setHome:
            closeInspector()
            addingCity = false
            jumpSearchActive = false
            clearPlaceSearch()
            withAnimation(.easeOut(duration: 0.14)) { choosingHome = true }
        case .toggleGlobe:
            toggleGlobeMode()
        case .moveFocus(let delta):
            moveFocus(by: delta)
        case .scrubMinutes(let delta):
            let next = max(-2880.0, min(2880.0, scrubMinutes + delta))
            withAnimation(.easeOut(duration: 0.15)) {
                scrubMinutes = abs(next) < 1 ? 0 : next
            }
        case .resetScrub:
            resetScrub()
        case .zoomGlobe(let factor):
            zoomCommandCounter += 1
            globeZoomCommand = (factor: factor, reset: false, id: zoomCommandCounter)
        case .resetGlobeZoom:
            zoomCommandCounter += 1
            globeZoomCommand = (factor: 1.0, reset: true, id: zoomCommandCounter)
        case .toggleHour24:
            toggleHour24()
        case .toggleOffsetMode:
            toggleOffsetMode()
        case .toggleTempUnit:
            toggleTempUnit()
        case .inspectCity:
            guard showInterestingFacts else { return }
            if inspectedCity != nil {
                closeInspector()
            } else if globeMode, let sel = selectedGlobeCity {
                inspect(worldCity: sel)
            } else {
                inspect(tracked: heroTargetCity)
            }
        case .toggleSettings:
            if showingSettings { closeSettings() } else { openSettings() }
        case .refreshWeather:
            if showWeather { refreshWeatherAndCoordinates(force: true) }
        case .removeFocusedCity:
            removeFocusedCity()
        case .escape:
            if inspectedCity != nil {
                closeInspector()
            } else if addingCity || choosingHome || jumpSearchActive {
                addingCity = false
                choosingHome = false
                jumpSearchActive = false
                clearPlaceSearch()
            } else if scrubMinutes != 0 {
                resetScrub()
            } else if globeMode {
                toggleGlobeMode()
            } else {
                closePopover()
            }
        }
    }

    func openSystemClockSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension?Clock",
            "x-apple.systempreferences:com.apple.MenuBar-Settings.extension",
            "x-apple.systempreferences:com.apple.Date-Time-Settings.extension"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - Open-Meteo Geocoding & Weather

    func resolveRemotePlace(name: String, zoneID: String) async -> GeocodedPlace? {
        let results = await OpenMeteoClient.searchPlaces(query: name)
        return results.first { $0.zoneID == zoneID } ?? results.first
    }

    func requestPlaceSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        lastGeocodeQuery = trimmed
        geocodeTask?.cancel()

        guard trimmed.count >= 2 else {
            geocodedPlaces = []
            isGeocoding = false
            return
        }

        let cacheKey = trimmed.lowercased()
        if let cached = geocodeCache[cacheKey] {
            geocodedPlaces = cached
            isGeocoding = false
            return
        }

        isGeocoding = true
        geocodeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled else { return }
            let places = await OpenMeteoClient.searchPlaces(query: trimmed)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.lastGeocodeQuery == trimmed else { return }
                // Only cache non-empty answers so brief offline errors never poison later searches.
                if !places.isEmpty {
                    self.geocodeCache[cacheKey] = places
                }
                self.geocodedPlaces = places
                self.isGeocoding = false
            }
        }
    }

    func clearPlaceSearch() {
        geocodeTask?.cancel()
        lastGeocodeQuery = ""
        geocodedPlaces = []
        isGeocoding = false
    }

    func refreshWeatherAndCoordinates(force: Bool = false) {
        weatherTask?.cancel()
        weatherTask = Task { [weak self] in
            guard let self else { return }

            // 1. Backfill missing coordinates in-place so concurrent edits/deletions are never overwritten.
            let missingCities = self.cities.filter { $0.lat == nil || $0.lon == nil }
            for city in missingCities {
                guard !Task.isCancelled else { return }
                let key = city.factsKey
                guard !self.geocodeBackfillInFlight.contains(key) else { continue }
                self.geocodeBackfillInFlight.insert(key)
                let match = await self.resolveRemotePlace(name: city.name, zoneID: city.zoneID)
                self.geocodeBackfillInFlight.remove(key)
                guard !Task.isCancelled else { return }
                if let match, let liveIdx = self.cities.firstIndex(where: { $0.id == city.id }) {
                    self.cities[liveIdx].lat = match.lat
                    self.cities[liveIdx].lon = match.lon
                }
            }

            if self.homeCity.lat == nil || self.homeCity.lon == nil {
                guard !Task.isCancelled else { return }
                let homeID = self.homeCity.id
                let key = self.homeCity.factsKey
                if !self.geocodeBackfillInFlight.contains(key) {
                    self.geocodeBackfillInFlight.insert(key)
                    let match = await self.resolveRemotePlace(name: self.homeCity.name, zoneID: self.homeCity.zoneID)
                    self.geocodeBackfillInFlight.remove(key)
                    guard !Task.isCancelled else { return }
                    if let match, self.homeCity.id == homeID {
                        self.homeCity.lat = match.lat
                        self.homeCity.lon = match.lon
                    }
                }
            }

            // 2. Batch-fetch weather (current + ±48h hourly) only when Weather is enabled
            guard self.showWeather else { return }
            let now = Date()
            var entries: [(key: String, coord: GeoPoint)] = []
            var seen = Set<String>()

            for city in [self.homeCity] + self.cities {
                guard !seen.contains(city.factsKey),
                      let lat = city.lat, let lon = city.lon else { continue }
                seen.insert(city.factsKey)
                let coord = GeoPoint(lat: lat, lon: lon)
                if force || self.weather[city.factsKey]?.isStale(now: now, coords: coord) != false {
                    entries.append((key: city.factsKey, coord: coord))
                }
            }

            guard !entries.isEmpty, !Task.isCancelled else { return }
            let fresh = await OpenMeteoClient.fetchWeather(entries: entries)
            guard !Task.isCancelled else { return }
            for (k, v) in fresh {
                self.weather[k] = v
            }
        }
    }

    func weatherFor(_ city: TrackedCity) -> WeatherReading? {
        weather[city.factsKey]
    }

    // MARK: - Persistence

    private func saveCities() {
        if let data = try? JSONEncoder().encode(cities) {
            UserDefaults.standard.set(data, forKey: Keys.cities)
        }
    }

    private func saveHome() {
        if let data = try? JSONEncoder().encode(homeCity) {
            UserDefaults.standard.set(data, forKey: Keys.home)
        }
    }
}
