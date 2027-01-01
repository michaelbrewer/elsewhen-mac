import AppKit
import ElsewhenCore
import SwiftUI

/// High-detail spinnable & zoomable 3D orthographic globe with 50m Natural Earth coastlines,
/// country borders, real night-hemisphere shadow + solar terminator, great-circle city arcs,
/// coastline-clipped dual-ink labels, inertial throw, click-to-fly, and Open-Meteo jump search.
struct GlobeView: View {
    @ObservedObject var store: ElsewhenStore
    @Environment(\.colorScheme) private var colorScheme

    var transitionZoom: Double = 1.0
    var isTransitioning: Bool = false

    #if DEBUG
    var initialSpinOverride: Double? = nil
    var initialViewLatOverride: Double? = nil
    var initialZoomOverride: Double? = nil
    #endif

    @State private var spin: Double = -95
    @State private var viewLat: Double = 24
    @State private var zoomScale: Double = 1.0
    @State private var pinchBaseZoom: Double = 1.0
    @State private var velocity: Double = 0
    @State private var isDragging: Bool = false
    @State private var lastDragLocation: CGPoint? = nil
    @State private var didMoveDuringDrag: Bool = false

    // Smooth flight animation state
    @State private var flightStart: Date? = nil
    @State private var flightFromSpin: Double = 0
    @State private var flightToSpin: Double = 0
    @State private var flightFromLat: Double = 0
    @State private var flightToLat: Double = 0
    private let flightDuration: TimeInterval = 0.65

    @State private var selectedCity: WorldCity? = nil
    @State private var selectedDatasetIndex: Int? = nil
    @State private var footerHovered: Bool = false
    @State private var footerMoonHovered: Bool = false
    @State private var sessionRegions: [String: String] = [:]
    @State private var frameTimer: Timer? = nil

    private var selectedID: String? { selectedCity?.id }

    private let minZoom: Double = 1.0
    private let maxZoom: Double = 8.0

    private var isMoving: Bool {
        isTransitioning || isDragging || flightStart != nil || abs(velocity) > 0.02
    }

    private var chromeOpacity: Double {
        max(0.0, min(1.0, (transitionZoom - 0.72) / 0.28))
    }

    var body: some View {
        let priority = store.priorityGlobeCities
        let currentKey = store.currentLocationKey
        let homeKey = store.homeKey
        let tracked = store.trackedKeySet

        VStack(spacing: 8) {
            GeometryReader { geo in
                let size = geo.size
                let viewportRadius = max(60.0, min(size.width, size.height) / 2.0 - 4.0)
                let sphereRadius = viewportRadius * zoomScale
                let lod = GlobeLOD.forZoom(zoomScale)
                let sub = SolarMath.subsolarPoint(at: store.effectiveNow)
                let plotted = computePlotted(
                    priority: priority,
                    currentKey: currentKey,
                    homeKey: homeKey,
                    tracked: tracked,
                    lod: lod,
                    viewportRadius: viewportRadius,
                    sphereRadius: sphereRadius
                )
                let labels = isMoving ? [] : computeLabels(
                    priority: priority,
                    plotted: plotted,
                    lod: lod,
                    viewportRadius: viewportRadius
                )
                let visiblePlotted: [DeclutterCandidate] = {
                    guard lod.hideUnlabeledMinorPins && !isMoving else { return plotted }
                    let labeledIndices = Set(labels.map(\.index))
                    return plotted.filter { p in
                        let c = cityAt(p.index, priority: priority)
                        return c.id == currentKey || c.id == homeKey || tracked.contains(c.id) || c.id == selectedID || labeledIndices.contains(p.index)
                    }
                }()

                let discScale = 0.13 + (1.0 - 0.13) * transitionZoom
                let discDropY = -152.0 * (1.0 - transitionZoom)
                let discTilt = SolarMath.axialTilt * (1.0 - transitionZoom)

                ZStack {
                    Canvas { ctx, canvasSize in
                        drawGlobe(
                            ctx: &ctx,
                            size: canvasSize,
                            priority: priority,
                            currentKey: currentKey,
                            homeKey: homeKey,
                            tracked: tracked,
                            lod: lod,
                            viewportRadius: viewportRadius,
                            sphereRadius: sphereRadius,
                            subsolar: sub,
                            plotted: visiblePlotted,
                            labels: labels
                        )
                    }
                    .rotationEffect(.degrees(discTilt))
                    .scaleEffect(discScale)
                    .offset(y: discDropY)
                    .contentShape(Rectangle())
                    .overlay(
                        ScrollWheelZoomOverlay(isEnabled: store.activeSearch != .jumpOnGlobe && store.inspectedCity == nil) { deltaY in
                            let factor = exp(deltaY * 0.012)
                            zoomScale = max(minZoom, min(maxZoom, zoomScale * factor))
                            pinchBaseZoom = zoomScale
                        }
                    )
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if lastDragLocation == nil {
                                    lastDragLocation = value.startLocation
                                    didMoveDuringDrag = false
                                    flightStart = nil
                                    velocity = 0
                                }
                                guard let prev = lastDragLocation else { return }
                                let dx = value.location.x - prev.x
                                let dy = value.location.y - prev.y
                                // Delay isDragging until real movement so clicks never hide labels or miss label hit-tests.
                                if !didMoveDuringDrag {
                                    if abs(dx) + abs(dy) <= 2 { return }
                                    didMoveDuringDrag = true
                                    isDragging = true
                                }
                                let spinRate = 0.45 / zoomScale
                                let tiltRate = 0.35 / zoomScale
                                spin -= dx * spinRate
                                viewLat = max(-80, min(80, viewLat + dy * tiltRate))
                                velocity = -dx * spinRate
                                lastDragLocation = value.location
                            }
                            .onEnded { value in
                                isDragging = false
                                lastDragLocation = nil
                                if didMoveDuringDrag {
                                    startFrameLoopIfNeeded()
                                } else {
                                    velocity = 0
                                    let cx = value.location.x - size.width / 2.0
                                    let cy = value.location.y - size.height / 2.0
                                    pickCity(
                                        at: CGPoint(x: cx, y: cy),
                                        priority: priority,
                                        plotted: visiblePlotted,
                                        labels: labels
                                    )
                                }
                            }
                    )
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { scale in
                                zoomScale = max(minZoom, min(maxZoom, pinchBaseZoom * scale))
                            }
                            .onEnded { _ in
                                pinchBaseZoom = zoomScale
                            }
                    )

                    // Compact floating zoom controls (bottom-right of globe)
                    VStack(spacing: 4) {
                        if zoomScale > 1.05 {
                            Button {
                                withAnimation(.easeOut(duration: 0.25)) {
                                    zoomScale = 1.0
                                    pinchBaseZoom = 1.0
                                }
                            } label: {
                                Text(String(format: "%.1f×", zoomScale))
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .frame(width: 26, height: 20)
                                    .background(.regularMaterial, in: Capsule())
                                    .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .help("Reset zoom to 1×")
                        }

                        VStack(spacing: 0) {
                            Button {
                                adjustZoom(by: 1.45)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 24, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(zoomScale >= maxZoom - 0.01)
                            .help("Zoom in (or scroll / pinch)")

                            Divider().frame(width: 16).opacity(0.5)

                            Button {
                                adjustZoom(by: 1.0 / 1.45)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 24, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(zoomScale <= minZoom + 0.01)
                            .help("Zoom out")
                        }
                        .foregroundStyle(.primary.opacity(0.85))
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(Color.primary.opacity(0.14), lineWidth: 0.5)
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 4)
                    .padding(.bottom, 4)
                    .opacity(chromeOpacity)
                }
            }
            .frame(height: 264)

            globeTimeScrubber
                .opacity(chromeOpacity)

            globeFooter(city: selectedCity, currentKey: currentKey, homeKey: homeKey, tracked: tracked)
                .frame(height: 54)
                .opacity(chromeOpacity)

            CitySearchView(
                store: store,
                buttonTitle: "Jump to city or town…",
                placeholder: "Jump to any city or town…",
                excludeKeys: [],
                resultsAbove: true,
                shortcutHint: "J",
                isActive: store.searchBinding(for: .jumpOnGlobe)
            ) { pick in
                jumpTo(pick, priority: priority)
            }
            .opacity(chromeOpacity)
            .zIndex(2)
        }
        .onAppear {
            aimInitialTarget(priority: priority)
        }
        .onChange(of: store.globeZoomCommand?.id) { _, _ in
            guard let cmd = store.globeZoomCommand else { return }
            if cmd.reset {
                withAnimation(.easeOut(duration: 0.25)) {
                    zoomScale = 1.0
                    pinchBaseZoom = 1.0
                }
            } else {
                adjustZoom(by: cmd.factor)
            }
        }
        .onDisappear {
            stopFrameLoop()
        }
    }

    private func adjustZoom(by factor: Double) {
        withAnimation(.easeOut(duration: 0.22)) {
            zoomScale = max(minZoom, min(maxZoom, zoomScale * factor))
            pinchBaseZoom = zoomScale
        }
    }

    // MARK: - Cartographic Globe Drawing

    private func drawGlobe(
        ctx: inout GraphicsContext,
        size: CGSize,
        priority: [WorldCity],
        currentKey: String?,
        homeKey: String,
        tracked: Set<String>,
        lod: GlobeLOD,
        viewportRadius: Double,
        sphereRadius: Double,
        subsolar: GeoPoint,
        plotted: [DeclutterCandidate],
        labels: [PlacedLabel]
    ) {
        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        let isDark = colorScheme == .dark
        let fg: Color = isDark ? .white : .black
        let landColor: Color = isDark
            ? Color(red: 0.85, green: 0.87, blue: 0.90)
            : Color(red: 0.20, green: 0.23, blue: 0.28)
        let coastlineStroke: Color = isDark
            ? Color.white.opacity(0.45)
            : Color.black.opacity(0.32)
        let borderColor: Color = isDark
            ? Color(red: 0.14, green: 0.17, blue: 0.22).opacity(lod.borderOpacity)
            : Color.white.opacity(lod.borderOpacity)
        let seaInk: Color = isDark ? Color.white.opacity(0.95) : Color(white: 0.08)
        let landInk: Color = isDark ? Color(red: 0.08, green: 0.10, blue: 0.14) : Color(white: 0.97)
        let nightDotFill: Color = isDark ? Color(white: 0.09).opacity(0.92) : Color(white: 0.96).opacity(0.95)
        let gold = DaylightStripView.daylightGold

        let viewportRect = CGRect(
            x: center.x - viewportRadius,
            y: center.y - viewportRadius,
            width: viewportRadius * 2,
            height: viewportRadius * 2
        )
        let viewportPath = Path(ellipseIn: viewportRect)

        // Subtle outer atmospheric halo
        ctx.stroke(
            Path(ellipseIn: viewportRect.insetBy(dx: -4, dy: -4)),
            with: .color((isDark ? Color(red: 0.45, green: 0.65, blue: 0.95) : Color.blue).opacity(isDark ? 0.10 : 0.08)),
            lineWidth: 4
        )

        // 3D spherical ocean gradient
        let oceanColors: [Color] = isDark
            ? [
                Color(red: 0.15, green: 0.19, blue: 0.26),
                Color(red: 0.10, green: 0.13, blue: 0.19),
                Color(red: 0.06, green: 0.08, blue: 0.12)
            ]
            : [
                Color(red: 0.94, green: 0.96, blue: 0.99),
                Color(red: 0.88, green: 0.91, blue: 0.96),
                Color(red: 0.80, green: 0.85, blue: 0.92)
            ]
        ctx.fill(
            viewportPath,
            with: .radialGradient(
                Gradient(colors: oceanColors),
                center: CGPoint(x: center.x - viewportRadius * 0.18, y: center.y - viewportRadius * 0.18),
                startRadius: viewportRadius * 0.05,
                endRadius: viewportRadius * 1.15
            )
        )

        // Clipped sphere interior
        ctx.drawLayer { layer in
            layer.clip(to: viewportPath)
            layer.translateBy(x: center.x, y: center.y)

            // Warm subtle sun glow when subsolar point faces the viewer
            let subProj = SolarMath.project(lat: subsolar.lat, lon: subsolar.lon, spin: spin, viewLat: viewLat, radius: sphereRadius)
            if subProj.visible {
                let glowR = sphereRadius * 0.78
                layer.fill(
                    Path(ellipseIn: CGRect(x: subProj.x - glowR, y: subProj.y - glowR, width: glowR * 2, height: glowR * 2)),
                    with: .radialGradient(
                        Gradient(colors: [gold.opacity(isDark ? 0.13 : 0.16), gold.opacity(0.0)]),
                        center: subProj.cgPoint,
                        startRadius: 0,
                        endRadius: glowR
                    )
                )
            }

            // Adaptive graticule driven by zoom LOD
            let step: Double = isMoving ? 60.0 : lod.graticuleStep
            let sampleStep: Double = zoomScale >= 2.0 ? 2.5 : 4.0
            var grat = Path()
            for lon in stride(from: -180.0, to: 180.0, by: step) {
                var pts: [GeoPoint] = []
                for lat in stride(from: -90.0, through: 90.0, by: sampleStep) {
                    pts.append(GeoPoint(lat: lat, lon: lon))
                }
                appendVisible(pts: pts, to: &grat, radius: sphereRadius)
            }
            for lat in stride(from: -80.0, through: 80.0, by: step) where lat != 0 {
                var pts: [GeoPoint] = []
                for lon in stride(from: -180.0, through: 180.0, by: sampleStep) {
                    pts.append(GeoPoint(lat: lat, lon: lon))
                }
                appendVisible(pts: pts, to: &grat, radius: sphereRadius)
            }
            layer.stroke(grat, with: .color(fg.opacity(zoomScale < 1.5 ? 0.065 : (isDark ? 0.085 : 0.10))), lineWidth: 0.65)

            // Subtle Equator line
            var equatorPath = Path()
            var eqPts: [GeoPoint] = []
            for lon in stride(from: -180.0, through: 180.0, by: sampleStep) {
                eqPts.append(GeoPoint(lat: 0, lon: lon))
            }
            appendVisible(pts: eqPts, to: &equatorPath, radius: sphereRadius)
            layer.stroke(equatorPath, with: .color(fg.opacity(isDark ? 0.16 : 0.18)), lineWidth: 0.75)

            // 50m Continents (coarse only during fast drag/throw)
            let rings = isMoving ? store.dataset.landCoarseRings : store.dataset.landRings
            var landPath = Path()
            for ring in rings {
                let poly = SolarMath.clipRingToDisc(ring: ring, spin: spin, viewLat: viewLat, radius: sphereRadius)
                guard poly.count >= 3 else { continue }
                landPath.move(to: poly[0])
                for pt in poly.dropFirst() { landPath.addLine(to: pt) }
                landPath.closeSubpath()
            }
            layer.fill(landPath, with: .color(landColor))
            if !isMoving {
                layer.stroke(landPath, with: .color(coastlineStroke), lineWidth: 0.6)
            }

            // 50m Interior Country Borders (fainter at global zoom, crisper as you zoom in)
            if !isMoving && !store.dataset.borderLines.isEmpty {
                var borderPath = Path()
                for line in store.dataset.borderLines {
                    let segs = SolarMath.visibleSegments(flatLine: line, spin: spin, viewLat: viewLat, radius: sphereRadius)
                    for seg in segs where seg.count > 1 {
                        borderPath.move(to: seg[0])
                        for pt in seg.dropFirst() { borderPath.addLine(to: pt) }
                    }
                }
                layer.stroke(borderPath, with: .color(borderColor), lineWidth: lod.borderWidth)
            }

            // Compute terminator once and share between night hemisphere fill & golden stroke.
            let termPts = SolarMath.terminator(subsolar: subsolar, steps: 180)
            let nightPoly = SolarMath.nightHemispherePolygon(
                subsolar: subsolar,
                spin: spin,
                viewLat: viewLat,
                radius: sphereRadius,
                terminatorPoints: termPts
            )
            if nightPoly.count >= 3 {
                var nightPath = Path()
                nightPath.move(to: nightPoly[0])
                for pt in nightPoly.dropFirst() { nightPath.addLine(to: pt) }
                nightPath.closeSubpath()
                layer.fill(
                    nightPath,
                    with: .color(Color(red: 0.03, green: 0.06, blue: 0.15).opacity(isDark ? 0.44 : 0.25))
                )
            }

            var termPath = Path()
            appendVisible(pts: termPts, to: &termPath, radius: sphereRadius)
            layer.stroke(termPath, with: .color(gold.opacity(0.28)), lineWidth: 3.5)
            layer.stroke(termPath, with: .color(gold.opacity(0.88)), lineWidth: 1.25)

            // Great-circle arcs connecting Active Reference (Current Location, or Home when hidden) -> other cities
            let originKey = currentKey ?? homeKey
            if let cLat = store.referenceCity.lat, let cLon = store.referenceCity.lon {
                let originPt = GeoPoint(lat: cLat, lon: cLon)
                var arcPath = Path()
                for item in store.displayItems where item.city.factsKey != originKey {
                    guard let lat = item.city.lat, let lon = item.city.lon else { continue }
                    let arc = SolarMath.greatCircle(from: originPt, to: GeoPoint(lat: lat, lon: lon), steps: 40)
                    appendVisible(pts: arc, to: &arcPath, radius: sphereRadius)
                }
                layer.stroke(
                    arcPath,
                    with: .color(Color.accentColor.opacity(isDark ? 0.42 : 0.38)),
                    style: StrokeStyle(lineWidth: 0.9, dash: [3, 3])
                )
            }

            // City pins: full brightness for labeled/current/home/tracked/selected; whisper-subtle dots for unlabeled secondary towns.
            let labeledIndices = Set(labels.map(\.index))
            for p in plotted {
                let city = cityAt(p.index, priority: priority)
                let isCurrent = currentKey != nil && city.id == currentKey
                let isHome = city.id == homeKey
                let isPrimaryAnchor = store.isReference(isCurrentLocation: isCurrent, isHome: isHome)
                let isTracked = tracked.contains(city.id)
                let isSel = city.id == selectedID
                let isProminent = isCurrent || isHome || isTracked || isSel || labeledIndices.contains(p.index)
                let day = SolarMath.isDaylight(lat: city.lat, lon: city.lon, subsolar: subsolar)

                if !isProminent {
                    let mr: CGFloat = 1.45
                    let mp = Path(ellipseIn: CGRect(x: p.x - mr, y: p.y - mr, width: mr * 2, height: mr * 2))
                    layer.fill(mp, with: .color((day ? gold : fg).opacity(0.42)))
                    continue
                }

                if !day && isDark {
                    let glowR: CGFloat = isSel ? 9 : 6
                    layer.fill(
                        Path(ellipseIn: CGRect(x: p.x - glowR, y: p.y - glowR, width: glowR * 2, height: glowR * 2)),
                        with: .radialGradient(
                            Gradient(colors: [Color(red: 1.0, green: 0.82, blue: 0.44).opacity(0.42), .clear]),
                            center: CGPoint(x: p.x, y: p.y),
                            startRadius: 0,
                            endRadius: glowR
                        )
                    )
                }

                let dotR: CGFloat = isSel ? 3.8 : 2.3
                let dotPath = Path(ellipseIn: CGRect(x: p.x - dotR, y: p.y - dotR, width: dotR * 2, height: dotR * 2))
                layer.fill(dotPath, with: .color(day ? gold : nightDotFill))
                layer.stroke(
                    dotPath,
                    with: .color(day ? Color.black.opacity(0.65) : Color(red: 1.0, green: 0.86, blue: 0.55).opacity(0.9)),
                    lineWidth: 1.1
                )

                if isPrimaryAnchor {
                    let cr: CGFloat = 3.5
                    let cp = Path(ellipseIn: CGRect(x: p.x - cr, y: p.y - cr, width: cr * 2, height: cr * 2))
                    layer.fill(cp, with: .color(.accentColor))
                    let haloR: CGFloat = 6.5
                    let halo = Path(ellipseIn: CGRect(x: p.x - haloR, y: p.y - haloR, width: haloR * 2, height: haloR * 2))
                    layer.stroke(halo, with: .color(Color.accentColor.opacity(0.75)), lineWidth: 1.35)
                } else if isHome {
                    let hr: CGFloat = 3.1
                    let hp = Path(ellipseIn: CGRect(x: p.x - hr, y: p.y - hr, width: hr * 2, height: hr * 2))
                    layer.fill(hp, with: .color(.orange))
                    let ringR: CGFloat = 5.6
                    let ring = Path(ellipseIn: CGRect(x: p.x - ringR, y: p.y - ringR, width: ringR * 2, height: ringR * 2))
                    layer.stroke(ring, with: .color(Color.accentColor.opacity(0.9)), lineWidth: 1.35)
                } else if isTracked {
                    let tr: CGFloat = 4.8
                    let tp = Path(ellipseIn: CGRect(x: p.x - tr, y: p.y - tr, width: tr * 2, height: tr * 2))
                    layer.stroke(tp, with: .color(.accentColor), lineWidth: 1.25)
                }

                if isSel {
                    let sr: CGFloat = 7.8
                    let sp = Path(ellipseIn: CGRect(x: p.x - sr, y: p.y - sr, width: sr * 2, height: sr * 2))
                    layer.stroke(sp, with: .color(day ? gold : fg), lineWidth: 1.45)
                }
            }

            // Dual-ink city names: light over ocean & night land, dark over sunlit land
            if !labels.isEmpty {
                drawLabels(
                    layer: &layer,
                    priority: priority,
                    currentKey: currentKey,
                    homeKey: homeKey,
                    tracked: tracked,
                    labels: labels,
                    ink: seaInk,
                    subsolar: subsolar
                )
                layer.drawLayer { landTextLayer in
                    landTextLayer.clip(to: landPath)
                    drawLabels(
                        layer: &landTextLayer,
                        priority: priority,
                        currentKey: currentKey,
                        homeKey: homeKey,
                        tracked: tracked,
                        labels: labels,
                        ink: landInk,
                        subsolar: subsolar,
                        onlyDaylight: isDark
                    )
                }
            }
        }

        // Crisp spherical lens rim stroke
        ctx.stroke(viewportPath, with: .color(fg.opacity(isDark ? 0.28 : 0.22)), lineWidth: 1.0)
    }

    private func drawLabels(
        layer: inout GraphicsContext,
        priority: [WorldCity],
        currentKey: String?,
        homeKey: String,
        tracked: Set<String>,
        labels: [PlacedLabel],
        ink: Color,
        subsolar: GeoPoint,
        onlyDaylight: Bool = false
    ) {
        for placed in labels {
            let city = cityAt(placed.index, priority: priority)
            if onlyDaylight && !SolarMath.isDaylight(lat: city.lat, lon: city.lon, subsolar: subsolar) {
                continue
            }
            let strong = city.id == currentKey || city.id == homeKey || tracked.contains(city.id) || city.id == selectedID
            let text = Text(city.name)
                .font(.system(size: zoomScale >= 2.2 ? 11 : 10.5, weight: strong ? .semibold : .medium))
                .foregroundColor(ink)
            layer.draw(text, at: CGPoint(x: placed.box.minX, y: placed.box.midY), anchor: .leading)
        }
    }

    private func appendVisible(pts: [GeoPoint], to path: inout Path, radius: Double) {
        let segs = SolarMath.visibleSegments(points: pts, spin: spin, viewLat: viewLat, radius: radius)
        for seg in segs where seg.count > 1 {
            path.move(to: seg[0])
            for pt in seg.dropFirst() { path.addLine(to: pt) }
        }
    }

    // MARK: - City Plotted Points & Hit Testing (Zero-Copy Rank-Sliced + Spatial Cone)

    private func cityAt(_ combinedIndex: Int, priority: [WorldCity]) -> WorldCity {
        if combinedIndex < priority.count {
            return priority[combinedIndex]
        }
        return store.dataset.cities[combinedIndex - priority.count]
    }

    private func setSelectedCity(_ city: WorldCity?, datasetIndex: Int? = nil) {
        selectedCity = city
        if let datasetIndex {
            selectedDatasetIndex = datasetIndex
        } else if let city {
            selectedDatasetIndex = store.dataset.exactCityIndex(named: city.name, zoneID: city.zoneID)
        } else {
            selectedDatasetIndex = nil
        }
        store.selectedGlobeCity = city
    }

    private func computePlotted(
        priority: [WorldCity],
        currentKey: String?,
        homeKey: String,
        tracked: Set<String>,
        lod: GlobeLOD,
        viewportRadius: Double,
        sphereRadius: Double
    ) -> [DeclutterCandidate] {
        var candidates: [DeclutterCandidate] = []
        candidates.reserveCapacity(160)
        let maxR = viewportRadius - 4.0
        let priorityKeys = store.priorityCityKeySet
        let selKey = selectedID

        // 1. Always evaluate priority cities (current + home + tracked + session jumps, typically 5-10 items).
        for (i, city) in priority.enumerated() {
            let p = SolarMath.project(lat: city.lat, lon: city.lon, spin: spin, viewLat: viewLat, radius: sphereRadius)
            guard p.visible, hypot(p.x, p.y) <= maxR else { continue }
            let must = city.id == currentKey || city.id == homeKey || tracked.contains(city.id) || city.id == selKey
            candidates.append(DeclutterCandidate(index: i, x: p.x, y: p.y, cosc: p.cosc, rank: city.rank, keep: must))
        }

        // 2. Evaluate only the LOD rank slice inside the visible angular cap (skips rank 5 during active drag/inertia).
        let effectiveMaxRank = isMoving ? min(lod.maxCityRank, 4) : lod.maxCityRank
        let halfAngle = GlobeLOD.visibleHalfAngleDegrees(forZoom: zoomScale)
        let dsIndices = store.dataset.candidateCityIndices(
            maxRank: effectiveMaxRank,
            viewLat: viewLat,
            viewLon: spin,
            halfAngleDeg: halfAngle
        )
        let dsCities = store.dataset.cities
        let offset = priority.count
        var sawSelected = selKey.map { priorityKeys.contains($0) } ?? true

        for dsIdx in dsIndices {
            let city = dsCities[dsIdx]
            if priorityKeys.contains(city.id) { continue }
            let isSel = city.id == selKey
            if isSel { sawSelected = true }
            let p = SolarMath.project(lat: city.lat, lon: city.lon, spin: spin, viewLat: viewLat, radius: sphereRadius)
            guard p.visible, hypot(p.x, p.y) <= maxR else { continue }
            let keep = isSel || city.id == currentKey || city.id == homeKey
            candidates.append(DeclutterCandidate(index: offset + dsIdx, x: p.x, y: p.y, cosc: p.cosc, rank: city.rank, keep: keep))
        }

        // 3. O(1) retention of a lower-rank selected city if user zoomed back out or is actively dragging.
        if !sawSelected, let sel = selectedCity, let dsIdx = selectedDatasetIndex, dsCities.indices.contains(dsIdx) {
            let p = SolarMath.project(lat: sel.lat, lon: sel.lon, spin: spin, viewLat: viewLat, radius: sphereRadius)
            if p.visible, hypot(p.x, p.y) <= maxR {
                candidates.append(DeclutterCandidate(index: offset + dsIdx, x: p.x, y: p.y, cosc: p.cosc, rank: sel.rank, keep: true))
            }
        }

        candidates.sort { a, b in
            if a.keep != b.keep { return a.keep }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.cosc > b.cosc
        }
        return SolarMath.declutter(candidates, minDist: lod.minPinDist)
    }

    private func computeLabels(
        priority: [WorldCity],
        plotted: [DeclutterCandidate],
        lod: GlobeLOD,
        viewportRadius: Double
    ) -> [PlacedLabel] {
        var candidates: [LabelCandidate] = []
        for p in plotted where p.cosc >= 0.12 {
            let city = cityAt(p.index, priority: priority)
            candidates.append(LabelCandidate(
                index: p.index,
                name: city.name,
                x: p.x,
                y: p.y,
                rank: p.keep ? 0 : city.rank,
                cosc: p.cosc
            ))
        }
        return SolarMath.layoutLabels(
            candidates,
            charWidth: 6.4,
            lineHeight: 13.5,
            limit: lod.maxLabels,
            gap: 6.5,
            discRadius: viewportRadius
        )
    }

    private func pickCity(
        at pt: CGPoint,
        priority: [WorldCity],
        plotted: [DeclutterCandidate],
        labels: [PlacedLabel]
    ) {
        for label in labels where label.box.insetBy(dx: -3, dy: -3).contains(pt) {
            selectAndFly(index: label.index, priority: priority)
            return
        }
        var bestIdx = -1
        var bestDist = 14.0
        for p in plotted {
            let d = hypot(pt.x - p.x, pt.y - p.y)
            if d < bestDist {
                bestDist = d
                bestIdx = p.index
            }
        }
        if bestIdx >= 0 {
            selectAndFly(index: bestIdx, priority: priority)
        } else {
            setSelectedCity(nil)
        }
    }

    private func selectAndFly(index: Int, priority: [WorldCity]) {
        let totalCount = priority.count + store.dataset.cities.count
        guard index >= 0 && index < totalCount else { return }
        let city = cityAt(index, priority: priority)
        let dsIdx = index >= priority.count ? (index - priority.count) : nil
        setSelectedCity(city, datasetIndex: dsIdx)
        flyTo(lat: city.lat, lon: city.lon)
    }

    private func aimInitialTarget(priority: [WorldCity]) {
        #if DEBUG
        if let s = initialSpinOverride, let v = initialViewLatOverride {
            spin = s
            viewLat = v
            if let z = initialZoomOverride {
                zoomScale = z
                pinchBaseZoom = z
            }
            let maxRank = GlobeLOD.forZoom(zoomScale).maxCityRank
            let slice = store.dataset.citiesSlice(maxRank: maxRank)
            if let nearest = slice.min(by: { hypot($0.lat - v, $0.lon - s) < hypot($1.lat - v, $1.lon - s) }) {
                setSelectedCity(nearest)
            }
            return
        }
        #endif

        let target = store.heroTargetCity
        if let lat = target.lat, let lon = target.lon {
            if let match = priority.first(where: { $0.id == target.factsKey })
                ?? store.dataset.city(named: target.name, zoneID: target.zoneID) {
                setSelectedCity(match)
            }
            // Start offset west and smoothly spin into your current location with its marker dot
            spin = lon - 115.0
            viewLat = max(-60, min(60, lat * 0.45))
            flyTo(lat: lat, lon: lon)
        } else if let first = priority.first ?? store.dataset.cities.first {
            setSelectedCity(first)
            spin = first.lon - 115.0
            viewLat = max(-60, min(60, first.lat * 0.45))
            flyTo(lat: first.lat, lon: first.lon)
        }
    }

    private func flyTo(lat: Double, lon: Double) {
        velocity = 0
        flightFromSpin = spin
        flightToSpin = spin + SolarMath.shortestTurn(from: spin, to: lon)
        flightFromLat = viewLat
        flightToLat = max(-70, min(70, lat))
        flightStart = Date()
        startFrameLoopIfNeeded()
    }

    private func jumpTo(_ pick: SearchPick, priority: [WorldCity]) {
        let key = TrackedCity.canonicalKey(name: pick.name, zoneID: pick.zoneID)
        if let lat = pick.lat, let lon = pick.lon {
            if let region = pick.region { sessionRegions[key] = region }
            if let existing = priority.first(where: { $0.id == key })
                ?? store.dataset.exactCity(named: pick.name, zoneID: pick.zoneID) {
                setSelectedCity(existing)
                flyTo(lat: existing.lat, lon: existing.lon)
            } else {
                let sessionCity = WorldCity(
                    name: pick.name,
                    zoneID: pick.zoneID,
                    lat: lat,
                    lon: lon,
                    rank: 0,
                    country: pick.region ?? "",
                    population: pick.population
                )
                store.addSessionCity(sessionCity)
                setSelectedCity(sessionCity)
                flyTo(lat: lat, lon: lon)
            }
        } else if let existing = priority.first(where: { $0.zoneID == pick.zoneID })
            ?? store.dataset.city(forZoneID: pick.zoneID) {
            setSelectedCity(existing)
            flyTo(lat: existing.lat, lon: existing.lon)
        } else {
            Task {
                if let place = await store.resolveRemotePlace(name: pick.name, zoneID: pick.zoneID) {
                    let sessionCity = WorldCity(
                        name: pick.name,
                        zoneID: pick.zoneID,
                        lat: place.lat,
                        lon: place.lon,
                        rank: 0,
                        country: place.country ?? place.region ?? "",
                        population: place.population
                    )
                    if let region = place.region ?? place.country { sessionRegions[sessionCity.id] = region }
                    store.addSessionCity(sessionCity)
                    setSelectedCity(sessionCity)
                    flyTo(lat: place.lat, lon: place.lon)
                }
            }
        }
    }

    // MARK: - 60fps Motion Timer

    private func startFrameLoopIfNeeded() {
        guard frameTimer == nil else { return }
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
            Task { @MainActor in
                stepAnimation()
            }
        }
    }

    private func stopFrameLoop() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    private func stepAnimation() {
        if let start = flightStart {
            let elapsed = Date().timeIntervalSince(start)
            let t = min(1.0, elapsed / flightDuration)
            let ease = 1.0 - pow(1.0 - t, 3.0)
            spin = flightFromSpin + (flightToSpin - flightFromSpin) * ease
            viewLat = flightFromLat + (flightToLat - flightFromLat) * ease
            if t >= 1.0 {
                flightStart = nil
                stopFrameLoop()
            }
            return
        }

        if !isDragging && abs(velocity) > 0.02 {
            spin += velocity
            velocity *= 0.955
            return
        }

        velocity = 0
        stopFrameLoop()
    }

    // MARK: - Globe Time Scrubber (-12h .. +12h sweeps terminator & shadow live)

    private var globeTimeScrubber: some View {
        HStack(spacing: 8) {
            Text("-12h")
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let clamped = max(-720.0, min(720.0, store.scrubMinutes))
                let frac = (clamped + 720.0) / 1440.0
                let thumbX = max(6, min(w - 6, w * frac))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 3)

                    Rectangle()
                        .fill(Color.primary.opacity(0.32))
                        .frame(width: 1.5, height: 8)
                        .position(x: w * 0.5, y: geo.size.height / 2)

                    let x0 = min(w * 0.5, thumbX)
                    let segW = abs(thumbX - w * 0.5)
                    if segW > 1 {
                        Capsule()
                            .fill(DaylightStripView.daylightGold.opacity(0.8))
                            .frame(width: segW, height: 3)
                            .offset(x: x0)
                    }

                    Circle()
                        .fill(store.scrubMinutes == 0 ? Color.primary.opacity(0.85) : DaylightStripView.daylightGold)
                        .frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                        .position(x: thumbX, y: geo.size.height / 2)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let f = max(0, min(1, value.location.x / w))
                            let raw = (f - 0.5) * 1440.0
                            let snapped = (raw / 15.0).rounded() * 15.0
                            store.scrubMinutes = abs(snapped) <= 15 ? 0 : snapped
                        }
                )
            }
            .frame(height: 18)

            Text("+12h")
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .help("Drag to scrub time ±12h across the globe")
    }

    // MARK: - Globe Footer

    @ViewBuilder
    private func globeFooter(city: WorldCity?, currentKey: String?, homeKey: String, tracked: Set<String>) -> some View {
        if let city {
            let tz = TimeZone(identifier: city.zoneID) ?? .autoupdatingCurrent
            let sub = SolarMath.subsolarPoint(at: store.effectiveNow)
            let isDay = SolarMath.isDaylight(lat: city.lat, lon: city.lon, subsolar: sub)
            let clockText = ClockMath.formatClockString(at: store.effectiveNow, timeZone: tz, hour24: store.hour24)
            let isCurrent = currentKey != nil && city.id == currentKey
            let isHome = city.id == homeKey
            let isReference = store.isReference(isCurrentLocation: isCurrent, isHome: isHome)
            let isTracked = tracked.contains(city.id)
            let roleLabel = DisplayCityItem.roleLabel(isCurrentLocation: isCurrent, isHome: isHome)
            let offsetText = store.offsetLabel(forZoneID: city.zoneID, isCurrent: isReference)
            let tzAbbr = store.timeZoneAbbreviation(forZoneID: city.zoneID)
            let greeting = LocalGreetings.shared.greeting(forZoneID: city.zoneID, at: store.effectiveNow)
            let moonInfo = store.moonPhaseInfo
            let distanceLabel: String? = {
                guard !isReference, let cLat = store.referenceCity.lat, let cLon = store.referenceCity.lon else { return nil }
                let km = SolarMath.distanceKm(from: GeoPoint(lat: cLat, lon: cLon), to: GeoPoint(lat: city.lat, lon: city.lon))
                guard km >= 5.0 else { return nil }
                return SolarMath.formatDistanceAndFlight(km: km, metric: store.tempUnit == .celsius)
            }()

            VStack(spacing: 2.5) {
                HStack(spacing: 7) {
                    if isDay {
                        Circle()
                            .fill(DaylightStripView.daylightGold)
                            .frame(width: 9, height: 9)
                    } else {
                        MoonDotView(
                            phase: moonInfo.phase,
                            color: .primary,
                            southernHemisphere: city.lat < 0
                        )
                        .frame(width: 9, height: 9)
                        .padding(3)
                        .contentShape(Circle())
                        .onHover { footerMoonHovered = $0 }
                        .overlay(alignment: .top) {
                            if footerMoonHovered {
                                Text(moonInfo.label)
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.regularMaterial, in: Capsule())
                                    .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
                                    .fixedSize()
                                    .offset(y: -22)
                                    .allowsHitTesting(false)
                            }
                        }
                    }

                    Text(city.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(clockText)
                        .font(.system(size: 13, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)

                    if let roleLabel {
                        HStack(spacing: 3) {
                            Image(systemName: isCurrent ? "location.fill" : "house.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(roleLabel)
                        }
                        .font(.system(size: (isCurrent && isHome) ? 10 : 10.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: true, vertical: false)
                    } else if isTracked {
                        Text("Tracked")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Button {
                            store.addCity(
                                name: city.name,
                                zoneID: city.zoneID,
                                lat: city.lat,
                                lon: city.lon,
                                region: sessionRegions[city.id] ?? (city.country.isEmpty ? nil : city.country),
                                population: city.population > 0 ? city.population : nil
                            )
                        } label: {
                            Text("+ Track")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if store.showInterestingFacts {
                        Button {
                            store.inspect(worldCity: city)
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("City facts & solar details (I)")
                    }
                }

                Button {
                    store.toggleOffsetMode()
                } label: {
                    HStack(spacing: 5) {
                        if footerHovered {
                            Text(greeting.text)
                                .foregroundStyle(.primary.opacity(0.85))
                            if !greeting.roman.isEmpty {
                                Text(greeting.roman)
                                    .foregroundStyle(.tertiary)
                            }
                        } else {
                            Text(city.zoneID)
                                .foregroundStyle(.tertiary)
                        }
                        Text("·")
                            .foregroundStyle(.quaternary)
                        if !tzAbbr.isEmpty {
                            Text(tzAbbr)
                                .foregroundStyle(.tertiary)
                        }
                        Text(offsetText)
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11).monospacedDigit())
                    .lineLimit(1)
                }
                .buttonStyle(.plain)
                .onHover { footerHovered = $0 }
                .help("Click to toggle Relative / UTC")

                if let distanceLabel {
                    Text(distanceLabel)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        } else {
            Text("Drag to spin · Scroll or pinch to zoom · Click a city")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
        }
    }
}

/// Captures trackpad/mouse scroll wheel events for smooth globe zooming without intercepting clicks/drags.
private struct ScrollWheelZoomOverlay: NSViewRepresentable {
    let isEnabled: Bool
    let onScroll: (Double) -> Void

    func makeNSView(context: Context) -> ScrollCatcherView {
        let view = ScrollCatcherView()
        view.isEnabled = isEnabled
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollCatcherView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onScroll = onScroll
    }

    final class ScrollCatcherView: NSView {
        var isEnabled: Bool = true
        var onScroll: ((Double) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.isEnabled, let win = self.window, event.window === win else { return event }
                let localPt = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(localPt) else { return event }
                let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.45 : event.scrollingDeltaY * 3.0
                if abs(dy) > 0.01 {
                    self.onScroll?(Double(dy))
                    return nil
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
