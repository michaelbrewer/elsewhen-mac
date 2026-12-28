import CoreGraphics
import Foundation

public struct RowKnockTransform: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let rotationDegrees: Double
    public let scale: Double
}

public struct ArcCharPlacement: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let rotationDegrees: Double
}

public struct ArcTextResult: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let chars: [ArcCharPlacement]
}

/// Pure animation physics for Elsewhen's list-to-globe domino tumble and arched hero caption.
/// Ported from Elsewhen's MIT-licensed Model.js and Arc.js.
public enum TransitionMath {
    private static let knockStagger = 0.09
    private static let knockMaxLead = 0.50
    private static let knockTiltDeg = 14.0
    private static let knockShrinkFactor = 0.16

    public static func easeOutQuart(_ t: Double) -> Double {
        let clamped = max(0.0, min(1.0, t))
        return 1.0 - pow(1.0 - clamped, 4.0)
    }

    public static func easeInOutCubic(_ t: Double) -> Double {
        let x = max(0.0, min(1.0, t))
        return x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
    }

    /// Staggered domino knock physics: upper rows break away first, alternating left/right with gravity fall.
    public static func rowKnock(
        index: Int,
        zoom: Double,
        throwX: Double = 88.0,
        fall: Double = 540.0
    ) -> RowKnockTransform {
        let lead = min(knockMaxLead, Double(index) * knockStagger)
        let p = max(0.0, min(1.0, (zoom - lead) / (1.0 - lead)))
        let side: Double = index % 2 == 0 ? -1.0 : 1.0
        return RowKnockTransform(
            x: p * side * throwX,
            y: p * p * fall,
            rotationDegrees: p * side * knockTiltDeg,
            scale: 1.0 - knockShrinkFactor * p
        )
    }

    /// Shallow circular arc text layout (`Arc.js`): bends ends down by `rise` pixels around the middle.
    public static func layoutArcText(widths: [Double], rise: Double) -> ArcTextResult {
        let total = widths.reduce(0.0, +)
        guard total > 0, rise > 0 else {
            var x = 0.0
            let chars = widths.map { w -> ArcCharPlacement in
                defer { x += w }
                return ArcCharPlacement(x: x, y: 0, rotationDegrees: 0)
            }
            return ArcTextResult(width: total, height: 0, chars: chars)
        }

        let sag = min(rise, total / 4.0)
        let radius = (total * total) / (8.0 * sag)
        let halfAngle = total / (2.0 * radius)
        let maxDrop = radius * (1.0 - cos(halfAngle))
        let chordWidth = 2.0 * radius * sin(halfAngle)

        var travelled = 0.0
        var left = 0.0
        var right = chordWidth
        var placements: [ArcCharPlacement] = []
        placements.reserveCapacity(widths.count)

        for w in widths {
            let angle = (travelled + w / 2.0 - total / 2.0) / radius
            let drop = radius * (1.0 - cos(angle))
            let x = chordWidth / 2.0 + radius * sin(angle) - w / 2.0
            placements.append(ArcCharPlacement(
                x: x,
                y: drop,
                rotationDegrees: angle * 180.0 / .pi
            ))
            left = min(left, x)
            right = max(right, x + w)
            travelled += w
        }

        let shifted = placements.map {
            ArcCharPlacement(x: $0.x - left, y: $0.y, rotationDegrees: $0.rotationDegrees)
        }
        return ArcTextResult(width: right - left, height: maxDrop, chars: shifted)
    }
}
