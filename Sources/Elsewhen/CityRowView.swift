import ElsewhenCore
import SwiftUI

struct CityRowView: View {
    let item: DisplayCityItem
    @ObservedObject var store: ElsewhenStore
    let isFocused: Bool
    let onFocus: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var city: TrackedCity { item.city }
    private var tz: TimeZone { city.timeZone }
    private var date: Date { store.effectiveNow }
    private var phase: DayPhase { ClockMath.dayPhase(at: date, lat: city.lat, lon: city.lon, timeZone: tz) }
    private var timeParts: (digits: String, meridiem: String) {
        ClockMath.formatTime(at: date, timeZone: tz, hour24: store.hour24)
    }
    private var dateLabel: String {
        ClockMath.formatDateLabel(at: date, timeZone: tz)
    }
    private var dayDiff: String {
        ClockMath.dayDiffLabel(at: date, zone: tz, referenceZone: store.referenceCity.timeZone)
    }
    private var dstNotice: String? {
        ClockMath.upcomingDSTNotice(for: tz, at: date)
    }
    private var localGreeting: LocalGreeting {
        LocalGreetings.shared.greeting(forZoneID: city.zoneID, at: date)
    }
    private var offsetText: String {
        store.offsetLabel(
            forZoneID: city.zoneID,
            isCurrent: store.isReference(isCurrentLocation: item.isCurrentLocation, isHome: item.isHome)
        )
    }
    private var tzAbbreviation: String {
        store.timeZoneAbbreviation(forZoneID: city.zoneID)
    }
    private var weatherSnapshot: WeatherSnapshot? {
        guard store.showWeather else { return nil }
        return store.weatherFor(city)?.snapshot(at: date, isScrubbed: store.scrubMinutes != 0)
    }

    /// Opaque phase-tinted surface so knocked-aside rows cleanly overlap one another like physical cards.
    private var opaqueCardColor: Color {
        let weight: Double = {
            let phaseBase: Double = switch phase {
            case .day: 0.105
            case .twilight: 0.072
            case .night: 0.038
            }
            let base = item.isCurrentLocation ? max(phaseBase, 0.115) : phaseBase
            if isFocused { return 0.155 }
            return isHovered ? base + 0.045 : base
        }()
        if colorScheme == .dark {
            let baseR = 0.11, baseG = 0.115, baseB = 0.13
            return Color(
                red: baseR + (1.0 - baseR) * weight,
                green: baseG + (1.0 - baseG) * weight,
                blue: baseB + (1.0 - baseB) * weight
            )
        } else {
            let base = 0.965
            return Color(white: base - weight * 0.42)
        }
    }

    private var borderColor: Color {
        if isFocused { return Color.accentColor.opacity(0.65) }
        if item.isCurrentLocation { return Color.accentColor.opacity(isHovered ? 0.65 : 0.48) }
        if item.isHome { return Color.primary.opacity(isHovered ? 0.18 : 0.12) }
        return Color.primary.opacity(isHovered ? 0.12 : 0.06)
    }

    private var borderWidth: CGFloat {
        if isFocused { return 1.2 }
        if item.isCurrentLocation { return 1.1 }
        if item.isHome { return 0.7 }
        return 0.6
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                // Left column: city name + date/day diff
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if item.isCurrentLocation || item.isHome {
                            HStack(spacing: 3.5) {
                                if item.isCurrentLocation {
                                    Image(systemName: "location.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                if item.isHome {
                                    Image(systemName: "house.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(item.isCurrentLocation ? Color.secondary : Color.accentColor.opacity(0.9))
                                }
                            }
                        }

                        Text(city.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if item.canPin && city.pinnedInMenuBar {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color.accentColor.opacity(0.85))
                                .help("Pinned in menu bar")
                        }

                        if let weather = weatherSnapshot {
                            Spacer(minLength: 4)
                            HStack(spacing: 3) {
                                Button {
                                    store.toggleTempUnit()
                                } label: {
                                    Text(ClockMath.formatTemperature(celsius: weather.celsius, unit: store.tempUnit))
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .italic(weather.isForecast)
                                        .foregroundStyle(weather.isForecast ? Color.accentColor.opacity(0.90) : Color.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(weatherHelpText(for: weather))

                                if let kind = weather.kind {
                                    Image(systemName: weatherSymbol(for: kind))
                                        .font(.system(size: 11))
                                        .foregroundStyle(weatherColor(for: kind))
                                }
                            }
                        }
                    }

                    ZStack(alignment: .leading) {
                        HStack(spacing: 4) {
                            if let role = item.roleLabel {
                                Text(role)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(item.isCurrentLocation ? Color.accentColor.opacity(0.95) : Color.primary.opacity(0.78))
                                    .lineLimit(1)
                                Text("·")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }

                            Text(dateLabel)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            if !dayDiff.isEmpty {
                                Text("·")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                Text(dayDiff)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.primary.opacity(0.8))
                                    .lineLimit(1)
                            }

                            if let dst = dstNotice {
                                Text(dst)
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Color.orange)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                        }
                        .opacity(isHovered ? 0 : 1)

                        HStack(spacing: 4) {
                            Text(localGreeting.text)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.88))
                                .lineLimit(1)

                            if !localGreeting.roman.isEmpty {
                                Text(localGreeting.roman)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                        .opacity(isHovered ? 1 : 0)
                    }
                    .animation(.easeOut(duration: 0.14), value: isHovered)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Right column: time + offset
                VStack(alignment: .trailing, spacing: 1) {
                    Button {
                        store.toggleHour24()
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(timeParts.digits)
                                .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.primary)
                            if !timeParts.meridiem.isEmpty {
                                Text(timeParts.meridiem)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Click to toggle 12h / 24h")

                    Button {
                        store.toggleOffsetMode()
                    } label: {
                        HStack(spacing: 4) {
                            if !tzAbbreviation.isEmpty {
                                Text(tzAbbreviation)
                                    .foregroundStyle(.secondary.opacity(0.85))
                            }
                            Text(offsetText)
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                    }
                    .buttonStyle(.plain)
                    .help("Click to toggle Relative / UTC")
                }
                .frame(minWidth: 86, alignment: .trailing)
            }

            DaylightStripView(
                date: date,
                timeZone: tz,
                lat: city.lat,
                lon: city.lon,
                moonInfo: store.moonPhaseInfo,
                hour24: store.hour24,
                rowHovered: isHovered,
                currentScrubMinutes: store.scrubMinutes,
                onScrubDelta: { delta in
                    store.scrubMinutes = delta
                }
            )
        }
        .padding(.horizontal, 13)
        .padding(.top, 11)
        .padding(.bottom, 7)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(opaqueCardColor)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 5, y: 2)
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(borderColor, lineWidth: borderWidth)
        )
        .overlay(alignment: .topTrailing) {
            if isHovered {
                HStack(spacing: 4) {
                    if store.showInterestingFacts {
                        Button {
                            store.inspect(tracked: city)
                        } label: {
                            Image(systemName: "info")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 18, height: 18)
                                .background(.regularMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.primary.opacity(0.14), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .help("City facts & solar details (I)")
                    }

                    if item.canPin {
                        Button {
                            store.togglePinnedInMenuBar(city)
                        } label: {
                            Image(systemName: city.pinnedInMenuBar ? "pin.fill" : "pin")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(city.pinnedInMenuBar ? Color.accentColor : Color.secondary)
                                .frame(width: 18, height: 18)
                                .background(.regularMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.primary.opacity(0.14), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .help(city.pinnedInMenuBar ? "Unpin from menu bar" : "Pin mini clock in menu bar (max 2)")
                    }

                    if item.canRemove {
                        Button(action: onRemove) {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 18, height: 18)
                                .background(.regularMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.primary.opacity(0.14), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(city.name)")
                    }
                }
                .offset(x: 2, y: -4)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture {
            onFocus()
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    private func weatherHelpText(for weather: WeatherSnapshot) -> String {
        guard weather.isForecast else { return "Click to toggle °F / °C" }
        let kindLabel = store.scrubMinutes > 0 ? "Forecast" : "Past weather"
        let clock = ClockMath.formatClockString(at: date, timeZone: tz, hour24: store.hour24)
        return "\(kindLabel) for \(dateLabel) \(clock) · Click to toggle °F / °C"
    }

    private func weatherSymbol(for kind: WeatherKind) -> String {
        if phase == .night {
            switch kind {
            case .sunny: return "moon.stars.fill"
            case .partly: return "cloud.moon.fill"
            default: return kind.symbolName
            }
        }
        return kind.symbolName
    }

    private func weatherColor(for kind: WeatherKind) -> Color {
        if phase == .night && (kind == .sunny || kind == .partly) {
            return Color.indigo.opacity(0.75)
        }
        switch kind {
        case .sunny: return DaylightStripView.daylightGold
        case .partly: return Color.orange.opacity(0.85)
        case .cloudy: return .secondary
        case .rain: return Color.blue.opacity(0.8)
        case .snow: return Color.cyan.opacity(0.85)
        }
    }
}
