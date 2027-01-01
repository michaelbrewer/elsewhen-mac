import AppKit
import CoreLocation
import ElsewhenCore
import Network
import OSLog

@MainActor
final class CurrentLocationMonitor: NSObject {
    private static let logger = Logger(subsystem: "io.github.michaelbrewer.elsewhen", category: "location")

    var onLocationFix: ((GeoPoint) -> Void)?
    var onLocationFailure: (() -> Void)?
    var onAuthChange: ((LocationAuthState) -> Void)?
    var onNetworkChange: (() -> Void)?

    private(set) var authState: LocationAuthState

    private let isSupportedBundle: Bool
    private var manager: CLLocationManager?
    private var isRequestInFlight = false
    private var deliveredFreshFix = false
    private var cachedFallbackFix: GeoPoint?
    private var requestTimeoutTask: Task<Void, Never>?

    private var pathMonitor: NWPathMonitor?
    private let networkQueue = DispatchQueue(label: "elsewhen.network.monitor")
    private var networkGeneration: UInt64 = 0
    private var lastNetworkFingerprint: NetworkFingerprint?
    private var networkDebounceTask: Task<Void, Never>?

    private struct NetworkFingerprint: Equatable, Sendable {
        let status: NWPath.Status
        let wifi: Bool
        let wired: Bool
        let cellular: Bool

        init(path: NWPath) {
            self.status = path.status
            self.wifi = path.usesInterfaceType(.wifi)
            self.wired = path.usesInterfaceType(.wiredEthernet)
            self.cellular = path.usesInterfaceType(.cellular)
        }
    }

    override init() {
        let supported = Bundle.main.bundleURL.pathExtension == "app"
            && Bundle.main.object(forInfoDictionaryKey: "NSLocationUsageDescription") != nil
        self.isSupportedBundle = supported
        self.authState = .unavailable
        super.init()

        if supported {
            let locationManager = CLLocationManager()
            // Use kCLLocationAccuracyBest and stop immediately on the first valid fix:
            // coarse accuracies (3 km / reduced) trigger locationd's #cblsPowerSaver on macOS
            // and suppress active Wi-Fi scans when the laptop is stationary.
            locationManager.desiredAccuracy = kCLLocationAccuracyBest
            locationManager.delegate = self
            self.manager = locationManager
            self.authState = Self.mapAuthStatus(locationManager.authorizationStatus)
        }
    }

    func startMonitoringNetwork() {
        guard pathMonitor == nil else { return }
        networkGeneration &+= 1
        let generation = networkGeneration
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        lastNetworkFingerprint = nil

        monitor.pathUpdateHandler = { [weak self] path in
            let fingerprint = NetworkFingerprint(path: path)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.handleNetworkUpdate(fingerprint, generation: generation)
                }
            }
        }
        monitor.start(queue: networkQueue)
    }

    func stop() {
        networkGeneration &+= 1
        pathMonitor?.pathUpdateHandler = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        lastNetworkFingerprint = nil
        networkDebounceTask?.cancel()
        networkDebounceTask = nil

        stopInFlightLocation()
    }

    func cancelLocationRequest() {
        stopInFlightLocation()
    }

    func requestLocation(promptIfNeeded: Bool) {
        guard isSupportedBundle, let manager else { return }

        updateAuthState(Self.mapAuthStatus(manager.authorizationStatus))
        guard !isRequestInFlight else { return }

        switch authState {
        case .authorized:
            beginLocationRequest(using: manager)
        case .notDetermined:
            guard promptIfNeeded else { return }
            // Ensure macOS presents the Location prompt visibly above an LSUIElement popover.
            NSApp?.activate(ignoringOtherApps: true)
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted, .unavailable:
            break
        }
    }

    static func openSystemLocationSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - Private Helpers

    private func beginLocationRequest(using manager: CLLocationManager) {
        guard !isRequestInFlight else { return }
        isRequestInFlight = true
        deliveredFreshFix = false
        cachedFallbackFix = nil

        // Mirror Apple Weather: inspect locationd's last known fix right away so a stationary Mac
        // gets an immediate city match even if macOS throttles a fresh Wi-Fi scan.
        if let cached = manager.location,
           let cachedPoint = Self.validGeoPoint(from: cached) {
            let age = abs(cached.timestamp.timeIntervalSinceNow)
            cachedFallbackFix = cachedPoint
            Self.logger.info("Found cached CoreLocation fix (age=\(Int(age))s, acc=\(Int(cached.horizontalAccuracy))m)")
            if age < 2 * 3600 {
                onLocationFix?(cachedPoint)
            }
        }

        requestTimeoutTask?.cancel()
        // Prevent a stalled macOS Wi-Fi scan (or Ethernet-only Mac) from wedging future retries.
        requestTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.isRequestInFlight else { return }
            let fallback = self.cachedFallbackFix
            let hadFresh = self.deliveredFreshFix
            self.stopInFlightLocation()
            if !hadFresh, let fallback {
                Self.logger.info("Using cached CoreLocation fallback after scan timeout")
                self.onLocationFix?(fallback)
            } else if !hadFresh {
                Self.logger.info("CoreLocation request timed out without fix")
                self.onLocationFailure?()
            }
        }
        // Use startUpdatingLocation() and stop on the first valid fix rather than requestLocation(),
        // because macOS often emits a transient .locationUnknown while Wi-Fi scanning warms up.
        manager.startUpdatingLocation()
    }

    private func stopInFlightLocation() {
        isRequestInFlight = false
        cachedFallbackFix = nil
        requestTimeoutTask?.cancel()
        requestTimeoutTask = nil
        manager?.stopUpdatingLocation()
    }

    private func updateAuthState(_ newState: LocationAuthState) {
        guard newState != authState else { return }
        authState = newState
        onAuthChange?(newState)
    }

    private func handleAuthChange(_ status: CLAuthorizationStatus) {
        updateAuthState(Self.mapAuthStatus(status))
    }

    private func handleLocationUpdate(_ fix: GeoPoint?) {
        guard let fix else { return }
        deliveredFreshFix = true
        stopInFlightLocation()
        Self.logger.info("Delivered fresh CoreLocation fix")
        onLocationFix?(fix)
    }

    private func handleLocationFailure(errorCode: CLError.Code?, status: CLAuthorizationStatus) {
        // Transient .locationUnknown is expected while macOS Wi-Fi BSSID scanning warms up;
        // let startUpdatingLocation() keep waiting until a fix arrives or the 15s timeout fires.
        if errorCode == .locationUnknown && isRequestInFlight {
            Self.logger.info("Ignoring transient locationUnknown while Wi-Fi scan warms up")
            return
        }
        let fallback = cachedFallbackFix
        stopInFlightLocation()
        if errorCode == .denied {
            updateAuthState(Self.mapAuthStatus(status))
        }
        if errorCode != .denied, let fallback {
            onLocationFix?(fallback)
            return
        }
        onLocationFailure?()
    }

    private func handleNetworkUpdate(_ fingerprint: NetworkFingerprint, generation: UInt64) {
        guard pathMonitor != nil, generation == networkGeneration else { return }

        guard let previous = lastNetworkFingerprint else {
            lastNetworkFingerprint = fingerprint
            return
        }
        guard fingerprint != previous else { return }
        lastNetworkFingerprint = fingerprint

        networkDebounceTask?.cancel()
        networkDebounceTask = nil
        guard fingerprint.status == .satisfied else { return }

        networkDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self, self.networkGeneration == generation else { return }
            self.networkDebounceTask = nil
            self.onNetworkChange?()
        }
    }

    private nonisolated static func validGeoPoint(from location: CLLocation) -> GeoPoint? {
        guard location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate) else {
            return nil
        }
        return GeoPoint(lat: location.coordinate.latitude, lon: location.coordinate.longitude)
    }

    private static func mapAuthStatus(_ status: CLAuthorizationStatus) -> LocationAuthState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        case .denied:
            return .denied
        case .authorizedAlways:
            // On macOS, .authorized is a synonymous alias for .authorizedAlways.
            return .authorized
        @unknown default:
            return .unavailable
        }
    }
}

extension CurrentLocationMonitor: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            self?.handleAuthChange(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fix: GeoPoint? = locations.last.flatMap(Self.validGeoPoint(from:))
        Task { @MainActor [weak self] in
            self?.handleLocationUpdate(fix)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let errorCode = (error as? CLError)?.code
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            self?.handleLocationFailure(errorCode: errorCode, status: status)
        }
    }
}
