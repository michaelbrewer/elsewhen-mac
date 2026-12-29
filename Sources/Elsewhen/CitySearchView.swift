import ElsewhenCore
import SwiftUI

struct SearchPick {
    let name: String
    let zoneID: String
    let lat: Double?
    let lon: Double?
    let region: String?
    let population: Int
}

/// Unified city / timezone / Open-Meteo town search box used for Add City, Set Home, and Globe Jump.
struct CitySearchView: View {
    @ObservedObject var store: ElsewhenStore
    let buttonTitle: String
    let placeholder: String
    let excludeKeys: Set<String>
    let resultsAbove: Bool
    var shortcutHint: String? = nil
    @Binding var isActive: Bool
    let onPick: (SearchPick) -> Void

    @State private var query: String = ""
    @FocusState private var fieldFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var offlineMatches: [ZoneOption] {
        store.dataset.searchZoneOptions(query: query, excluding: excludeKeys, limit: 7)
    }

    private var remoteMatches: [GeocodedPlace] {
        guard !trimmedQuery.isEmpty else { return [] }
        let offlineKeys = Set(offlineMatches.map(\.id))
        return store.geocodedPlaces
            .filter { place in
                let key = TrackedCity.canonicalKey(name: place.name, zoneID: place.zoneID)
                return !offlineKeys.contains(key) && !excludeKeys.contains(key)
            }
            .prefix(4)
            .map { $0 }
    }

    var body: some View {
        VStack(spacing: 6) {
            if isActive {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    TextField(placeholder, text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($fieldFocused)
                        .onChange(of: query) { _, newValue in
                            store.requestPlaceSearch(newValue)
                        }
                        .onSubmit {
                            pickFirstMatch()
                        }

                    if store.isGeocoding {
                        ProgressView()
                            .controlSize(.mini)
                    }

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.45), lineWidth: 1)
                )
                .overlay(alignment: .bottom) {
                    if resultsAbove {
                        resultsList
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 38)
                    }
                }
                .onAppear {
                    DispatchQueue.main.async {
                        fieldFocused = true
                    }
                }
                .onExitCommand {
                    dismiss()
                }
            } else if !buttonTitle.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        isActive = true
                    }
                } label: {
                    ZStack {
                        HStack(spacing: 5) {
                            Image(systemName: resultsAbove ? "scope" : "plus")
                                .font(.system(size: 11, weight: .semibold))
                            Text(buttonTitle)
                                .font(.system(size: 12, weight: .medium))
                        }
                        if let hint = shortcutHint {
                            HStack {
                                Spacer()
                                Text(hint)
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                                    )
                            }
                            .padding(.trailing, 8)
                        }
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
                    )
                }
                .buttonStyle(.plain)
            }

            if isActive && !resultsAbove {
                resultsList
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                query = ""
                store.clearPlaceSearch()
            }
        }
    }

    @ViewBuilder
    private var resultsList: some View {
        let offline = offlineMatches
        let remote = remoteMatches
        let totalCount = offline.count + remote.count
        let maxListHeight: CGFloat = resultsAbove ? 210 : 220

        if totalCount > 0 || (!trimmedQuery.isEmpty && !store.isGeocoding) {
            let content = VStack(spacing: 2) {
                ForEach(offline) { opt in
                    resultRow(
                        title: opt.label,
                        subtitle: opt.subtitle,
                        zoneID: opt.zoneID,
                        isRemote: false
                    ) {
                        onPick(makePick(from: opt))
                        dismiss()
                    }
                }

                ForEach(remote) { place in
                    resultRow(
                        title: place.name,
                        subtitle: place.subtitle.isEmpty ? place.zoneID : place.subtitle,
                        zoneID: place.zoneID,
                        isRemote: true
                    ) {
                        onPick(makePick(from: place))
                        dismiss()
                    }
                }

                if totalCount == 0 {
                    Text("No matching cities or towns")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
            }

            // Explicit height when scrolling so ScrollView never collapses to 0pt inside overlays or nested ScrollViews.
            Group {
                if totalCount > 5 {
                    ScrollView(.vertical, showsIndicators: true) {
                        content
                    }
                    .frame(height: maxListHeight)
                } else {
                    content
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        }
    }

    @ViewBuilder
    private func resultRow(
        title: String,
        subtitle: String,
        zoneID: String,
        isRemote: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let tz = TimeZone(identifier: zoneID) ?? .autoupdatingCurrent
        let utc = ClockMath.utcOffsetLabel(offsetMinutes: ClockMath.offsetMinutes(at: store.effectiveNow, timeZone: tz))
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isRemote ? "mappin.and.ellipse" : "globe")
                    .font(.system(size: 10))
                    .foregroundStyle(isRemote ? Color.accentColor : Color.secondary)
                    .frame(width: 14)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(utc)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(0.001))
        }
        .buttonStyle(HoverHighlightButtonStyle())
    }

    private func makePick(from place: GeocodedPlace) -> SearchPick {
        SearchPick(
            name: place.name,
            zoneID: place.zoneID,
            lat: place.lat,
            lon: place.lon,
            region: place.region ?? place.country,
            population: place.population
        )
    }

    private func makePick(from opt: ZoneOption) -> SearchPick {
        SearchPick(
            name: opt.label,
            zoneID: opt.zoneID,
            lat: opt.lat,
            lon: opt.lon,
            region: opt.country.isEmpty ? nil : opt.country,
            population: opt.population
        )
    }

    private func pickFirstMatch() {
        if let first = offlineMatches.first {
            onPick(makePick(from: first))
            dismiss()
        } else if let first = remoteMatches.first {
            onPick(makePick(from: first))
            dismiss()
        }
    }

    private func dismiss() {
        query = ""
        store.clearPlaceSearch()
        withAnimation(.easeOut(duration: 0.14)) {
            isActive = false
        }
    }
}

private struct HoverHighlightButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRowBody(configuration: configuration)
    }

    private struct HoverRowBody: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : (hovered ? 0.08 : 0)))
                )
                .onHover { hovered = $0 }
        }
    }
}
