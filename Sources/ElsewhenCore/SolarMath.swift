import Foundation
import CoreGraphics

public struct GeoPoint: Equatable, Sendable {
    public let lat: Double
    public let lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }
}

public struct ProjectedPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let visible: Bool
    public let cosc: Double

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

public struct LitSpan: Equatable, Sendable {
    public let x0: Double
    public let x1: Double

    public init(x0: Double, x1: Double) {
        self.x0 = x0
        self.x1 = x1
    }
}

public enum SunTimesKind: Equatable, Sendable {
    case normal
    case midnightSun
    case polarNight
}

public struct SunTimes: Equatable, Sendable {
    public let kind: SunTimesKind
    public let noon: Date
    public let rise: Date?
    public let set: Date?
    public let riseMinutes: Double?
    public let setMinutes: Double?
    public let dayMinutes: Double
}

public struct DeclutterCandidate: Equatable, Sendable {
    public let index: Int
    public let x: Double
    public let y: Double
    public let cosc: Double
    public let rank: Int
    public let keep: Bool

    public init(index: Int, x: Double, y: Double, cosc: Double, rank: Int, keep: Bool) {
        self.index = index
        self.x = x
        self.y = y
        self.cosc = cosc
        self.rank = rank
        self.keep = keep
    }
}

public struct LabelCandidate: Equatable, Sendable {
    public let index: Int
    public let name: String
    public let x: Double
    public let y: Double
    public let rank: Int
    public let cosc: Double

    public init(index: Int, name: String, x: Double, y: Double, rank: Int, cosc: Double) {
        self.index = index
        self.name = name
        self.x = x
        self.y = y
        self.rank = rank
        self.cosc = cosc
    }
}

public struct MoonPhaseInfo: Equatable, Sendable {
    public let phase: Double
    public let illuminationPercent: Int
    public let name: String

    public var label: String {
        "\(name) · \(illuminationPercent)%"
    }
}

public struct PlacedLabel: Equatable, Sendable {
    public let index: Int
    public let box: CGRect
}

/// Progressive cartographic level of detail for the orthographic globe so every zoom stays calm and legible.
public struct GlobeLOD: Equatable, Sendable {
    public let maxCityRank: Int
    public let minPinDist: Double
    public let maxLabels: Int
    public let borderOpacity: Double
    public let borderWidth: Double
    public let graticuleStep: Double
    public let hideUnlabeledMinorPins: Bool

    public static func forZoom(_ zoom: Double) -> GlobeLOD {
        if zoom < 1.5 {
            return GlobeLOD(
                maxCityRank: 1,
                minPinDist: 30.0,
                maxLabels: 11,
                borderOpacity: 0.15,
                borderWidth: 0.45,
                graticuleStep: 30.0,
                hideUnlabeledMinorPins: true
            )
        } else if zoom < 2.5 {
            return GlobeLOD(
                maxCityRank: 2,
                minPinDist: 22.0,
                maxLabels: 13,
                borderOpacity: 0.25,
                borderWidth: 0.60,
                graticuleStep: 20.0,
                hideUnlabeledMinorPins: true
            )
        } else if zoom < 4.0 {
            return GlobeLOD(
                maxCityRank: 3,
                minPinDist: 20.0,
                maxLabels: 15,
                borderOpacity: 0.34,
                borderWidth: 0.75,
                graticuleStep: 15.0,
                hideUnlabeledMinorPins: false
            )
        } else if zoom < 5.5 {
            return GlobeLOD(
                maxCityRank: 4,
                minPinDist: 17.0,
                maxLabels: 17,
                borderOpacity: 0.42,
                borderWidth: 0.85,
                graticuleStep: 10.0,
                hideUnlabeledMinorPins: false
            )
        } else {
            return GlobeLOD(
                maxCityRank: 5,
                minPinDist: 16.0,
                maxLabels: 20,
                borderOpacity: 0.50,
                borderWidth: 0.92,
                graticuleStep: 5.0,
                hideUnlabeledMinorPins: false
            )
        }
    }

    /// Angular half-cone (in degrees) visible around the globe center at `zoom`, with a safety margin
    /// so off-cap rank-5 cities are rejected before trig projection.
    public static func visibleHalfAngleDegrees(forZoom zoom: Double) -> Double {
        let z = max(1.0, zoom)
        if z <= 1.05 { return 95.0 }
        return asin(min(1.0, 1.0 / z)) / SolarMath.deg + 4.0
    }
}

/// Orthographic globe, solar terminator, sunrise/sunset, moon phase, and layout math.
/// Ported from Elsewhen's MIT-licensed GlobeModel.js and Sun.js.
public enum SolarMath {
    public static let deg = Double.pi / 180.0
    public static let axialTilt = 23.44
    public static let horizonDegrees = -0.833
    public static let synodicMonth = 29.530588853
    public static let knownNewMoonJD = 2451550.1

    public static func wrap180(_ degrees: Double) -> Double {
        let m = (degrees + 540.0).truncatingRemainder(dividingBy: 360.0)
        return (m < 0 ? m + 360.0 : m) - 180.0
    }

    public static func shortestTurn(from: Double, to: Double) -> Double {
        let d = ((to - from).truncatingRemainder(dividingBy: 360.0) + 360.0)
            .truncatingRemainder(dividingBy: 360.0)
        return d > 180.0 ? d - 360.0 : d
    }

    /// Orthographic projection onto a disc of radius `r` viewed from `(viewLat, spin)`.
    public static func project(
        lat: Double,
        lon: Double,
        spin: Double,
        viewLat: Double,
        radius: Double
    ) -> ProjectedPoint {
        let phi = lat * deg
        let lam = (lon - spin) * deg
        let p0 = viewLat * deg
        let sinPhi = sin(phi)
        let cosPhi = cos(phi)
        let sinP0 = sin(p0)
        let cosP0 = cos(p0)
        let cosLam = cos(lam)
        let cosc = sinP0 * sinPhi + cosP0 * cosPhi * cosLam
        return ProjectedPoint(
            x: radius * cosPhi * sin(lam),
            y: -radius * (cosP0 * sinPhi - sinP0 * cosPhi * cosLam),
            visible: cosc > 0,
            cosc: cosc
        )
    }

    /// Subsolar geographic coordinates (sun directly overhead) for a given instant.
    public static func subsolarPoint(at date: Date) -> GeoPoint {
        let ms = date.timeIntervalSince1970 * 1000.0
        let jd = ms / 86_400_000.0 + 2_440_587.5
        let n = jd - 2_451_545.0
        let L = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360.0)
        let gDeg = (357.528 + 0.9856003 * n).truncatingRemainder(dividingBy: 360.0)
        let g = gDeg * deg
        let lambda = (L + 1.915 * sin(g) + 0.020 * sin(2.0 * g)) * deg
        let eps = (axialTilt - 0.0000004 * n) * deg

        let decl = asin(sin(eps) * sin(lambda)) / deg
        let alpha = atan2(cos(eps) * sin(lambda), cos(lambda)) / deg
        let eot = wrap180(L - alpha)

        let secondsInDay = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400.0)
        let normalizedSeconds = secondsInDay < 0 ? secondsInDay + 86_400.0 : secondsInDay
        let utcHours = normalizedSeconds / 3600.0
        let lon = wrap180(-15.0 * (utcHours - 12.0) - eot)
        return GeoPoint(lat: decl, lon: lon)
    }

    public static func solarElevation(lat: Double, lon: Double, subsolar: GeoPoint) -> Double {
        let cosz = sin(lat * deg) * sin(subsolar.lat * deg)
            + cos(lat * deg) * cos(subsolar.lat * deg) * cos((lon - subsolar.lon) * deg)
        return asin(max(-1.0, min(1.0, cosz))) / deg
    }

    public static func isDaylight(lat: Double, lon: Double, subsolar: GeoPoint) -> Bool {
        solarElevation(lat: lat, lon: lon, subsolar: subsolar) > horizonDegrees
    }

    /// Great circle 90 degrees from the subsolar point (the day/night terminator).
    public static func terminator(subsolar: GeoPoint, steps: Int = 180) -> [GeoPoint] {
        let slat = subsolar.lat * deg
        let slon = subsolar.lon * deg
        let s = (cos(slat) * cos(slon), cos(slat) * sin(slon), sin(slat))
        let up = abs(s.2) < 0.9 ? (0.0, 0.0, 1.0) : (1.0, 0.0, 0.0)
        let a = normalize(cross(up, s))
        let b = normalize(cross(s, a))

        var out: [GeoPoint] = []
        out.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = Double(i) / Double(steps) * 2.0 * .pi
            let ct = cos(t)
            let st = sin(t)
            let vx = a.0 * ct + b.0 * st
            let vy = a.1 * ct + b.1 * st
            let vz = a.2 * ct + b.2 * st
            out.append(GeoPoint(lat: asin(max(-1.0, min(1.0, vz))) / deg, lon: atan2(vy, vx) / deg))
        }
        return out
    }

    /// Great-circle surface distance in kilometers using the Haversine formula.
    public static func distanceKm(from a: GeoPoint, to b: GeoPoint) -> Double {
        let earthRadiusKm = 6371.0
        let dLat = (b.lat - a.lat) * deg
        let dLon = (b.lon - a.lon) * deg
        let lat1 = a.lat * deg
        let lat2 = b.lat * deg
        let sinHalfLat = sin(dLat * 0.5)
        let sinHalfLon = sin(dLon * 0.5)
        let h = sinHalfLat * sinHalfLat + cos(lat1) * cos(lat2) * sinHalfLon * sinHalfLon
        return 2.0 * earthRadiusKm * asin(min(1.0, sqrt(max(0.0, h))))
    }

    public static func formatDistanceAndFlight(km: Double, metric: Bool) -> String {
        let value = metric ? km : km * 0.621371
        let unit = metric ? "km" : "mi"
        let rounded = Int(value.rounded())
        let formattedDist = Self.groupedInt(rounded) + " " + unit
        guard km >= 350.0 else { return formattedDist }
        // Typical commercial cruise (~860 km/h) plus ~35m taxi/climb/descent overhead, rounded to nearest 15m.
        let snapped = max(15, Int((((km / 860.0) * 60.0 + 35.0) / 15.0).rounded()) * 15)
        let hours = snapped / 60
        let mins = snapped % 60
        let flight: String
        if hours == 0 {
            flight = "~\(mins)m flight"
        } else if mins > 0 {
            flight = "~\(hours)h \(mins)m flight"
        } else {
            flight = "~\(hours)h flight"
        }
        return "\(formattedDist) · \(flight)"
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

    /// Spherical linear interpolation (great-circle arc) between two coordinates.
    public static func greatCircle(from a: GeoPoint, to b: GeoPoint, steps: Int = 40) -> [GeoPoint] {
        let va = unitVector(lat: a.lat, lon: a.lon)
        let vb = unitVector(lat: b.lat, lon: b.lon)
        let dotVal = max(-1.0, min(1.0, va.0 * vb.0 + va.1 * vb.1 + va.2 * vb.2))
        let omega = acos(dotVal)
        guard omega > 1e-4 else { return [a, b] }
        let sinOmega = sin(omega)

        var out: [GeoPoint] = []
        out.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let w0 = sin((1.0 - t) * omega) / sinOmega
            let w1 = sin(t * omega) / sinOmega
            let vx = w0 * va.0 + w1 * vb.0
            let vy = w0 * va.1 + w1 * vb.1
            let vz = w0 * va.2 + w1 * vb.2
            out.append(GeoPoint(
                lat: asin(max(-1.0, min(1.0, vz))) / deg,
                lon: atan2(vy, vx) / deg
            ))
        }
        return out
    }

    /// Exact orthographic polygon of the night hemisphere clipped to the visible disc.
    public static func nightHemispherePolygon(
        subsolar: GeoPoint,
        spin: Double,
        viewLat: Double,
        radius: Double,
        terminatorPoints: [GeoPoint]? = nil,
        steps: Int = 180
    ) -> [CGPoint] {
        let subVec = unitVector(lat: subsolar.lat, lon: subsolar.lon)
        let viewVec = unitVector(lat: viewLat, lon: spin)
        let viewDotSun = viewVec.0 * subVec.0 + viewVec.1 * subVec.1 + viewVec.2 * subVec.2

        // Viewing virtually straight at noon or midnight: terminator sits on the limb.
        if viewDotSun >= 0.999 { return [] }
        if viewDotSun <= -0.999 { return discCircle(radius: radius) }

        let term = terminatorPoints ?? terminator(subsolar: subsolar, steps: steps)
        let segs = visibleSegments(points: term, spin: spin, viewLat: viewLat, radius: radius)

        let seg: [CGPoint]
        if segs.count == 2,
           let firstPt = term.first,
           project(lat: firstPt.lat, lon: firstPt.lon, spin: spin, viewLat: viewLat, radius: radius).visible {
            // Closed terminator loop started on the near side: stitch wrap-around into one arc.
            seg = segs[1] + segs[0].dropFirst()
        } else if let longest = segs.max(by: { $0.count < $1.count }), longest.count >= 2 {
            seg = longest
        } else {
            return viewDotSun < 0 ? discCircle(radius: radius) : []
        }

        let start = seg.first!
        let end = seg.last!
        let aEnd = atan2(Double(end.y), Double(end.x))
        let aStart = atan2(Double(start.y), Double(start.x))

        var dCCW = aStart - aEnd
        while dCCW <= 0 { dCCW += 2.0 * .pi }
        let dCW = dCCW - 2.0 * .pi

        // Test midpoint of CCW rim arc against the subsolar vector to pick the true night side.
        let midCCW = aEnd + dCCW * 0.5
        let p0 = viewLat * deg
        let s0 = spin * deg
        let east = (-sin(s0), cos(s0), 0.0)
        let north = (-sin(p0) * cos(s0), -sin(p0) * sin(s0), cos(p0))
        let cx = cos(midCCW)
        let cy = sin(midCCW)
        let rimVec = (
            cx * east.0 - cy * north.0,
            cx * east.1 - cy * north.1,
            cx * east.2 - cy * north.2
        )
        let dotSun = rimVec.0 * subVec.0 + rimVec.1 * subVec.1 + rimVec.2 * subVec.2
        let arcDelta = dotSun < 0 ? dCCW : dCW

        var poly = seg
        let arcSteps = max(8, Int((abs(arcDelta) / 0.08).rounded()))
        for i in 1..<arcSteps {
            let a = aEnd + arcDelta * Double(i) / Double(arcSteps)
            let px: Double = radius * cos(a)
            let py: Double = radius * sin(a)
            poly.append(CGPoint(x: px, y: py))
        }
        return poly
    }

    private static func discCircle(radius: Double, segments: Int = 72) -> [CGPoint] {
        (0..<segments).map { i in
            let a = Double(i) / Double(segments) * 2.0 * .pi
            let px: Double = radius * cos(a)
            let py: Double = radius * sin(a)
            return CGPoint(x: px, y: py)
        }
    }

    private static func unitVector(lat: Double, lon: Double) -> (Double, Double, Double) {
        let p = lat * deg
        let l = lon * deg
        return (cos(p) * cos(l), cos(p) * sin(l), sin(p))
    }

    private static func cross(_ u: (Double, Double, Double), _ v: (Double, Double, Double)) -> (Double, Double, Double) {
        (
            u.1 * v.2 - u.2 * v.1,
            u.2 * v.0 - u.0 * v.2,
            u.0 * v.1 - u.1 * v.0
        )
    }

    private static func normalize(_ v: (Double, Double, Double)) -> (Double, Double, Double) {
        let m = sqrt(v.0 * v.0 + v.1 * v.1 + v.2 * v.2)
        guard m > 0 else { return (0, 0, 1) }
        return (v.0 / m, v.1 / m, v.2 / m)
    }

    /// Fraction through the lunation: 0 new, 0.25 first quarter, 0.5 full, 0.75 last quarter.
    public static func moonPhase(at date: Date) -> Double {
        let jd = (date.timeIntervalSince1970 * 1000.0) / 86_400_000.0 + 2_440_587.5
        let p = ((jd - knownNewMoonJD) / synodicMonth).truncatingRemainder(dividingBy: 1.0)
        return p < 0 ? p + 1.0 : p
    }

    public static func moonPhaseInfo(at date: Date) -> MoonPhaseInfo {
        let p = moonPhase(at: date)
        let illum = Int(((1.0 - cos(2.0 * .pi * p)) * 50.0).rounded())
        let name: String
        switch p {
        case ..<0.03, 0.97...: name = "New Moon"
        case 0.03..<0.22: name = "Waxing Crescent"
        case 0.22..<0.28: name = "First Quarter"
        case 0.28..<0.47: name = "Waxing Gibbous"
        case 0.47..<0.53: name = "Full Moon"
        case 0.53..<0.72: name = "Waning Gibbous"
        case 0.72..<0.78: name = "Last Quarter"
        default: name = "Waning Crescent"
        }
        return MoonPhaseInfo(phase: p, illuminationPercent: illum, name: name)
    }

    public static func moonLitOutline(
        phase: Double,
        radius: Double,
        steps: Int = 24,
        southernHemisphere: Bool = false
    ) -> [CGPoint] {
        let theta = 2.0 * .pi * phase
        let squash = cos(theta)
        let northSide: Double = phase > 0.5 ? -1.0 : 1.0
        let side = southernHemisphere ? -northSide : northSide
        var out: [CGPoint] = []
        out.reserveCapacity((steps + 1) * 2)
        for i in 0...steps {
            let t = .pi * Double(i) / Double(steps)
            let px: Double = side * radius * sin(t)
            let py: Double = -radius * cos(t)
            out.append(CGPoint(x: px, y: py))
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let t = .pi * Double(i) / Double(steps)
            let px: Double = side * radius * squash * sin(t)
            let py: Double = -radius * cos(t)
            out.append(CGPoint(x: px, y: py))
        }
        return out
    }

    // MARK: - Disc clipping

    public static func decimateRing(_ ring: [Double], keepEvery: Int = 2, minPoints: Int = 8) -> [Double] {
        let n = ring.count / 2
        guard keepEvery >= 2, n > minPoints else { return ring }
        var out: [Double] = []
        out.reserveCapacity((n / keepEvery + 2) * 2)
        var i = 0
        while i < n {
            out.append(ring[i * 2])
            out.append(ring[i * 2 + 1])
            i += keepEvery
        }
        let last = (n - 1) * 2
        if out.count >= 2 && (out[out.count - 2] != ring[last] || out[out.count - 1] != ring[last + 1]) {
            out.append(ring[last])
            out.append(ring[last + 1])
        }
        return out
    }

    public static func limbCrossing(
        from a: GeoPoint,
        to b: GeoPoint,
        spin: Double,
        viewLat: Double,
        radius: Double
    ) -> ProjectedPoint? {
        if abs(b.lon - a.lon) > 180.0 { return nil }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<8 {
            let m = (lo + hi) * 0.5
            let p = project(
                lat: a.lat + (b.lat - a.lat) * m,
                lon: a.lon + (b.lon - a.lon) * m,
                spin: spin,
                viewLat: viewLat,
                radius: radius
            )
            if p.visible { lo = m } else { hi = m }
        }
        return project(
            lat: a.lat + (b.lat - a.lat) * lo,
            lon: a.lon + (b.lon - a.lon) * lo,
            spin: spin,
            viewLat: viewLat,
            radius: radius
        )
    }

    public static func visibleSegments(
        flatLine: [Double],
        spin: Double,
        viewLat: Double,
        radius: Double
    ) -> [[CGPoint]] {
        let count = flatLine.count / 2
        guard count >= 2 else { return [] }
        var pts: [GeoPoint] = []
        pts.reserveCapacity(count)
        for i in 0..<count {
            pts.append(GeoPoint(lat: flatLine[i * 2 + 1], lon: flatLine[i * 2]))
        }
        return visibleSegments(points: pts, spin: spin, viewLat: viewLat, radius: radius)
    }

    public static func visibleSegments(
        points: [GeoPoint],
        spin: Double,
        viewLat: Double,
        radius: Double
    ) -> [[CGPoint]] {
        var out: [[CGPoint]] = []
        var run: [CGPoint] = []
        var prev: GeoPoint?
        var prevVis = false

        func flush() {
            if run.count > 1 { out.append(run) }
            run.removeAll(keepingCapacity: true)
        }

        for pt in points {
            let p = project(lat: pt.lat, lon: pt.lon, spin: spin, viewLat: viewLat, radius: radius)
            if p.visible {
                if run.isEmpty, let prev, !prevVis,
                   let enter = limbCrossing(from: pt, to: prev, spin: spin, viewLat: viewLat, radius: radius) {
                    run.append(enter.cgPoint)
                }
                run.append(p.cgPoint)
            } else {
                if !run.isEmpty, let prev,
                   let exit = limbCrossing(from: prev, to: pt, spin: spin, viewLat: viewLat, radius: radius) {
                    run.append(exit.cgPoint)
                }
                flush()
            }
            prev = pt
            prevVis = p.visible
        }
        flush()
        return out
    }

    /// Clips a flat `[lon, lat, ...]` coastline ring to the visible hemisphere along the limb.
    public static func clipRingToDisc(
        ring: [Double],
        spin: Double,
        viewLat: Double,
        radius: Double
    ) -> [CGPoint] {
        let count = ring.count / 2
        guard count >= 3 else { return [] }

        var out: [(point: ProjectedPoint, limb: Bool)] = []
        out.reserveCapacity(count)

        let first = GeoPoint(lat: ring[1], lon: ring[0])
        let firstProj = project(lat: first.lat, lon: first.lon, spin: spin, viewLat: viewLat, radius: radius)
        var a = first
        var pa = firstProj

        for i in 0..<count {
            let nextI = i + 1
            let b: GeoPoint
            let pb: ProjectedPoint
            if nextI < count {
                b = GeoPoint(lat: ring[nextI * 2 + 1], lon: ring[nextI * 2])
                pb = project(lat: b.lat, lon: b.lon, spin: spin, viewLat: viewLat, radius: radius)
            } else {
                b = first
                pb = firstProj
            }
            if pa.visible && pb.visible {
                out.append((pb, false))
            } else if pa.visible {
                if let ex = limbCrossing(from: a, to: b, spin: spin, viewLat: viewLat, radius: radius) {
                    out.append((ex, true))
                }
            } else if pb.visible {
                if let en = limbCrossing(from: b, to: a, spin: spin, viewLat: viewLat, radius: radius) {
                    out.append((en, true))
                }
                out.append((pb, false))
            }
            a = b
            pa = pb
        }

        guard out.count >= 3 else { return [] }

        var res: [CGPoint] = []
        res.reserveCapacity(out.count + 16)
        for j in 0..<out.count {
            res.append(out[j].point.cgPoint)
            let nx = out[(j + 1) % out.count]
            if !out[j].limb || !nx.limb { continue }
            let a0 = atan2(out[j].point.y, out[j].point.x)
            let a1 = atan2(nx.point.y, nx.point.x)
            var d = a1 - a0
            while d > .pi { d -= 2.0 * .pi }
            while d < -.pi { d += 2.0 * .pi }
            let steps = max(1, Int((abs(d) / 0.15).rounded()))
            if steps > 1 {
                for t in 1..<steps {
                    let a = a0 + d * Double(t) / Double(steps)
                    let px: Double = radius * cos(a)
                    let py: Double = radius * sin(a)
                    res.append(CGPoint(x: px, y: py))
                }
            }
        }
        return res
    }

    // MARK: - Sunrise / Sunset (Sun.js)

    public static func solarNoon(lon: Double, near date: Date) -> Date {
        var t = date.timeIntervalSince1970 * 1000.0
        for _ in 0..<3 {
            let sub = subsolarPoint(at: Date(timeIntervalSince1970: t / 1000.0))
            t += wrap180(sub.lon - lon) / 15.0 * 3_600_000.0
        }
        return Date(timeIntervalSince1970: t / 1000.0)
    }

    public static func localMidnight(for date: Date, offsetMinutes: Int) -> Date {
        let ms = date.timeIntervalSince1970 * 1000.0
        let local = ms + Double(offsetMinutes) * 60_000.0
        let midnightMs = floor(local / 86_400_000.0) * 86_400_000.0 - Double(offsetMinutes) * 60_000.0
        return Date(timeIntervalSince1970: midnightMs / 1000.0)
    }

    public static func sunTimes(
        lat: Double,
        lon: Double,
        date: Date,
        offsetMinutes: Int
    ) -> SunTimes {
        let midnight = localMidnight(for: date, offsetMinutes: offsetMinutes)
        let noon = solarNoon(lon: lon, near: midnight.addingTimeInterval(43_200.0))
        let dec = subsolarPoint(at: noon).lat

        let cosH = (sin(horizonDegrees * deg) - sin(lat * deg) * sin(dec * deg))
            / (cos(lat * deg) * cos(dec * deg))

        if cosH <= -1.0 {
            return SunTimes(
                kind: .midnightSun,
                noon: noon,
                rise: nil,
                set: nil,
                riseMinutes: nil,
                setMinutes: nil,
                dayMinutes: 1440.0
            )
        }
        if cosH >= 1.0 {
            return SunTimes(
                kind: .polarNight,
                noon: noon,
                rise: nil,
                set: nil,
                riseMinutes: nil,
                setMinutes: nil,
                dayMinutes: 0.0
            )
        }

        let halfDaySec = acos(cosH) / deg / 15.0 * 3600.0
        let rise = noon.addingTimeInterval(-halfDaySec)
        let set = noon.addingTimeInterval(halfDaySec)
        return SunTimes(
            kind: .normal,
            noon: noon,
            rise: rise,
            set: set,
            riseMinutes: rise.timeIntervalSince(midnight) / 60.0,
            setMinutes: set.timeIntervalSince(midnight) / 60.0,
            dayMinutes: set.timeIntervalSince(rise) / 60.0
        )
    }

    public static func litSpans(for times: SunTimes) -> [LitSpan] {
        switch times.kind {
        case .polarNight:
            return []
        case .midnightSun:
            return [LitSpan(x0: 0, x1: 1)]
        case .normal:
            guard let rise = times.riseMinutes, let set = times.setMinutes else { return [] }
            var out: [LitSpan] = []
            for shift in [-1440.0, 0.0, 1440.0] {
                let a = max(0.0, min(1440.0, rise + shift))
                let b = max(0.0, min(1440.0, set + shift))
                if b > a {
                    out.append(LitSpan(x0: a / 1440.0, x1: b / 1440.0))
                }
            }
            return out
        }
    }

    public static func litAt(times: SunTimes, minutes: Double) -> Bool {
        switch times.kind {
        case .midnightSun: return true
        case .polarNight: return false
        case .normal:
            guard let rise = times.riseMinutes, let set = times.setMinutes else { return false }
            for shift in [-1440.0, 0.0, 1440.0] {
                if minutes >= rise + shift && minutes < set + shift { return true }
            }
            return false
        }
    }

    // MARK: - City declutter & label layout

    public static func declutter(_ points: [DeclutterCandidate], minDist: Double) -> [DeclutterCandidate] {
        var kept: [DeclutterCandidate] = []
        for p in points {
            if p.keep {
                kept.append(p)
                continue
            }
            let clash = kept.contains { hypot(p.x - $0.x, p.y - $0.y) < minDist }
            if !clash { kept.append(p) }
        }
        return kept
    }

    public static func layoutLabels(
        _ candidates: [LabelCandidate],
        charWidth: Double,
        lineHeight: Double,
        limit: Int,
        gap: Double = 6.0,
        discRadius: Double
    ) -> [PlacedLabel] {
        let sorted = candidates.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.cosc > b.cosc
        }

        let limitR = discRadius - 4.0
        func insideDisc(_ box: CGRect) -> Bool {
            let corners = [
                CGPoint(x: box.minX, y: box.minY),
                CGPoint(x: box.maxX, y: box.minY),
                CGPoint(x: box.minX, y: box.maxY),
                CGPoint(x: box.maxX, y: box.maxY)
            ]
            return corners.allSatisfy { hypot($0.x, $0.y) <= limitR }
        }

        // Small dot-exclusion rects so labels try not to sit directly over another city's pin.
        let dotRects: [(index: Int, rect: CGRect)] = sorted.map {
            ($0.index, CGRect(x: $0.x - 4.5, y: $0.y - 4.5, width: 9.0, height: 9.0))
        }

        var placed: [PlacedLabel] = []
        for c in sorted {
            let w = Double(c.name.count) * charWidth
            let options: [CGRect] = [
                CGRect(x: c.x + gap, y: c.y - lineHeight / 2.0, width: w, height: lineHeight),
                CGRect(x: c.x - gap - w, y: c.y - lineHeight / 2.0, width: w, height: lineHeight),
                CGRect(x: c.x - w / 2.0, y: c.y + 6.5, width: w, height: lineHeight),
                CGRect(x: c.x - w / 2.0, y: c.y - lineHeight - 6.5, width: w, height: lineHeight)
            ]

            // First pass avoids other pins; second pass allows pin overlap so key cities stay labeled.
            var chosen: CGRect?
            for strictDots in [true, false] {
                for box in options {
                    guard insideDisc(box) else { continue }
                    if placed.contains(where: { $0.box.intersects(box) }) { continue }
                    if strictDots && dotRects.contains(where: { $0.index != c.index && $0.rect.intersects(box) }) {
                        continue
                    }
                    chosen = box
                    break
                }
                if chosen != nil { break }
            }

            if let box = chosen {
                placed.append(PlacedLabel(index: c.index, box: box))
                if placed.count >= limit { break }
            }
        }
        return placed
    }
}
