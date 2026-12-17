import AppKit
import Combine
import SlimSkydiveKit
import SwiftUI

/// Borderless, draggable, non-activating floating NSPanel hosting the floating plane.
final class FloatingBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        sharingType = .readOnly
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }
}

@MainActor
final class SlimSkydiveAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let vm = SlimSkydiveViewModel()
    private var statusItem: NSStatusItem?
    private var transcript: TranscriptController?
    private var floatingPanel: FloatingBarPanel?
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMenuBar()
        setupFloatingPanel()

        vm.overlay.floatingBarWindow = floatingPanel
        vm.onToggleBarRequested = { [weak self] in
            self?.toggleFloatingPanel()
        }

        // Keep the Floating Bar clickable above the full-screen Metal ink canvas during Draw mode (⌥D)
        vm.overlay.model.$drawModeActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] drawing in
                self?.floatingPanel?.level = drawing
                    ? NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
                    : .floating
            }
            .store(in: &cancellables)

        // Reflect active/idle state on menu bar accessibility label
        vm.$phase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                self?.statusItem?.button?.setAccessibilityLabel(
                    phase == .idle ? "SlimSkydive" : "SlimSkydive, \(phase.displayTitle)"
                )
            }
            .store(in: &cancellables)

        vm.startApp()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showFloatingPanel()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        vm.shutdown()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            if let img = loadBrandMenuIcon() {
                btn.image = img
            } else {
                btn.image = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: "SlimSkydive")
            }
            btn.setAccessibilityLabel("SlimSkydive")
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: Selector, key: String = "") {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = self
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        add("Settings…", "gearshape", #selector(menuOpenSettings), key: ",")
        add("Task History…", "clock.arrow.circlepath", #selector(menuOpenHistory))
        add(vm.overlay.model.drawModeActive ? "End Drawing  (⌥D)" : "Draw on Screen  (⌥D)",
            "pencil.tip", #selector(menuToggleDraw))
        if vm.overlay.model.hasActiveInk {
            add("Clear Ink", "eraser", #selector(menuClearInk))
        }
        menu.addItem(.separator())
        if vm.connection == .unreachable || vm.connection == .offline {
            add("Reconnect", "arrow.clockwise", #selector(menuReconnect))
        }
        if vm.activeTask != nil || vm.phase == .working {
            add("Stop Task", "stop.circle", #selector(menuStop))
        }
        add(vm.liveEnabled ? "Pause Listening  (⌃Space)" : "Resume Listening  (⌃Space)",
            vm.liveEnabled ? "mic.slash" : "mic", #selector(menuToggleLive))
        let visible = floatingPanel?.isVisible == true
        add(visible ? "Hide Plane  (⌥Space)" : "Show Plane  (⌥Space)",
            visible ? "eye.slash" : "eye", #selector(menuToggleBar))
        menu.addItem(.separator())
        add("Quit SlimSkydive", "power", #selector(menuQuit), key: "q")
    }

    @objc private func menuClearInk() { vm.overlay.clearInk() }
    @objc private func menuReconnect() { vm.bootAndConnect() }
    @objc private func menuStop() { vm.stopCurrentTask() }

    private func loadBrandMenuIcon() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "BrandMark", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }

    private func setupFloatingPanel() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = PlaneIndicator.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + 18
        )
        let rect = NSRect(origin: origin, size: NSSize(width: 100, height: size.height))
        let panel = FloatingBarPanel(contentRect: rect)

        let hostView = PlaneHost(rootView: FloatingCompanionView(vm: vm))
        hostView.frame = NSRect(origin: .zero, size: size)
        hostView.wantsLayer = true
        hostView.layer?.backgroundColor = NSColor.clear.cgColor
        let container = NSView(frame: NSRect(origin: .zero, size: rect.size))
        container.addSubview(hostView)
        panel.contentView = container
        panel.setFrame(rect, display: true)
        panel.orderFrontRegardless()
        self.floatingPanel = panel
        transcript = TranscriptController(plane: panel, vm: vm)
    }

    func showFloatingPanel() {
        floatingPanel?.orderFrontRegardless()
        transcript?.updateBubble()
    }

    func toggleFloatingPanel() {
        guard let panel = floatingPanel else { return }
        if panel.isVisible {
            panel.orderOut(nil)
            transcript?.updateBubble()
        } else { showFloatingPanel() }
    }

    func openSettingsWindow() {
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "SlimSkydive Settings"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentView = NSHostingView(rootView: SettingsWindowView(vm: vm))
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = win
    }

    func openHistoryWindow() {
        if let win = historyWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "SlimSkydive Task History"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentView = NSHostingView(rootView: HistoryWindowView(vm: vm))
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.historyWindow = win
    }

    @objc private func menuToggleBar() { toggleFloatingPanel() }
    @objc private func menuToggleLive() { vm.toggleLive() }
    @objc private func menuToggleDraw() { vm.overlay.toggleDrawMode() }
    @objc private func menuOpenSettings() { openSettingsWindow() }
    @objc private func menuOpenHistory() { openHistoryWindow() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}

@main
struct SlimSkydiveEntrypoint {
    static func main() {
        let app = NSApplication.shared
        let delegate = SlimSkydiveAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
