import AppKit
import Combine
import ElsewhenCore
import SwiftUI

@main
@MainActor
final class ElsewhenAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let store = ElsewhenStore()
    private var cancellables = Set<AnyCancellable>()
    private var keyMonitor: Any?
    private var lastRenderedMinute: Int = -1
    private var lastRenderedTZOffset: Int = Int.min
    private var lastRenderedMode: MenuBarMode? = nil
    private var lastRenderedHour24: Bool? = nil
    private var lastRenderedPinnedSig: String = ""
    private var lastRenderedSpin: Double = .nan

    static func main() {
        #if DEBUG
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--snapshot"), idx + 1 < args.count {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            SnapshotRenderer.renderAll(to: args[idx + 1])
            return
        }
        #endif

        let app = NSApplication.shared
        let delegate = ElsewhenAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()
        setupKeyMonitor()
        observeStore()
        updateStatusItem(force: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stopLocationMonitoring()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func setupKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  let pop = self.popover,
                  pop.isShown,
                  let popWin = pop.contentViewController?.view.window,
                  event.window === popWin else {
                return event
            }

            // While typing inside a TextField (or while a search box is opening), only Escape unwinds search.
            if popWin.firstResponder is NSTextView || self.store.isSearchActive {
                if event.keyCode == HotkeyRouter.keyEscape {
                    self.store.perform(.escape) { pop.performClose(nil) }
                    return nil
                }
                return event
            }

            let flags = event.modifierFlags
            guard let action = HotkeyRouter.action(
                characters: event.charactersIgnoringModifiers,
                keyCode: event.keyCode,
                shift: flags.contains(.shift),
                option: flags.contains(.option),
                command: flags.contains(.command),
                control: flags.contains(.control),
                globeMode: self.store.globeMode
            ) else {
                return event
            }

            self.store.perform(action) {
                pop.performClose(nil)
            }
            return nil
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.toolTip = "Elsewhen World Clock"
        }
        statusItem = item
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 374, height: 556)
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.contentViewController = NSHostingController(rootView: ElsewhenPopoverView(store: store))
        popover = pop
    }

    private func observeStore() {
        Publishers.CombineLatest4(
            store.$menuBarMode,
            store.$hour24,
            store.$now,
            Publishers.CombineLatest3(store.$currentLocation, store.$homeCity, store.$currentLocationEnabled)
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _, _ in
            DispatchQueue.main.async {
                self?.updateStatusItem(force: false)
            }
        }
        .store(in: &cancellables)
        Publishers.CombineLatest4(
            store.$currentLocation,
            store.$homeCity,
            store.$cities,
            store.$currentLocationEnabled
        )
        .receive(on: DispatchQueue.main)
        .map { [weak self] _, _, _, _ in
            self?.store.pinnedCities.map(\.factsKey).joined(separator: ",") ?? ""
        }
        .removeDuplicates()
        .sink { [weak self] _ in
            self?.updateStatusItem(force: true)
        }
        .store(in: &cancellables)
    }

    private func updateStatusItem(force: Bool) {
        guard let button = statusItem?.button else { return }

        let now = store.now
        let currentCity = store.referenceCity
        let currentMinute = Int(now.timeIntervalSince1970) / 60
        let currentTZOffset = currentCity.timeZone.secondsFromGMT(for: now)
        let targetSpin = currentCity.lon ?? -95.0
        let pinned = store.pinnedCities
        let pinnedSig = pinned.map(\.factsKey).joined(separator: ",")

        let needsRedraw = force
            || currentMinute != lastRenderedMinute
            || currentTZOffset != lastRenderedTZOffset
            || store.menuBarMode != lastRenderedMode
            || store.hour24 != lastRenderedHour24
            || pinnedSig != lastRenderedPinnedSig
            || abs(targetSpin - lastRenderedSpin) > 0.5

        guard needsRedraw else { return }

        lastRenderedMinute = currentMinute
        lastRenderedTZOffset = currentTZOffset
        lastRenderedMode = store.menuBarMode
        lastRenderedHour24 = store.hour24
        lastRenderedPinnedSig = pinnedSig

        if force || abs(targetSpin - lastRenderedSpin) > 0.5 || button.image == nil {
            lastRenderedSpin = targetSpin
            button.image = MenuBarGlobeRenderer.renderTemplateImage(spin: targetSpin, size: 17)
        }

        var parts: [String] = []
        if store.menuBarMode == .clockAndGlobe {
            parts.append(ClockMath.formatMenuBarClock(at: now, timeZone: currentCity.timeZone, hour24: store.hour24))
        }
        for city in pinned {
            parts.append(ClockMath.compactMenuBarLabel(
                cityName: city.name,
                at: now,
                timeZone: city.timeZone,
                hour24: store.hour24
            ))
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            ctx.allowsImplicitAnimation = false
            if parts.isEmpty {
                button.title = ""
                button.imagePosition = .imageOnly
            } else {
                let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .regular), weight: .regular)
                button.attributedTitle = NSAttributedString(
                    string: " " + parts.joined(separator: "  ·  "),
                    attributes: [.font: font]
                )
                button.imagePosition = .imageLeading
            }
            if popover?.isShown == true {
                button.superview?.layoutSubtreeIfNeeded()
            }
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let pop = popover, let button = statusItem?.button else { return }
        if pop.isShown {
            pop.performClose(nil)
        } else {
            store.now = Date()
            NSApp.activate(ignoringOtherApps: true)
            pop.show(relativeTo: .zero, of: button, preferredEdge: .minY)
            pop.contentViewController?.view.window?.makeKey()
            store.setPopoverOpen(true)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        store.setPopoverOpen(false)
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let globeItem = NSMenuItem(title: "Open Globe View", action: #selector(menuOpenGlobe), keyEquivalent: "")
        globeItem.target = self
        menu.addItem(globeItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        if !store.pinnedCities.isEmpty {
            let unpinItem = NSMenuItem(title: "Unpin Extra Menu Bar Clocks", action: #selector(menuUnpinAll), keyEquivalent: "")
            unpinItem.target = self
            menu.addItem(unpinItem)
        }

        menu.addItem(.separator())

        let sysClockItem = NSMenuItem(title: "Open macOS Clock Settings…", action: #selector(menuOpenClockSettings), keyEquivalent: "")
        sysClockItem.target = self
        menu.addItem(sysClockItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Elsewhen", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuOpenGlobe() {
        store.showingSettings = false
        store.globeMode = true
        if popover?.isShown != true { togglePopover() }
    }
    @objc private func menuOpenSettings() {
        if popover?.isShown != true { togglePopover() }
        store.openSettings()
    }
    @objc private func menuOpenClockSettings() { store.openSystemClockSettings() }
    @objc private func menuUnpinAll() { store.unpinAllMenuBarCities() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
