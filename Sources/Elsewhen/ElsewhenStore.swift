import AppKit
import Combine
import ElsewhenCore
import Foundation
import SwiftUI

enum ActiveSearchMode: Equatable {
    case addCity
    case chooseHome
    case chooseCurrentLocation
    case jumpOnGlobe
}

@MainActor
final class ElsewhenStore: ObservableObject {
    private enum Keys {
        static let cities = "elsewhen.cities.v1"
        static let home = "elsewhen.home.v1"
        static let currentLocation = "elsewhen.currentLocation.v1"
        static let currentLocationSource = "elsewhen.currentLocationSource.v1"
        static let autoDetectLocation = "elsewhen.autoDetectLocation.v1"
        static let locationPrecision = "elsewhen.locationPrecision.v1"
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
    @Published var currentLocation: TrackedCity {
        didSet {
            rebuildPriorityGlobeCities()
            if persist { saveCurrentLocation() }
        }
    }
    @Published var currentLocationSource: LocationSource {
        didSet {
            if persist {
                UserDefaults.standard.set(currentLocationSource.rawValue, forKey: Keys.currentLocationSource)
            }
        }
    }
    @Published var currentLocationEnabled: Bool {
        didSet {
            if persist { UserDefaults.standard.set(currentLocationEnabled, forKey: Keys.autoDetectLocation) }
            guard currentLocationEnabled != oldValue else { return }
            rebuildPriorityGlobeCities()
            if currentLocationEnabled {
                if currentLocationSource != .manual {
                    resumeAutoDetectLocation()
                } else {
                    refreshWeatherAndCoordinates()
                }
            } else {
                wakeLocationTask?.cancel()
                wakeLocationTask = nil
                locationMonitor?.cancelLocationRequest()
                if focusCityID == currentLocation.id {
                    focusCityID = nil
                }
            }
        }
    }
    @Published var locationPrecision: LocationPrecision {
        didSet {
            if persist { UserDefaults.standard.set(locationPrecision.rawValue, forKey: Keys.locationPrecision) }
            guard locationPrecision != oldValue,
                  currentLocationEnabled,
                  currentLocationSource == .coreLocation,
                  let lat = currentLocation.lat,
                  let lon = currentLocation.lon else { return }
            applyDetectedCoordinates(GeoPoint(lat: lat, lon: lon))
        }
    }
    @Published var locationAuthState: LocationAuthState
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
    @Published var activeSearch: ActiveSearchMode? = nil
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
    private var locationMonitor: CurrentLocationMonitor?
    private var lastLocationUpdatedAt: Date? = nil
    private var lastLocationRequestAt: Date? = nil
    private var wakeLocationTask: Task<Void, Never>? = nil

    init(persist: Bool = true) {
        self.persist = persist
        let defaults = UserDefaults.standard
        let dataset = WorldDataset.shared

        if persist,
           let data = defaults.data(forKey: Keys.cities),
           let decoded = try? JSONDecoder().decode([TrackedCity].self, from: data) {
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
           let data = defaults.data(forKey: Keys.currentLocation),
           let decoded = try? JSONDecoder().decode(TrackedCity.self, from: data) {
            self.currentLocation = decoded
        } else {
            self.currentLocation = dataset.defaultHomeCity()
        }

        if persist,
           let raw = defaults.string(forKey: Keys.currentLocationSource),
           let source = LocationSource(rawValue: raw) {
            self.currentLocationSource = source
        } else {
            self.currentLocationSource = .timezoneFallback
        }

        if persist, defaults.object(forKey: Keys.autoDetectLocation) != nil {
            self.currentLocationEnabled = defaults.bool(forKey: Keys.autoDetectLocation)
        } else {
            self.currentLocationEnabled = true
        }

        if persist,
           let raw = defaults.string(forKey: Keys.locationPrecision),
           let precision = LocationPrecision(rawValue: raw) {
            self.locationPrecision = precision
        } else {
            self.locationPrecision = .neighborhood
        }

        self.locationAuthState = .unavailable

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

        if persist, CityListRules.migrateHomePin(homeCity: &homeCity, cities: &cities) {
            saveHome()
            saveCities()
        }
        if persist, currentLocation.pinnedInMenuBar {
            currentLocation.pinnedInMenuBar = false
            saveCurrentLocation()
        }

        rebuildPriorityGlobeCities()

        if persist {
            let monitor = CurrentLocationMonitor()
            self.locationMonitor = monitor
            self.locationAuthState = monitor.authState
            if currentLocationEnabled && currentLocationSource == .coreLocation && monitor.authState != .authorized {
                currentLocationSource = .timezoneFallback
            }
            if currentLocationEnabled && currentLocationSource == .timezoneFallback
                && currentLocation.zoneID != TimeZone.autoupdatingCurrent.identifier {
                applyTimezoneFallbackLocation(refreshWeather: false)
            }
            monitor.onAuthChange = { [weak self] state in
                self?.handleLocationAuthChange(state)
            }
            monitor.onLocationFix = { [weak self] coord in
                self?.applyDetectedCoordinates(coord)
            }
            monitor.onLocationFailure = { [weak self] in
                self?.lastLocationRequestAt = nil
            }
            monitor.onNetworkChange = { [weak self] in
                self?.refreshCurrentLocation(force: false, ignoreFreshness: true, promptIfNeeded: false)
            }
            monitor.startMonitoringNetwork()

            scheduleNextMinuteTick()
            observeSystemClockEvents()
            refreshWeatherAndCoordinates()

            if currentLocationEnabled && currentLocationSource != .manual && monitor.authState == .authorized {
                refreshCurrentLocation(force: true, promptIfNeeded: false)
            }
        }
    }

    deinit {
        minuteTimer?.invalidate()
        wakeLocationTask?.cancel()
        if let monitor = locationMonitor {
            Task { @MainActor in monitor.stop() }
        }
        for obs in systemObservers {
            NotificationCenter.default.removeObserver(obs)
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    func stopLocationMonitoring() {
        wakeLocationTask?.cancel()
        wakeLocationTask = nil
        locationMonitor?.stop()
    }

    var effectiveNow: Date {
        scrubMinutes == 0 ? now : now.addingTimeInterval(scrubMinutes * 60.0)
    }

    var isAtHome: Bool {
        currentLocationEnabled && CityListRules.isSamePlace(currentLocation, homeCity)
    }

    var referenceCity: TrackedCity {
        guard currentLocationEnabled else { return homeCity }
        return isAtHome ? homeCity : currentLocation
    }

    var displayItems: [DisplayCityItem] {
        CityListRules.displayItems(
            currentLocation: currentLocationEnabled ? currentLocation : nil,
            homeCity: homeCity,
            trackedCities: cities
        )
    }

    var currentLocationKey: String? {
        currentLocationEnabled ? referenceCity.factsKey : nil
    }

    var homeKey: String {
        homeCity.factsKey
    }

    var referenceOffsetMinutes: Int {
        ClockMath.offsetMinutes(at: effectiveNow, timeZone: referenceCity.timeZone)
    }

    var moonPhaseInfo: MoonPhaseInfo {
        SolarMath.moonPhaseInfo(at: effectiveNow)
    }

    var pinnedCities: [TrackedCity] {
        Array(displayItems.filter { $0.canPin && $0.city.pinnedInMenuBar }.map(\.city).prefix(2))
    }

    var focusCity: TrackedCity? {
        guard let id = focusCityID else { return nil }
        return displayItems.first { $0.city.id == id }?.city
    }

    var heroTargetCity: TrackedCity {
        focusCity ?? referenceCity
    }

    var heroCaption: String {
        let timeStr = ClockMath.formatClockString(at: effectiveNow, timeZone: referenceCity.timeZone, hour24: hour24)
        let base = "It's \(timeStr) here in \(referenceCity.name)"
        let delta = ClockMath.formatScrubDelta(scrubMinutes)
        return delta.isEmpty ? base : "\(base)  \(delta)"
    }

    var trackedKeySet: Set<String> {
        Set(displayItems.map(\.city.factsKey))
    }

    var isSearchActive: Bool {
        activeSearch != nil
    }

    func searchBinding(for mode: ActiveSearchMode) -> Binding<Bool> {
        Binding(
            get: { self.activeSearch == mode },
            set: { isActive in
                if isActive {
                    self.activeSearch = mode
                } else if self.activeSearch == mode {
                    self.activeSearch = nil
                }
            }
        )
    }

    var locationStatusSubtitle: String {
        currentLocationSource.statusSubtitle(
            cityName: referenceCity.name,
            enabled: currentLocationEnabled,
            authState: locationAuthState
        )
    }

    func timeZoneAbbreviation(forZoneID zoneID: String) -> String {
        let abbr = ClockMath.timeZoneAbbreviation(for: zoneID, at: effectiveNow)
        // Avoid redundant "+04 UTC+4" when a numeric-only TZif code has no lettered fallback.
        if offsetMode == .utc && (abbr.hasPrefix("+") || abbr.hasPrefix("-")) { return "" }
        return abbr
    }

    func isReference(isCurrentLocation: Bool, isHome: Bool) -> Bool {
        isCurrentLocation || (!currentLocationEnabled && isHome)
    }

    func offsetLabel(forZoneID zoneID: String, isCurrent: Bool) -> String {
        let tz = TimeZone(identifier: zoneID) ?? .autoupdatingCurrent
        let off = ClockMath.offsetMinutes(at: effectiveNow, timeZone: tz)
        switch offsetMode {
        case .home:
            return ClockMath.relativeOffsetLabel(
                offsetMinutes: off,
                referenceOffsetMinutes: referenceOffsetMinutes,
                isCurrent: isCurrent
            )
        case .utc:
            return ClockMath.utcOffsetLabel(offsetMinutes: off)
        }
    }

    /// Rebuilds only the tiny priority city list (current + home + tracked + session jumps) on mutation,
    /// keeping 60fps globe drawing O(1) with respect to the 33,840-city dataset.
    private func rebuildPriorityGlobeCities() {
        var result: [WorldCity] = []
        var seen = Set<String>()

        func append(_ c: WorldCity) {
            guard seen.insert(c.id).inserted else { return }
            result.append(c)
        }

        func appendTracked(_ c: TrackedCity) {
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

        if currentLocationEnabled {
            appendTracked(referenceCity)
        }
        appendTracked(homeCity)
        for c in cities {
            appendTracked(c)
        }
        for c in sessionCities {
            append(c)
        }
        priorityGlobeCities = result
        priorityCityKeySet = seen
    }

    // MARK: - Current Location Detection

    func refreshCurrentLocation(
        force: Bool = false,
        ignoreFreshness: Bool = false,
        promptIfNeeded: Bool = false
    ) {
        guard persist, currentLocationEnabled, currentLocationSource != .manual else { return }
        guard let monitor = locationMonitor else { return }
        if monitor.authState == .notDetermined && !promptIfNeeded { return }

        let now = Date()
        if !force {
            let cooldown: TimeInterval = ignoreFreshness ? 10 : 60
            if let lastReq = lastLocationRequestAt, now.timeIntervalSince(lastReq) < cooldown {
                return
            }
            if !ignoreFreshness,
               currentLocationSource == .coreLocation,
               let updated = lastLocationUpdatedAt,
               now.timeIntervalSince(updated) < 30 * 60 {
                return
            }
        }
        lastLocationRequestAt = now
        monitor.requestLocation(promptIfNeeded: promptIfNeeded)
    }

    func setManualCurrentLocation(
        name: String,
        zoneID: String,
        lat: Double?,
        lon: Double?,
        region: String? = nil,
        population: Int? = nil
    ) {
        wakeLocationTask?.cancel()
        wakeLocationTask = nil
        currentLocation = CityListRules.resolvedCity(
            name: name,
            zoneID: zoneID,
            lat: lat,
            lon: lon,
            region: region,
            population: population,
            pinnedInMenuBar: false,
            dataset: dataset
        )
        currentLocationSource = .manual
        currentLocationEnabled = true
        focusCityID = nil
        refreshWeatherAndCoordinates()
    }

    func resetCurrentLocationToAutomatic() {
        currentLocationSource = .timezoneFallback
        lastLocationUpdatedAt = nil
        if !currentLocationEnabled {
            currentLocationEnabled = true
        } else {
            resumeAutoDetectLocation()
        }
    }

    func openSystemLocationSettings() {
        CurrentLocationMonitor.openSystemLocationSettings()
    }

    func openManualLocationPicker() {
        openSearchPicker(.chooseCurrentLocation)
    }

    func openHomePicker() {
        openSearchPicker(.chooseHome)
    }

    private func openSearchPicker(_ mode: ActiveSearchMode) {
        showingSettings = false
        closeInspector()
        clearPlaceSearch()
        globeMode = false
        withAnimation(.easeOut(duration: 0.14)) {
            activeSearch = mode
        }
    }

    private func resumeAutoDetectLocation() {
        // Preserve a cached .coreLocation fix across offline OFF -> ON toggles so Place Name
        // switching keeps working; only manual resets clear source back to .timezoneFallback.
        if locationAuthState == .authorized || locationAuthState == .notDetermined {
            refreshCurrentLocation(force: true, promptIfNeeded: true)
        } else {
            currentLocationSource = .timezoneFallback
            applyTimezoneFallbackLocation(refreshWeather: false)
        }
        refreshWeatherAndCoordinates()
    }

    private func handleLocationAuthChange(_ state: LocationAuthState) {
        locationAuthState = state
        guard currentLocationEnabled, currentLocationSource != .manual else { return }
        switch state {
        case .authorized:
            refreshCurrentLocation(force: true, promptIfNeeded: false)
        case .denied, .restricted, .unavailable:
            currentLocationSource = .timezoneFallback
            applyTimezoneFallbackLocation()
        case .notDetermined:
            break
        }
    }

    private func applyDetectedCoordinates(_ coord: GeoPoint) {
        guard currentLocationEnabled, currentLocationSource != .manual else { return }
        var resolved = dataset.resolvedCurrentCity(lat: coord.lat, lon: coord.lon, precision: locationPrecision)
        resolved.id = currentLocation.id
        lastLocationUpdatedAt = Date()
        currentLocationSource = .coreLocation
        let samePosition = resolved.factsKey == currentLocation.factsKey
            && resolved.region == currentLocation.region
            && resolved.population == currentLocation.population
            && resolved.lat == currentLocation.lat
            && resolved.lon == currentLocation.lon
        if !samePosition {
            currentLocation = resolved
            refreshWeatherAndCoordinates()
        }
    }

    private func applyTimezoneFallbackLocation(refreshWeather: Bool = true) {
        var fallback = dataset.defaultHomeCity()
        fallback.id = currentLocation.id
        if fallback != currentLocation {
            currentLocation = fallback
            if refreshWeather {
                refreshWeatherAndCoordinates()
            }
        }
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
        activeSearch = nil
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
        activeSearch = nil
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
            refreshCurrentLocation(
                force: false,
                promptIfNeeded: currentLocationEnabled && currentLocationSource != .manual
            )
        } else {
            activeSearch = nil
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
        let nc = NotificationCenter.default
        systemObservers.append(nc.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                self.scheduleNextMinuteTick()
                guard self.currentLocationEnabled else { return }
                if self.currentLocationSource == .timezoneFallback {
                    self.applyTimezoneFallbackLocation()
                }
                if self.currentLocationSource != .manual {
                    self.refreshCurrentLocation(force: true, promptIfNeeded: false)
                }
            }
        })
        systemObservers.append(nc.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                self.scheduleNextMinuteTick()
            }
        })
        systemObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                self.scheduleNextMinuteTick()
                guard self.currentLocationEnabled, self.currentLocationSource != .manual else { return }
                self.wakeLocationTask?.cancel()
                self.wakeLocationTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2.5))
                    guard !Task.isCancelled, let self else { return }
                    self.wakeLocationTask = nil
                    self.refreshCurrentLocation(force: true, promptIfNeeded: false)
                }
            }
        })
    }

    // MARK: - City mutations

    func addCity(name: String, zoneID: String, lat: Double?, lon: Double?, region: String? = nil, population: Int? = nil) {
        guard let city = CityListRules.addCity(
            to: &cities,
            name: name,
            zoneID: zoneID,
            lat: lat,
            lon: lon,
            region: region,
            population: population,
            existingCities: [referenceCity, homeCity],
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
        homeCity = CityListRules.resolvedCity(
            name: name,
            zoneID: zoneID,
            lat: lat,
            lon: lon,
            region: region,
            population: population,
            pinnedInMenuBar: homeCity.pinnedInMenuBar,
            dataset: dataset
        )
        focusCityID = nil
        refreshWeatherAndCoordinates()
    }

    func addSessionCity(_ city: WorldCity) {
        if !sessionCities.contains(where: { $0.id == city.id }) {
            sessionCities.append(city)
        }
    }

    func togglePinnedInMenuBar(_ city: TrackedCity) {
        CityListRules.togglePinned(
            targetID: city.id,
            homeCity: &homeCity,
            cities: &cities,
            maxPinned: 2
        )
    }

    func unpinAllMenuBarCities() {
        if homeCity.pinnedInMenuBar { homeCity.pinnedInMenuBar = false }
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
        activeSearch = nil
        closeInspector()
        clearPlaceSearch()
        slowMotionTransition = slow
        globeMode.toggle()
    }

    func moveFocus(by delta: Int) {
        let ids = displayItems.map(\.city.id)
        guard !ids.isEmpty else { return }
        if let currentID = focusCityID, let idx = ids.firstIndex(of: currentID) {
            let next = max(0, min(ids.count - 1, idx + delta))
            focusCityID = ids[next]
        } else {
            focusCityID = delta > 0 ? ids.first : ids.last
        }
    }

    func removeFocusedCity() {
        let items = displayItems
        guard let currentID = focusCityID,
              let idx = items.firstIndex(where: { $0.city.id == currentID }),
              items[idx].canRemove else {
            return
        }
        withAnimation(.easeOut(duration: 0.16)) {
            _ = CityListRules.removeCity(from: &cities, id: currentID)
            let remaining = displayItems
            if !remaining.isEmpty {
                focusCityID = remaining[min(idx, remaining.count - 1)].city.id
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
            clearPlaceSearch()
            if !globeMode {
                withAnimation(.easeOut(duration: 0.35)) {
                    globeMode = true
                }
            }
            activeSearch = .jumpOnGlobe
        case .addCity:
            closeInspector()
            clearPlaceSearch()
            if globeMode {
                withAnimation(.easeOut(duration: 0.35)) { globeMode = false }
            }
            withAnimation(.easeOut(duration: 0.14)) { activeSearch = .addCity }
        case .setHome:
            closeInspector()
            clearPlaceSearch()
            withAnimation(.easeOut(duration: 0.14)) { activeSearch = .chooseHome }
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
            } else if activeSearch != nil {
                activeSearch = nil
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

    private func backfillCoordinatesIfNeeded(
        city: TrackedCity,
        apply: (GeocodedPlace) -> Void
    ) async {
        guard city.lat == nil || city.lon == nil, !Task.isCancelled else { return }
        let key = city.factsKey
        guard !geocodeBackfillInFlight.contains(key) else { return }
        geocodeBackfillInFlight.insert(key)
        defer { geocodeBackfillInFlight.remove(key) }
        let match = await resolveRemotePlace(name: city.name, zoneID: city.zoneID)
        guard !Task.isCancelled, let match else { return }
        apply(match)
    }

    func refreshWeatherAndCoordinates(force: Bool = false) {
        guard persist else { return }
        weatherTask?.cancel()
        weatherTask = Task { [weak self] in
            guard let self else { return }

            // 1. Backfill missing coordinates in-place so concurrent edits/deletions are never overwritten.
            let missingCities = self.cities.filter { $0.lat == nil || $0.lon == nil }
            for city in missingCities {
                guard !Task.isCancelled else { return }
                await self.backfillCoordinatesIfNeeded(city: city) { match in
                    if let liveIdx = self.cities.firstIndex(where: { $0.id == city.id }) {
                        self.cities[liveIdx].lat = match.lat
                        self.cities[liveIdx].lon = match.lon
                    }
                }
            }

            if self.currentLocationEnabled {
                let currentSnapshot = self.currentLocation
                await self.backfillCoordinatesIfNeeded(city: currentSnapshot) { match in
                    if self.currentLocation.id == currentSnapshot.id,
                       self.currentLocation.factsKey == currentSnapshot.factsKey {
                        self.currentLocation.lat = match.lat
                        self.currentLocation.lon = match.lon
                    }
                }
            }

            let homeSnapshot = self.homeCity
            await self.backfillCoordinatesIfNeeded(city: homeSnapshot) { match in
                if self.homeCity.id == homeSnapshot.id,
                   self.homeCity.factsKey == homeSnapshot.factsKey {
                    self.homeCity.lat = match.lat
                    self.homeCity.lon = match.lon
                }
            }
            guard !Task.isCancelled else { return }

            // 2. Batch-fetch weather (current + ±48h hourly) only when Weather is enabled
            guard self.showWeather else { return }
            let now = Date()
            var entries: [(key: String, coord: GeoPoint)] = []
            var seen = Set<String>()

            for city in [self.referenceCity, self.homeCity] + self.cities {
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

    private func saveCurrentLocation() {
        if let data = try? JSONEncoder().encode(currentLocation) {
            UserDefaults.standard.set(data, forKey: Keys.currentLocation)
        }
    }
}
