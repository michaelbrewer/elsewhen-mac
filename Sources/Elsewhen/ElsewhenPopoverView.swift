import AppKit
import ElsewhenCore
import SwiftUI
import UniformTypeIdentifiers

struct ElsewhenPopoverView: View {
    @ObservedObject var store: ElsewhenStore

    #if DEBUG
    var globeSpinOverride: Double? = nil
    var globeLatOverride: Double? = nil
    var globeZoomOverride: Double? = nil
    var transitionZoomOverride: Double? = nil
    #endif

    @State private var heroHovered: Bool = false
    @State private var heroSpin: Double = 0
    @State private var draggingCityID: UUID? = nil

    // 60fps continuous 0...1 transition driver for staggered domino scatter + globe drop.
    @State private var zoomProgress: Double = 0
    @State private var zoomAnimStart: Date? = nil
    @State private var zoomAnimFrom: Double = 0
    @State private var zoomAnimTo: Double = 0
    @State private var zoomAnimDuration: TimeInterval = 0.80
    @State private var zoomAnimOpening: Bool = true
    @State private var zoomTimer: Timer? = nil

    private var activeZoom: Double {
        #if DEBUG
        if let override = transitionZoomOverride { return override }
        #endif
        return zoomProgress
    }

    private var isZoomTransitioning: Bool {
        activeZoom > 0.001 && activeZoom < 0.999
    }

    private var bigGlobeOpacity: Double {
        min(1.0, activeZoom / 0.12)
    }

    private var heroCrossOpacity: Double {
        max(0.0, min(1.0, (activeZoom - 0.20) / 0.35))
    }

    var body: some View {
        Group {
            if store.showingSettings {
                SettingsView(store: store)
                    .transition(.opacity)
            } else {
                mainStage
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(width: 374, height: 556)
        .overlay {
            if !store.showingSettings, let inspected = store.inspectedCity {
                ZStack(alignment: .bottom) {
                    Color.black.opacity(0.32)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.closeInspector()
                        }

                    CityInspectorSheetView(city: inspected, store: store)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 46)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .zIndex(10)
            }
        }
        .onAppear {
            zoomProgress = store.globeMode ? 1.0 : 0.0
            let targetLon = store.heroTargetCity.lon ?? 0
            heroSpin = targetLon - 180
            withAnimation(.easeOut(duration: 0.95)) {
                heroSpin = targetLon
            }
        }
        .onDisappear {
            stopZoomTimer()
        }
        .onChange(of: store.globeMode) { _, toGlobe in
            startZoomTransition(toGlobe: toGlobe, slow: store.slowMotionTransition)
            store.slowMotionTransition = false
            draggingCityID = nil
        }
        .onChange(of: store.focusCityID) { _, _ in spinHeroToTarget() }
        .onChange(of: store.currentLocation) { _, _ in spinHeroToTarget() }
        .onChange(of: store.homeCity) { _, _ in spinHeroToTarget() }
        .onChange(of: store.currentLocationEnabled) { _, _ in spinHeroToTarget() }
        .onChange(of: store.isPopoverOpen) { _, open in
            if !open {
                draggingCityID = nil
                stopZoomTimer()
                zoomProgress = store.globeMode ? 1.0 : 0.0
            }
        }
    }

    private var mainStage: some View {
        VStack(spacing: 10) {
            heroHeader
                .zIndex(3)

            if store.activeSearch == .chooseCurrentLocation && activeZoom < 0.01 {
                CitySearchView(
                    store: store,
                    buttonTitle: "",
                    placeholder: "Set current location…",
                    excludeKeys: [],
                    resultsAbove: false,
                    isActive: store.searchBinding(for: .chooseCurrentLocation)
                ) { pick in
                    store.setManualCurrentLocation(
                        name: pick.name,
                        zoneID: pick.zoneID,
                        lat: pick.lat,
                        lon: pick.lon,
                        region: pick.region,
                        population: pick.population
                    )
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                .zIndex(3)
            }

            if store.activeSearch == .chooseHome && activeZoom < 0.01 {
                CitySearchView(
                    store: store,
                    buttonTitle: "",
                    placeholder: "Set your home city…",
                    excludeKeys: [],
                    resultsAbove: false,
                    isActive: store.searchBinding(for: .chooseHome)
                ) { pick in
                    store.setHome(
                        name: pick.name,
                        zoneID: pick.zoneID,
                        lat: pick.lat,
                        lon: pick.lon,
                        region: pick.region,
                        population: pick.population
                    )
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                .zIndex(3)
            }

            // Stage: Opaque city rows tumble off like dominoes while the globe descends from the hero slot.
            ZStack(alignment: .top) {
                if activeZoom < 0.999 {
                    cityListStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .clipped()
                        .allowsHitTesting(activeZoom < 0.01)
                }

                if activeZoom > 0.001 {
                    globeView
                        .opacity(bigGlobeOpacity)
                        .allowsHitTesting(activeZoom > 0.96)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            Divider()
                .opacity(0.5)

            footerToolbar
        }
    }

    // MARK: - 60fps Transition Driver

    private func startZoomTransition(toGlobe: Bool, slow: Bool) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopZoomTimer()
            zoomAnimStart = nil
            zoomProgress = toGlobe ? 1.0 : 0.0
            return
        }
        let baseDuration: TimeInterval = toGlobe ? 0.80 : 0.50
        zoomAnimFrom = zoomProgress
        zoomAnimTo = toGlobe ? 1.0 : 0.0
        zoomAnimDuration = baseDuration * (slow ? 3.0 : 1.0)
        zoomAnimOpening = toGlobe
        zoomAnimStart = Date()

        guard zoomTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
            Task { @MainActor in
                stepZoomTransition()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        zoomTimer = timer
    }

    private func stepZoomTransition() {
        guard let start = zoomAnimStart else {
            stopZoomTimer()
            return
        }
        let elapsed = Date().timeIntervalSince(start)
        let rawT = min(1.0, elapsed / max(0.01, zoomAnimDuration))
        let eased = zoomAnimOpening
            ? TransitionMath.easeOutQuart(rawT)
            : TransitionMath.easeInOutCubic(rawT)
        zoomProgress = zoomAnimFrom + (zoomAnimTo - zoomAnimFrom) * eased

        if rawT >= 1.0 {
            zoomProgress = zoomAnimTo
            zoomAnimStart = nil
            stopZoomTimer()
        }
    }

    private func stopZoomTimer() {
        zoomTimer?.invalidate()
        zoomTimer = nil
    }

    @ViewBuilder
    private var globeView: some View {
        #if DEBUG
        GlobeView(
            store: store,
            transitionZoom: activeZoom,
            isTransitioning: isZoomTransitioning,
            initialSpinOverride: globeSpinOverride,
            initialViewLatOverride: globeLatOverride,
            initialZoomOverride: globeZoomOverride
        )
        #else
        GlobeView(
            store: store,
            transitionZoom: activeZoom,
            isTransitioning: isZoomTransitioning
        )
        #endif
    }

    private func spinHeroToTarget() {
        guard let lon = store.heroTargetCity.lon else { return }
        withAnimation(.easeOut(duration: 0.65)) {
            heroSpin = heroSpin + SolarMath.shortestTurn(from: heroSpin, to: lon)
        }
    }

    // MARK: - Hero Header (Arched caption + "World [globe] Clock")

    private var heroHeader: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    if store.scrubMinutes != 0 {
                        store.resetScrub()
                    } else if store.focusCityID != nil {
                        store.focusCityID = nil
                    } else if !store.globeMode {
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.activeSearch = store.activeSearch == .chooseHome ? nil : .chooseHome
                        }
                    }
                } label: {
                    ArcCaptionView(
                        text: store.heroCaption,
                        color: store.scrubMinutes != 0 ? Color.accentColor : Color.secondary,
                        weight: store.scrubMinutes != 0 ? .semibold : .regular,
                        rise: 5.5
                    )
                }
                .buttonStyle(.plain)
                .help(store.scrubMinutes != 0 ? "Click to return to live time (0)" : "Click to set your home city (W)")

                if store.scrubMinutes != 0 {
                    Button("Now") {
                        store.resetScrub()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.accentColor, in: Capsule())
                    .buttonStyle(.plain)
                    .offset(y: 2)
                }
            }

            HStack(spacing: 11) {
                Text("World")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)

                Button {
                    let slow = NSEvent.modifierFlags.contains(.shift)
                    store.toggleGlobeMode(slow: slow)
                } label: {
                    ZStack {
                        MiniGlobeView(
                            spin: heroSpin,
                            bold: true,
                            showMarker: store.heroTargetCity.lat != nil && store.heroTargetCity.lon != nil,
                            markerLat: store.heroTargetCity.lat ?? 0,
                            markerLon: store.heroTargetCity.lon ?? 0
                        )
                        .rotationEffect(.degrees(SolarMath.axialTilt))
                        .opacity(1.0 - bigGlobeOpacity)
                        .scaleEffect(heroHovered && activeZoom < 0.05 ? 1.08 : 1.0)

                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(heroHovered ? Color.primary : Color.secondary)
                            .opacity(heroCrossOpacity)
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { heroHovered = $0 }
                .help(store.globeMode ? "Back to city list (G / Space · Shift-click for slow-mo)" : "Open spinnable globe (G / Space · Shift-click for slow-mo)")

                Text("Clock")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
            }
        }
    }

    // MARK: - City List Stage (Staggered Domino Tumble)

    private var cityListStage: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                ForEach(Array(store.displayItems.enumerated()), id: \.element.id) { index, item in
                    let k = TransitionMath.rowKnock(index: index, zoom: activeZoom)
                    cityRow(for: item)
                        .scaleEffect(k.scale)
                        .rotationEffect(.degrees(k.rotationDegrees))
                        .offset(x: k.x, y: k.y)
                        .zIndex(Double(index))
                }

                let addKnock = TransitionMath.rowKnock(index: store.displayItems.count, zoom: activeZoom)
                CitySearchView(
                    store: store,
                    buttonTitle: "Add city or town",
                    placeholder: "Search any city, town, or timezone…",
                    excludeKeys: store.trackedKeySet,
                    resultsAbove: false,
                    shortcutHint: "A",
                    isActive: store.searchBinding(for: .addCity)
                ) { pick in
                    store.addCity(
                        name: pick.name,
                        zoneID: pick.zoneID,
                        lat: pick.lat,
                        lon: pick.lon,
                        region: pick.region,
                        population: pick.population
                    )
                }
                .scaleEffect(addKnock.scale)
                .rotationEffect(.degrees(addKnock.rotationDegrees))
                .offset(x: addKnock.x, y: addKnock.y)
                .zIndex(Double(store.displayItems.count))
            }
            .padding(.top, 4)
            .padding(.horizontal, 2)
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private func cityRow(for item: DisplayCityItem) -> some View {
        let row = CityRowView(
            item: item,
            store: store,
            isFocused: store.focusCityID == item.city.id,
            onFocus: {
                store.focusCityID = (store.focusCityID == item.city.id) ? nil : item.city.id
            },
            onRemove: {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.removeCity(item.city)
                }
            }
        )

        if item.canReorder {
            row
                .onDrag {
                    draggingCityID = item.city.id
                    return NSItemProvider(object: item.city.id.uuidString as NSString)
                }
                .onDrop(of: [.text], delegate: CityReorderDropDelegate(
                    targetID: item.city.id,
                    draggingID: $draggingCityID,
                    store: store
                ))
        } else {
            row
        }
    }

    // MARK: - Compact Footer Toolbar

    private var footerToolbar: some View {
        HStack(spacing: 8) {
            Button {
                let slow = NSEvent.modifierFlags.contains(.shift)
                store.toggleGlobeMode(slow: slow)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.globeMode ? "list.bullet" : "globe.americas.fill")
                        .font(.system(size: 11))
                    Text(store.globeMode ? "List" : "Globe")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(store.globeMode ? "Switch to city list (G / Space)" : "Switch to spinnable globe (G / Space)")

            Spacer()

            Button {
                store.openSettings()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11))
                    Text("Settings")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Settings & features (, or ⌘,)")
        }
    }
}

/// Renders a subtle upward-arched caption line matching Elsewhen's ArcText.qml.
private struct ArcCaptionView: View {
    let text: String
    let color: Color
    let weight: Font.Weight
    let rise: Double

    private var nsFont: NSFont {
        let nsWeight: NSFont.Weight = weight == .semibold ? .semibold : .regular
        return NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: nsWeight)
    }

    var body: some View {
        let chars = Array(text)
        let attrs: [NSAttributedString.Key: Any] = [.font: nsFont]
        let widths: [Double] = chars.map { ch in
            Double((String(ch) as NSString).size(withAttributes: attrs).width)
        }
        let layout = TransitionMath.layoutArcText(widths: widths, rise: rise)

        Canvas { ctx, size in
            let startX = (size.width - layout.width) / 2.0
            for (i, ch) in chars.enumerated() where i < layout.chars.count {
                let placement = layout.chars[i]
                let w = widths[i]
                var copy = ctx
                copy.translateBy(x: startX + placement.x + w / 2.0, y: placement.y + 8.0)
                copy.rotate(by: .degrees(placement.rotationDegrees))
                let glyph = Text(String(ch))
                    .font(.system(size: 11.5, weight: weight).monospacedDigit())
                    .foregroundColor(color)
                copy.draw(glyph, at: .zero, anchor: .center)
            }
        }
        .frame(width: min(310, max(120, layout.width + 12)), height: 18 + layout.height)
    }
}

private struct CityReorderDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggingID: UUID?
    let store: ElsewhenStore

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != targetID else { return }
        store.moveCity(fromID: draggingID, toID: targetID)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        draggingID != nil ? DropProposal(operation: .move) : DropProposal(operation: .forbidden)
    }
}
