import AppKit
import ElsewhenCore
import SwiftUI

/// Dedicated in-popover configuration view for feature toggles, menu bar mode, clock/unit settings,
/// and shortcuts — avoids NSMenu dismissal + NSStatusItem resize render glitches.
struct SettingsView: View {
    @ObservedObject var store: ElsewhenStore
    @State private var showShortcuts = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Settings")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)

                Spacer()

                Button("Done") {
                    store.closeSettings()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.accentColor, in: Capsule())
                .buttonStyle(.plain)
                .help("Back to Elsewhen (Esc or ,)")
            }
            .padding(.bottom, 10)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    // 1. Location
                    settingsCard(title: "LOCATION") {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .center, spacing: 8) {
                                VStack(alignment: .leading, spacing: 1.5) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "location.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Color.accentColor)
                                        Text("Current Location")
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                    }
                                    Text(store.locationStatusSubtitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 6)
                                Toggle("", isOn: $store.currentLocationEnabled)
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                    .labelsHidden()
                            }

                            if store.currentLocationEnabled {
                                locationSubActions

                                if store.currentLocationSource != .manual {
                                    HStack {
                                        Text("Place Name")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Picker("", selection: $store.locationPrecision) {
                                            Text("Exact").tag(LocationPrecision.neighborhood)
                                            Text("Metro").tag(LocationPrecision.metro)
                                        }
                                        .pickerStyle(.segmented)
                                        .controlSize(.small)
                                        .labelsHidden()
                                        .frame(width: 132)
                                    }
                                    .padding(.top, 2)
                                }
                            }
                        }

                        Divider().opacity(0.45)

                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 1.5) {
                                HStack(spacing: 5) {
                                    Image(systemName: "house.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                    Text("Home Location")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                }
                                Text("\(store.homeCity.name) · \(store.homeCity.zoneID)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Button("Change…") {
                                store.openHomePicker()
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }

                    // 2. Feature Toggles
                    settingsCard(title: "FEATURES") {
                        toggleRow(
                            title: "Live & Scrubbed Weather",
                            subtitle: "Current temps & ±48h hourly Open-Meteo forecasts",
                            isOn: $store.showWeather
                        )

                        Divider().opacity(0.45)

                        toggleRow(
                            title: "City Facts & Inspector",
                            subtitle: "Show ⓘ button & hotkey I for curated + Wikipedia facts",
                            isOn: $store.showInterestingFacts
                        )
                    }

                    // 3. Menu Bar Display
                    settingsCard(title: "MENU BAR") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Display Mode")
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer()
                                Picker("", selection: $store.menuBarMode) {
                                    Text("Globe Only").tag(MenuBarMode.globeOnly)
                                    Text("Clock + Globe").tag(MenuBarMode.clockAndGlobe)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 186)
                            }

                            if !store.pinnedCities.isEmpty {
                                Divider().opacity(0.45)
                                HStack(spacing: 6) {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.accentColor)
                                    Text("Pinned: \(store.pinnedCities.map(\.name).joined(separator: ", "))")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Button("Unpin All") {
                                        store.unpinAllMenuBarCities()
                                    }
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.accentColor)
                                    .buttonStyle(.plain)
                                }
                            }

                            Divider().opacity(0.45)

                            Button {
                                store.openSystemClockSettings()
                            } label: {
                                HStack {
                                    Text("Open macOS Clock Settings…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "arrow.up.forward.square")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // 4. Clock & Units
                    settingsCard(title: "CLOCK & UNITS") {
                        toggleRow(
                            title: "24-Hour Clock",
                            subtitle: "Applies to city cards, globe & menu bar (T)",
                            isOn: $store.hour24
                        )

                        Divider().opacity(0.45)

                        HStack {
                            Text("Units")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Picker("", selection: $store.tempUnit) {
                                Text("°F · mi").tag(TempUnit.fahrenheit)
                                Text("°C · km").tag(TempUnit.celsius)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 150)
                        }

                        Divider().opacity(0.45)

                        HStack {
                            Text("Offsets")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Picker("", selection: $store.offsetMode) {
                                Text("Relative").tag(OffsetMode.home)
                                Text("UTC").tag(OffsetMode.utc)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 150)
                        }
                    }

                    // 5. Collapsible Keyboard Shortcuts Reference
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                showShortcuts.toggle()
                            }
                        } label: {
                            HStack {
                                Text("KEYBOARD SHORTCUTS")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Image(systemName: showShortcuts ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showShortcuts {
                            VStack(alignment: .leading, spacing: 4) {
                                shortcutRow("J", "Jump to city on globe")
                                shortcutRow("G / Space", "Toggle Globe / List (Shift-click slow-mo)")
                                shortcutRow("A / /", "Add city or town")
                                shortcutRow("W", "Set home location")
                                shortcutRow("← / →", "Scrub ±1h (⇧ ±15m) · 0 resets")
                                shortcutRow("↑ / ↓", "Select city (⌫ remove)")
                                shortcutRow("+ / − / 1", "Zoom globe / reset 1×")
                                shortcutRow("I", "Inspect city facts & solar stats")
                                shortcutRow("T / U / F", "12h·24h / UTC / °F·°C")
                                shortcutRow(", / R / Esc", "Settings / Refresh / Back")
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
                            )
                        }
                    }
                }
                .padding(.bottom, 8)
            }

            Divider()
                .opacity(0.5)
                .padding(.top, 4)

            // Bottom Actions
            HStack(spacing: 8) {
                if store.showWeather {
                    Button {
                        store.refreshWeatherAndCoordinates(force: true)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5))
                            Text("Refresh Weather")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Text("Quit Elsewhen")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.red.opacity(0.9))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private var locationSubActions: some View {
        HStack(spacing: 6) {
            if store.currentLocationSource == .manual {
                Button("Use Automatic") {
                    store.resetCurrentLocationToAutomatic()
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .buttonStyle(.plain)

                Text("·")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

                Button("Change…") {
                    store.openManualLocationPicker()
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            } else {
                let showSettings = store.locationAuthState == .denied || store.locationAuthState == .restricted
                let showRefresh = !showSettings && store.currentLocationEnabled && store.locationAuthState != .unavailable

                if showSettings {
                    Button("Open Location Settings…") {
                        store.openSystemLocationSettings()
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                } else if showRefresh {
                    Button {
                        store.refreshCurrentLocation(force: true, promptIfNeeded: true)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9.5, weight: .medium))
                            Text("Refresh")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }

                if showSettings || showRefresh {
                    Text("·")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                Button("Override Manually…") {
                    store.openManualLocationPicker()
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
            )
        }
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }

    private func shortcutRow(_ keys: String, _ desc: String) -> some View {
        HStack(spacing: 8) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
                .frame(width: 72, alignment: .leading)
            Text(desc)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
