import AppKit
import ElsewhenCore
import SwiftUI

/// 24-hour solar daylight strip: midnight to midnight, lit daylight spans,
/// live sun/moon marker, sunrise/sunset hints on hover, and drag-to-scrub across all clocks.
struct DaylightStripView: View {
    private enum SunMark: Equatable {
        case rise
        case set
    }

    let date: Date
    let timeZone: TimeZone
    let lat: Double?
    let lon: Double?
    let moonInfo: MoonPhaseInfo
    let hour24: Bool
    let rowHovered: Bool
    let currentScrubMinutes: Double
    let onScrubDelta: (Double) -> Void

    @State private var isDragging = false
    @State private var dragDayStartScrub: Double? = nil
    @State private var shownSunMark: SunMark? = nil
    @State private var moonHovered = false

    static let daylightGold = Color(red: 0.90, green: 0.78, blue: 0.21) // #E5C736

    private var offsetMinutes: Int {
        ClockMath.offsetMinutes(at: date, timeZone: timeZone)
    }

    private var progress: Double {
        ClockMath.dayProgress(at: date, timeZone: timeZone)
    }

    private var sunTimes: SunTimes? {
        guard let lat, let lon else { return nil }
        return SolarMath.sunTimes(lat: lat, lon: lon, date: date, offsetMinutes: offsetMinutes)
    }

    private var litSpans: [LitSpan] {
        if let sunTimes {
            return SolarMath.litSpans(for: sunTimes)
        }
        return [LitSpan(x0: 6.0 / 24.0, x1: 18.0 / 24.0)]
    }

    private var isLitNow: Bool {
        if let sunTimes {
            return SolarMath.litAt(times: sunTimes, minutes: progress * 1440.0)
        }
        return progress >= 0.25 && progress < 0.75
    }

    private func normalizedMinute(_ raw: Double) -> Double {
        let m = raw.truncatingRemainder(dividingBy: 1440.0)
        return m < 0 ? m + 1440.0 : m
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let trackH: CGFloat = 3
            let markerSize: CGFloat = 10
            let markerX = max(markerSize / 2, min(width - markerSize / 2, width * progress))

            let riseNorm = sunTimes?.kind == .normal ? sunTimes?.riseMinutes.map(normalizedMinute) : nil
            let setNorm = sunTimes?.kind == .normal ? sunTimes?.setMinutes.map(normalizedMinute) : nil

            ZStack(alignment: .leading) {
                // Full 24h night track
                Capsule()
                    .fill(Color.primary.opacity(0.11))
                    .frame(height: trackH)

                // Real solar daylight span(s)
                ForEach(Array(litSpans.enumerated()), id: \.offset) { _, span in
                    let x0 = width * span.x0
                    let spanW = max(1, width * (span.x1 - span.x0))
                    Capsule()
                        .fill(Color.primary.opacity(0.30))
                        .frame(width: spanW, height: trackH)
                        .offset(x: x0)
                }

                // Now marker: gold sun by day, hemisphere-accurate real moon phase by night
                Group {
                    if isLitNow {
                        Circle()
                            .fill(Self.daylightGold)
                            .shadow(color: Self.daylightGold.opacity(0.45), radius: 2, y: 0)
                            .frame(width: markerSize, height: markerSize)
                    } else {
                        MoonDotView(
                            phase: moonInfo.phase,
                            color: .primary,
                            southernHemisphere: (lat ?? 0) < 0
                        )
                        .frame(width: markerSize, height: markerSize)
                        .padding(4)
                        .contentShape(Circle())
                        .onHover { over in
                            moonHovered = over
                        }
                    }
                }
                .position(x: markerX, y: geo.size.height / 2)
                .animation(isDragging ? nil : .easeOut(duration: 0.28), value: markerX)

                // Sunrise & sunset micro-markers while hovered (sized before .position so hit boxes stay local)
                if rowHovered {
                    if let riseM = riseNorm {
                        sunEventArrow(
                            mark: .rise,
                            symbol: "↑",
                            fraction: riseM / 1440.0,
                            width: width,
                            markerX: markerX
                        )
                    }
                    if let setM = setNorm {
                        sunEventArrow(
                            mark: .set,
                            symbol: "↓",
                            fraction: setM / 1440.0,
                            width: width,
                            markerX: markerX
                        )
                    }
                }
            }
            .overlay {
                if rowHovered, let mark = shownSunMark {
                    let minute = mark == .rise ? riseNorm : setNorm
                    if let minute {
                        let arrowX = arrowPositionX(fraction: minute / 1440.0, width: width, rising: mark == .rise)
                        let symbol = mark == .rise ? "↑" : "↓"
                        Text("\(symbol) \(ClockMath.formatMinuteOfDay(minute, hour24: hour24))")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
                            .fixedSize()
                            .position(x: max(38, min(width - 38, arrowX)), y: -6)
                            .allowsHitTesting(false)
                    }
                } else if moonHovered && !isLitNow && !isDragging {
                    Text(moonInfo.label)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
                        .fixedSize()
                        .position(x: max(62, min(width - 62, markerX)), y: -6)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.set()
                } else {
                    NSCursor.arrow.set()
                    shownSunMark = nil
                    moonHovered = false
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragDayStartScrub == nil {
                            let curLocalMin = ClockMath.minuteOfDay(at: date, timeZone: timeZone)
                            dragDayStartScrub = currentScrubMinutes - curLocalMin
                        }
                        isDragging = true
                        let frac = max(0, min(1, value.location.x / width))
                        let delta = ClockMath.scrubDeltaMinutes(
                            targetFraction: frac,
                            cityDisplayedMinutes: 0,
                            currentScrubMinutes: dragDayStartScrub ?? currentScrubMinutes
                        )
                        onScrubDelta(delta)
                    }
                    .onEnded { _ in
                        isDragging = false
                        dragDayStartScrub = nil
                    }
            )
        }
        .frame(height: 18)
    }

    private func arrowPositionX(fraction: Double, width: CGFloat, rising: Bool) -> CGFloat {
        let raw = width * fraction + (rising ? -9 : 9)
        return max(8, min(width - 8, raw))
    }

    @ViewBuilder
    private func sunEventArrow(
        mark: SunMark,
        symbol: String,
        fraction: Double,
        width: CGFloat,
        markerX: CGFloat
    ) -> some View {
        let clampedX = arrowPositionX(fraction: fraction, width: width, rising: mark == .rise)
        let covered = abs(markerX - clampedX) < 11

        if !covered {
            Text(symbol)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(shownSunMark == mark ? Color.primary : Color.secondary.opacity(0.75))
                .offset(y: mark == .rise ? -2 : 2)
                .frame(width: 16, height: 18)
                .contentShape(Rectangle())
                .onHover { over in
                    shownSunMark = over ? mark : (shownSunMark == mark ? nil : shownSunMark)
                }
                .position(x: clampedX, y: 9)
        }
    }
}
