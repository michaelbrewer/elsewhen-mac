import AppKit
import ElsewhenCore
import SwiftUI

/// Slide-up frosted City Inspector Sheet showing curated + Wikipedia interesting facts,
/// local greeting, daylight length, geodesic distance/flight time, and population/coordinates.
struct CityInspectorSheetView: View {
    let city: InspectedCity
    @ObservedObject var store: ElsewhenStore
    @Environment(\.colorScheme) private var colorScheme

    private var date: Date { store.effectiveNow }
    private var isCurrentLocation: Bool {
        guard let currentKey = store.currentLocationKey else { return false }
        return city.id == currentKey
    }
    private var isHome: Bool { city.id == store.homeKey }
    private var clockText: String {
        ClockMath.formatClockString(at: date, timeZone: city.timeZone, hour24: store.hour24)
    }
    private var greeting: LocalGreeting {
        LocalGreetings.shared.greeting(forZoneID: city.zoneID, at: date)
    }
    private var payload: CityFactPayload? {
        store.factPayload(for: city)
    }
    private var activeFact: String? {
        guard let list = payload?.facts, !list.isEmpty else { return nil }
        return list[store.inspectedFactIndex % list.count]
    }
    private var summary: CityInspectorSummary {
        let referenceCoord: GeoPoint? = {
            guard let lat = store.referenceCity.lat, let lon = store.referenceCity.lon else { return nil }
            return GeoPoint(lat: lat, lon: lon)
        }()
        return CityInspectorSummary.build(
            for: city,
            at: date,
            referenceCoord: referenceCoord,
            isCurrentLocation: isCurrentLocation,
            isHome: isHome,
            tzAbbr: store.timeZoneAbbreviation(forZoneID: city.zoneID),
            offsetText: store.offsetLabel(
                forZoneID: city.zoneID,
                isCurrent: store.isReference(isCurrentLocation: isCurrentLocation, isHome: isHome)
            ),
            hour24: store.hour24,
            metric: store.tempUnit == .celsius
        )
    }

    var body: some View {
        let sheetBg: Color = colorScheme == .dark
            ? Color(red: 0.145, green: 0.155, blue: 0.18).opacity(0.98)
            : Color(red: 0.975, green: 0.98, blue: 0.99).opacity(0.98)
        let snap = summary

        VStack(spacing: 9) {
            Capsule()
                .fill(Color.primary.opacity(0.22))
                .frame(width: 34, height: 3.5)
                .padding(.top, 2)

            headerRow(subtitle: snap.subtitle)
            greetingBar
            factCard(fallback: snap.offlineFallbackFact)

            HStack(spacing: 7) {
                statTile(title: "DAYLIGHT", stat: snap.daylight)
                statTile(title: "DISTANCE", stat: snap.distance)
                statTile(title: "POPULATION", stat: snap.population)
            }

            footerAttribution
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(sheetBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.12), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.50 : 0.16), radius: 18, y: 6)
    }

    private func headerRow(subtitle: String) -> some View {
        let gold = DaylightStripView.daylightGold
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(city.name)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if isCurrentLocation {
                        Image(systemName: "location.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    if isHome {
                        Image(systemName: "house.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor.opacity(isCurrentLocation ? 0.78 : 1.0))
                    }
                }

                Text(subtitle)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(clockText)
                .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(colorScheme == .dark ? gold : Color.accentColor)
                .padding(.top, 2)

            Button {
                store.closeInspector()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Close inspector (I or Esc)")
        }
    }

    private var greetingBar: some View {
        HStack(spacing: 6) {
            Text("“\(greeting.text)”")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
            if !greeting.roman.isEmpty {
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(greeting.roman)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func factCard(fallback: String) -> some View {
        let gold = DaylightStripView.daylightGold
        let accentText: Color = colorScheme == .dark ? gold : Color.orange
        let factCount = payload?.facts.count ?? 0
        let stepText = factCount > 1 ? "\((store.inspectedFactIndex % factCount) + 1)/\(factCount)" : ""
        let bodyText = activeFact ?? (store.isLoadingFact ? "Fetching summary from Wikipedia…" : fallback)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text("✦")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(gold)
                Text("TOP INTERESTING FACT")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(accentText)

                Spacer()

                if store.isLoadingFact {
                    ProgressView()
                        .controlSize(.mini)
                } else if factCount > 1 {
                    Button {
                        store.nextInspectedFact()
                    } label: {
                        HStack(spacing: 3) {
                            Text(stepText)
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(accentText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(gold.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Show another fact")
                }
            }

            Text(bodyText)
                .font(.system(size: 11))
                .foregroundStyle(activeFact != nil ? Color.primary.opacity(0.92) : Color.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(gold.opacity(colorScheme == .dark ? 0.08 : 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(gold.opacity(colorScheme == .dark ? 0.28 : 0.36), lineWidth: 0.7)
        )
    }

    private var footerAttribution: some View {
        HStack(spacing: 6) {
            if let payload {
                Text("Source: \(payload.sourceLabel)")
                    .foregroundStyle(.tertiary)
                if let url = CityFactsClient.safeExternalURL(payload.wikiURL) {
                    Text("·").foregroundStyle(.quaternary)
                    Button("Open Wikipedia ↗") {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            } else {
                Text("Press I or Esc to close")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 9.5))
    }

    private func statTile(title: String, stat: InspectorStatTile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text(stat.value)
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(stat.detail)
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }
}
