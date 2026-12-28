import AppKit
import ElsewhenCore
import SwiftUI

/// Drawn orthographic mini-globe for the hero header and menu bar.
/// Faithfully ports Elsewhen's MiniGlobe.qml.
struct MiniGlobeView: View, Animatable {
    var spin: Double
    var bold: Bool = false
    var showMarker: Bool = false
    var markerLat: Double = 0
    var markerLon: Double = 0
    var accentColor: Color = .accentColor
    var landRings: [[Double]] = WorldDataset.shared.landCoarseRings

    var animatableData: Double {
        get { spin }
        set { spin = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2.0 - 1.0
            guard r > 0 else { return }
            let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
            let showLand = size.width >= 20

            let discRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            let discPath = Path(ellipseIn: discRect)

            // Ocean fill
            ctx.fill(discPath, with: .color(.primary.opacity(bold ? 0.14 : 0.11)))

            // Clipped interior
            ctx.drawLayer { layer in
                layer.clip(to: discPath)
                layer.translateBy(x: center.x, y: center.y)

                // Graticule (full 360° meridians every 90° + equator)
                var grat = Path()
                for lon in stride(from: -180.0, to: 180.0, by: 90.0) {
                    var pts: [GeoPoint] = []
                    for lat in stride(from: -90.0, through: 90.0, by: 6.0) {
                        pts.append(GeoPoint(lat: lat, lon: lon))
                    }
                    addSegments(to: &grat, pts: pts, spin: spin, radius: r)
                }
                var eq: [GeoPoint] = []
                for lon in stride(from: -180.0, through: 180.0, by: 6.0) {
                    eq.append(GeoPoint(lat: 0, lon: lon))
                }
                addSegments(to: &grat, pts: eq, spin: spin, radius: r)

                let lineW = max(0.8, r * (bold ? 0.055 : 0.045))
                layer.stroke(
                    grat,
                    with: .color(.primary.opacity(showLand ? (bold ? 0.36 : 0.28) : 0.78)),
                    lineWidth: lineW
                )

                // Major landmasses
                if showLand && !landRings.isEmpty {
                    var landPath = Path()
                    for ring in landRings where ring.count >= 40 {
                        let poly = SolarMath.clipRingToDisc(ring: ring, spin: spin, viewLat: 0, radius: r)
                        guard poly.count >= 3 else { continue }
                        landPath.move(to: poly[0])
                        for pt in poly.dropFirst() { landPath.addLine(to: pt) }
                        landPath.closeSubpath()
                    }
                    layer.fill(landPath, with: .color(.primary.opacity(bold ? 0.92 : 0.80)))
                }

                // "You are here" marker when on near hemisphere
                if showMarker {
                    let mp = SolarMath.project(lat: markerLat, lon: markerLon, spin: spin, viewLat: 0, radius: r)
                    if mp.visible {
                        let mr = max(1.8, r * 0.14)
                        let markerRect = CGRect(x: mp.x - mr, y: mp.y - mr, width: mr * 2, height: mr * 2)
                        let markerPath = Path(ellipseIn: markerRect)
                        layer.fill(markerPath, with: .color(accentColor))
                        layer.stroke(markerPath, with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.85)), lineWidth: max(0.9, r * 0.05))
                    }
                }
            }

            // Rim stroke
            ctx.stroke(discPath, with: .color(.primary.opacity(bold ? 0.45 : 0.35)), lineWidth: max(0.9, r * 0.055))
        }
    }

    private func addSegments(to path: inout Path, pts: [GeoPoint], spin: Double, radius: Double) {
        let segs = SolarMath.visibleSegments(points: pts, spin: spin, viewLat: 0, radius: radius)
        for seg in segs where seg.count > 1 {
            path.move(to: seg[0])
            for pt in seg.dropFirst() { path.addLine(to: pt) }
        }
    }
}

/// Real-phase moon dot for nighttime markers on strips and globe footer.
struct MoonDotView: View {
    var phase: Double
    var color: Color = .primary
    var southernHemisphere: Bool = false

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2.0
            guard r > 0 else { return }
            let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)

            let full = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.fill(full, with: .color(color.opacity(0.22)))

            let outline = SolarMath.moonLitOutline(
                phase: phase,
                radius: r,
                steps: 24,
                southernHemisphere: southernHemisphere
            )
            guard outline.count > 2 else { return }
            var lit = Path()
            lit.move(to: CGPoint(x: center.x + outline[0].x, y: center.y + outline[0].y))
            for pt in outline.dropFirst() {
                lit.addLine(to: CGPoint(x: center.x + pt.x, y: center.y + pt.y))
            }
            lit.closeSubpath()
            ctx.fill(lit, with: .color(color))
        }
    }
}

/// Renders a crisp Retina template NSImage of the tilted mini-globe for macOS NSStatusItem.
enum MenuBarGlobeRenderer {
    static func renderTemplateImage(spin: Double, size: CGFloat = 17) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let cx = rect.midX
            let cy = rect.midY
            let r = min(rect.width, rect.height) / 2.0 - 2.1

            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: CGFloat(SolarMath.axialTilt * SolarMath.deg))

            let disc = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)

            // Subtle 23.4° axial tilt pole ticks so the Earth's lean reads cleanly at 17pt
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(1.15)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 0, y: -(r + 1.5)))
            ctx.addLine(to: CGPoint(x: 0, y: -r))
            ctx.move(to: CGPoint(x: 0, y: r))
            ctx.addLine(to: CGPoint(x: 0, y: r + 1.5))
            ctx.strokePath()

            // Outer rim
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1.15)
            ctx.strokeEllipse(in: disc)

            // Clip to sphere interior
            ctx.addEllipse(in: disc)
            ctx.clip()

            // Subtle meridians every 90° around the globe + equator
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.38).cgColor)
            ctx.setLineWidth(0.75)
            for lon in stride(from: -180.0, to: 180.0, by: 90.0) {
                var pts: [GeoPoint] = []
                for lat in stride(from: -90.0, through: 90.0, by: 10.0) {
                    pts.append(GeoPoint(lat: lat, lon: lon))
                }
                strokeSegments(ctx: ctx, pts: pts, spin: spin, radius: Double(r))
            }
            var eq: [GeoPoint] = []
            for lon in stride(from: -180.0, through: 180.0, by: 10.0) {
                eq.append(GeoPoint(lat: 0, lon: lon))
            }
            strokeSegments(ctx: ctx, pts: eq, spin: spin, radius: Double(r))

            // Major continents filled solid so the icon reads unmistakably as Earth at 17pt
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.92).cgColor)
            for ring in WorldDataset.shared.landCoarseRings where ring.count >= 24 {
                let poly = SolarMath.clipRingToDisc(ring: ring, spin: spin, viewLat: 10, radius: Double(r))
                guard poly.count >= 3 else { continue }
                ctx.beginPath()
                ctx.move(to: poly[0])
                for pt in poly.dropFirst() { ctx.addLine(to: pt) }
                ctx.closePath()
                ctx.fillPath()
            }

            ctx.restoreGState()
            return true
        }
        img.isTemplate = true
        return img
    }

    private static func strokeSegments(ctx: CGContext, pts: [GeoPoint], spin: Double, radius: Double) {
        let segs = SolarMath.visibleSegments(points: pts, spin: spin, viewLat: 10, radius: radius)
        for seg in segs where seg.count > 1 {
            ctx.beginPath()
            ctx.move(to: seg[0])
            for pt in seg.dropFirst() { ctx.addLine(to: pt) }
            ctx.strokePath()
        }
    }
}
