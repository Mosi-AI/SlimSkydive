import AppKit
import ApplicationServices
import SlimSkydiveCore

/// A failed placement may follow a successful launch. Never retry the launch
/// (in particular a URL) as if no side effect had occurred.
enum PrimaryWindowFailure: String, LocalizedError {
    case displayChanged, unavailable, focusChanged, moveDenied, outsidePrimary
    var errorDescription: String? {
        switch self {
        case .displayChanged: "主显示器已休眠或配置已变化，请重新观察。"
        case .unavailable: "未能确认目标窗口在主屏可见。请将它置于主屏后继续。"
        case .focusChanged: "目标窗口的焦点已变化，已停止后续操作。"
        case .moveDenied: "应用不允许移动当前窗口（且未找到可用的「新建窗口」菜单）。请退出全屏或手动移到主屏。"
        case .outsidePrimary: "窗口仍在副屏或跨屏，已停止后续操作。"
        }
    }
}

/// AX identifies the active window, WindowServer verifies visibility. A second
/// tiny or helper window of the same process on the main screen is not proof of placement.
/// If the active window sits off-primary in native fullscreen, opens one fresh non-fullscreen
/// window via the app's own "New Window" menu item and moves that new window to the primary
/// display, leaving the user's secondary fullscreen window untouched.
struct PrimaryWorkspace {
    let geometry: CaptureGeometry
    let pid: pid_t

    enum Placement: Equatable {
        case wait, move(CGRect), ready
    }

    enum Outcome: Equatable {
        case alreadyOnPrimary
        case movedToPrimary
        case createdNewOnPrimary
    }

    enum MenuTriggerResult: Equatable {
        case pressed
        case unavailable
        case failed(Int32)
    }

    func placement(
        for bounds: CGRect,
        visible: [ObservationHandleStore.OnScreenWindowRecord],
        moveRequested: Bool,
        canRetryMove: Bool = false
    ) -> Placement {
        if !geometry.containsWindow(bounds) {
            guard (!moveRequested || canRetryMove),
                let destination = geometry.relocationDestinationIfOffPrimary(for: bounds)
            else { return .wait }
            return .move(destination)
        }
        return visible.contains { record in
            record.pid == pid && record.isOnPrimary && geometry.containsWindow(record.bounds)
                && ObservationHandleStore.rectMatchScore(bounds, record.bounds) >= 0.9
        } ? .ready : .wait
    }

    func focusedWindow() -> AXUIElement? {
        guard pid > 0, pid != getpid(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.09)
        func isSubstantive(_ w: AXUIElement) -> Bool {
            if ObservationHandleStore.copyValue(w, kAXMinimizedAttribute) as? Bool == true { return false }
            if let subrole = ObservationHandleStore.copyString(w, kAXSubroleAttribute), subrole == "AXUnknown" {
                return false
            }
            if let b = ObservationHandleStore.copyBounds(w), b.height < 100 || b.width < 120 {
                return false
            }
            return true
        }
        if let fw = ObservationHandleStore.copyElement(app, kAXFocusedWindowAttribute), isSubstantive(fw) {
            return fw
        }
        if let mw = ObservationHandleStore.copyElement(app, kAXMainWindowAttribute), isSubstantive(mw) {
            return mw
        }
        return nil
    }

    func activeWindowIsOffPrimaryFullscreen() -> Bool {
        guard pid > 0, pid != getpid() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.09)
        guard let window = ObservationHandleStore.copyElement(app, kAXFocusedWindowAttribute)
            ?? ObservationHandleStore.copyElement(app, kAXMainWindowAttribute),
            let bounds = ObservationHandleStore.copyBounds(window)
        else { return false }
        return !geometry.containsWindow(bounds)
            && (ObservationHandleStore.copyValue(window, "AXFullScreen") as? Bool == true)
    }

    /// Invokes the app's own "New Window" menu item via AX IPC (no synthetic keystrokes)
    /// so apps sitting in fullscreen on a secondary monitor spawn a fresh movable window.
    func triggerNewWindowMenuItem() -> MenuTriggerResult {
        guard pid > 0, pid != getpid() else { return .unavailable }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.45)

        var menuBarVal: CFTypeRef?
        let barErr = AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &menuBarVal)
        guard barErr == .success, let barVal = menuBarVal, CFGetTypeID(barVal) == AXUIElementGetTypeID() else {
            Stage.menuTrigger("menuBar", code: barErr.rawValue)
            return .failed(barErr.rawValue)
        }
        let menuBar = barVal as! AXUIElement
        var topVal: CFTypeRef?
        let topErr = AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &topVal)
        guard topErr == .success, let topMenus = topVal as? [AXUIElement] else {
            Stage.menuTrigger("topMenus", code: topErr.rawValue)
            return .failed(topErr.rawValue)
        }

        // Prefer the standard File/文件 menu first, then any other top-level menu.
        let orderedMenus = topMenus.sorted { lhs, rhs in
            let lt = (ObservationHandleStore.copyString(lhs, kAXTitleAttribute) ?? "").lowercased()
            let rt = (ObservationHandleStore.copyString(rhs, kAXTitleAttribute) ?? "").lowercased()
            let lIsFile = lt == "file" || lt == "文件"
            let rIsFile = rt == "file" || rt == "文件"
            return lIsFile && !rIsFile
        }

        var lastActionError: Int32?
        for menu in orderedMenus {
            guard let subMenus = ObservationHandleStore.copyArray(menu, kAXChildrenAttribute) else { continue }
            for subMenu in subMenus {
                guard let items = ObservationHandleStore.copyArray(subMenu, kAXChildrenAttribute) else { continue }
                for item in items {
                    guard let title = ObservationHandleStore.copyString(item, kAXTitleAttribute),
                        Self.isNewWindowMenuTitle(title),
                        ObservationHandleStore.copyValue(item, kAXEnabledAttribute) as? Bool != false
                    else { continue }
                    let pressErr = AXUIElementPerformAction(item, kAXPressAction as CFString)
                    if pressErr == .success {
                        Stage.menuTrigger("pressed", code: 0)
                        return .pressed
                    }
                    let pickErr = AXUIElementPerformAction(item, kAXPickAction as CFString)
                    if pickErr == .success {
                        Stage.menuTrigger("picked", code: 0)
                        return .pressed
                    }
                    lastActionError = pressErr.rawValue
                }
            }
        }
        if let err = lastActionError {
            Stage.menuTrigger("actionFailed", code: err)
            return .failed(err)
        }
        Stage.menuTrigger("notFound", code: 0)
        return .unavailable
    }

    static func isNewWindowMenuTitle(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        let excluded = ["incognito", "private", "profile", "tab", "file", "无痕", "隐私", "个人资料", "配置文件", "标签页", "文件", "文本"]
        if excluded.contains(where: { lower.contains($0) }) { return false }
        let accepted = ["new window", "新建窗口", "打开新的窗口", "新窗口"]
        return accepted.contains(where: { lower == $0 || lower.hasPrefix($0) })
    }

    /// Creates one new non-fullscreen window via AX menu before a URL open when the browser
    /// currently only has fullscreen window(s) on a secondary display.
    func prepareNewWindowIfOffPrimaryFullscreen(ticket: ActionGate.Ticket, gate: ActionGate) async throws -> Bool {
        guard activeWindowIsOffPrimaryFullscreen() else { return false }
        guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }
        guard let oldWindow = focusedWindow() ?? {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.09)
            return ObservationHandleStore.copyElement(app, kAXFocusedWindowAttribute)
                ?? ObservationHandleStore.copyElement(app, kAXMainWindowAttribute)
        }() else { return false }
        if let targetApp = NSRunningApplication(processIdentifier: pid) {
            targetApp.activate()
        }
        var pressed = false
        for _ in 0..<4 {
            try Task.checkCancellation()
            switch triggerNewWindowMenuItem() {
            case .pressed:
                pressed = true
            case .unavailable:
                return false
            case .failed:
                try await Task.sleep(for: .milliseconds(100))
                continue
            }
            break
        }
        guard pressed else { return false }
        _ = try await waitAndPlaceNewWindow(excluding: oldWindow, ticket: ticket, gate: gate)
        return true
    }

    private static func elapsedMs(since origin: ContinuousClock.Instant) -> Int {
        let d = origin.duration(to: .now)
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }

    private func isOnPrimaryAndVisible(
        bounds: CGRect,
        visible: [ObservationHandleStore.OnScreenWindowRecord]
    ) -> Bool {
        guard geometry.containsWindow(bounds) else { return false }
        return visible.contains { record in
            record.pid == pid && record.isOnPrimary && geometry.containsWindow(record.bounds)
                && ObservationHandleStore.rectMatchScore(bounds, record.bounds) >= 0.9
        }
    }

    private func isPositionSettable(_ window: AXUIElement) -> Bool {
        var posSettable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &posSettable) == .success {
            return posSettable.boolValue
        }
        return true
    }

    /// Bound the wait for an asynchronously created window. After a write,
    /// only the same window may satisfy the request. Never move a replacement.
    func placeAfterLaunch(ticket: ActionGate.Ticket, gate: ActionGate) async throws -> Outcome {
        let start = ContinuousClock.now
        var deadline = start.advanced(by: .seconds(2.5))
        var moved: AXUIElement?
        var spawnedFromFullscreen: AXUIElement?
        var spawnedNewWithoutFocus = false
        var exitedFullscreenOnNew: AXUIElement?
        var menuAttempts = 0
        var lastRaiseMs: Int = -1000
        var stability = RelocationStabilityState()
        repeat {
            try Task.checkCancellation()
            guard await gate.awaitReady(ticket) else { throw CancellationError() }
            guard PrimaryScreen.matches(geometry) else { throw PrimaryWindowFailure.displayChanged }
            if let window = focusedWindow(), let bounds = ObservationHandleStore.copyBounds(window) {
                if let spawned = spawnedFromFullscreen, CFEqual(spawned, window) {
                    try await Task.sleep(for: .milliseconds(60))
                    continue
                }
                if let moved, !CFEqual(moved, window) { throw PrimaryWindowFailure.focusChanged }
                ObservationHandleStore.invalidateWindowListCache()
                let visible = ObservationHandleStore.onScreenPrimaryWindows(geometry: geometry)
                let nowMs = Self.elapsedMs(since: start)
                let onPrimaryVisible = isOnPrimaryAndVisible(bounds: bounds, visible: visible)
                if onPrimaryVisible {
                    switch stability.evaluate(nowMs: nowMs, boundsOnPrimaryAndVisible: true, posSettable: true, isFullScreen: false) {
                    case .ready:
                        guard gate.isValid(ticket), !Task.isCancelled else { throw CancellationError() }
                        if spawnedFromFullscreen != nil || spawnedNewWithoutFocus {
                            Stage.record(.windowRelocatedToPrimary)
                            return .createdNewOnPrimary
                        }
                        if moved != nil {
                            Stage.record(.windowRelocatedToPrimary)
                            return .movedToPrimary
                        }
                        return .alreadyOnPrimary
                    case .wait, .requestMove:
                        break
                    }
                } else if !geometry.containsWindow(bounds),
                    let destination = geometry.relocationDestinationIfOffPrimary(for: bounds)
                {
                    let isFS = (ObservationHandleStore.copyValue(window, "AXFullScreen") as? Bool == true)
                    if isFS {
                        if spawnedFromFullscreen == nil, !spawnedNewWithoutFocus, menuAttempts < 4 {
                            menuAttempts += 1
                            switch triggerNewWindowMenuItem() {
                            case .pressed:
                                spawnedFromFullscreen = window
                                deadline = ContinuousClock.now.advanced(by: .seconds(4))
                                try await Task.sleep(for: .milliseconds(100))
                                continue
                            case .failed:
                                try await Task.sleep(for: .milliseconds(100))
                                continue
                            case .unavailable:
                                break
                            }
                        }
                        // On macOS, a brand-new window spawned from an app already in fullscreen on a secondary
                        // monitor often inherits native fullscreen on that secondary Space. Exit fullscreen ONLY
                        // on that newly spawned window (leaving the user's original fullscreen window untouched),
                        // then wait for the Space exit animation to finish before moving it to the Primary Display.
                        if spawnedFromFullscreen != nil || spawnedNewWithoutFocus {
                            if exitedFullscreenOnNew == nil {
                                exitedFullscreenOnNew = window
                                guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }
                                let err = AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
                                stability.markExitedFullscreen(atMs: nowMs)
                                Stage.menuTrigger("exitFSNew", code: err.rawValue)
                                deadline = ContinuousClock.now.advanced(by: .seconds(6))
                            }
                            try await Task.sleep(for: .milliseconds(80))
                            continue
                        }
                        throw PrimaryWindowFailure.moveDenied
                    }
                    let posSettable = isPositionSettable(window)
                    if stability.evaluate(nowMs: nowMs, boundsOnPrimaryAndVisible: false, posSettable: posSettable, isFullScreen: false) == .requestMove {
                        Stage.record(.windowMoveRequested)
                        try move(window, from: bounds, to: destination, ticket: ticket, gate: gate)
                        moved = window
                        stability.markMoved(atMs: nowMs)
                        let floor = ContinuousClock.now.advanced(by: .seconds(2))
                        if deadline < floor { deadline = floor }
                    }
                } else {
                    // AX bounds already sit on Primary, but WindowServer doesn't show a full-size window yet
                    // (e.g. macOS Stage Manager shelved it into the side thumbnail strip). Re-activate & raise!
                    if (nowMs - lastRaiseMs) >= 450 {
                        lastRaiseMs = nowMs
                        if gate.admitStep(ticket, condition: !Task.isCancelled) {
                            NSRunningApplication(processIdentifier: pid)?.activate()
                            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                        }
                    }
                    _ = stability.evaluate(nowMs: nowMs, boundsOnPrimaryAndVisible: false, posSettable: false, isFullScreen: false)
                }
            } else if !spawnedNewWithoutFocus,
                spawnedFromFullscreen == nil,
                moved == nil,
                menuAttempts < 4,
                Self.elapsedMs(since: start) >= 450,
                NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                ObservationHandleStore.topmostOnScreenPrimaryWindow(ofPID: pid, geometry: geometry) == nil
            {
                // App is active with zero visible AX windows on current Space (e.g. all windows sit on inactive
                // fullscreen Spaces or are minimized/closed): invoke "New Window" via AX menu once.
                menuAttempts += 1
                switch triggerNewWindowMenuItem() {
                case .pressed:
                    spawnedNewWithoutFocus = true
                    deadline = ContinuousClock.now.advanced(by: .seconds(6))
                    try await Task.sleep(for: .milliseconds(100))
                    continue
                case .failed:
                    try await Task.sleep(for: .milliseconds(100))
                    continue
                case .unavailable:
                    menuAttempts = 4
                }
            }
            try await Task.sleep(for: .milliseconds(60))
        } while ContinuousClock.now < deadline
        throw moved == nil ? PrimaryWindowFailure.unavailable : PrimaryWindowFailure.outsidePrimary
    }

    private func waitAndPlaceNewWindow(
        excluding oldWindow: AXUIElement,
        ticket: ActionGate.Ticket,
        gate: ActionGate
    ) async throws -> Bool {
        let start = ContinuousClock.now
        var deadline = start.advanced(by: .seconds(5))
        var moved: AXUIElement?
        var exitedFullscreenOnNew: AXUIElement?
        var lastRaiseMs: Int = -1000
        var stability = RelocationStabilityState()
        repeat {
            try Task.checkCancellation()
            guard await gate.awaitReady(ticket) else { throw CancellationError() }
            guard PrimaryScreen.matches(geometry) else { throw PrimaryWindowFailure.displayChanged }
            if let window = focusedWindow(),
                !CFEqual(window, oldWindow),
                let bounds = ObservationHandleStore.copyBounds(window)
            {
                if let moved, !CFEqual(moved, window) { throw PrimaryWindowFailure.focusChanged }
                ObservationHandleStore.invalidateWindowListCache()
                let visible = ObservationHandleStore.onScreenPrimaryWindows(geometry: geometry)
                let nowMs = Self.elapsedMs(since: start)
                let onPrimaryVisible = isOnPrimaryAndVisible(bounds: bounds, visible: visible)
                if onPrimaryVisible {
                    if stability.evaluate(nowMs: nowMs, boundsOnPrimaryAndVisible: true, posSettable: true, isFullScreen: false) == .ready {
                        guard gate.isValid(ticket), !Task.isCancelled else { throw CancellationError() }
                        Stage.record(.windowRelocatedToPrimary)
                        return true
                    }
                } else if !geometry.containsWindow(bounds),
                    let destination = geometry.relocationDestinationIfOffPrimary(for: bounds)
                {
                    if ObservationHandleStore.copyValue(window, "AXFullScreen") as? Bool == true {
                        if exitedFullscreenOnNew == nil {
                            exitedFullscreenOnNew = window
                            guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }
                            let err = AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
                            stability.markExitedFullscreen(atMs: nowMs)
                            Stage.menuTrigger("exitFSNewURL", code: err.rawValue)
                            deadline = ContinuousClock.now.advanced(by: .seconds(6))
                        }
                        try await Task.sleep(for: .milliseconds(80))
                        continue
                    }
                    let posSettable = isPositionSettable(window)
                    if stability.evaluate(nowMs: nowMs, boundsOnPrimaryAndVisible: false, posSettable: posSettable, isFullScreen: false) == .requestMove {
                        Stage.record(.windowMoveRequested)
                        try move(window, from: bounds, to: destination, ticket: ticket, gate: gate)
                        moved = window
                        stability.markMoved(atMs: nowMs)
                        let floor = ContinuousClock.now.advanced(by: .seconds(2))
                        if deadline < floor { deadline = floor }
                    }
                } else {
                    // AX bounds already sit on Primary, but WindowServer doesn't show a full-size window yet
                    // (e.g. macOS Stage Manager shelved it into the side thumbnail strip). Re-activate & raise!
                    if (nowMs - lastRaiseMs) >= 450 {
                        lastRaiseMs = nowMs
                        if gate.admitStep(ticket, condition: !Task.isCancelled) {
                            NSRunningApplication(processIdentifier: pid)?.activate()
                            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                        }
                    }
                    _ = stability.evaluate(nowMs: nowMs, boundsOnPrimaryAndVisible: false, posSettable: false, isFullScreen: false)
                }
            }
            try await Task.sleep(for: .milliseconds(60))
        } while ContinuousClock.now < deadline
        throw moved == nil ? PrimaryWindowFailure.unavailable : PrimaryWindowFailure.outsidePrimary
    }

    private func move(
        _ window: AXUIElement, from bounds: CGRect, to destination: CGRect,
        ticket: ActionGate.Ticket, gate: ActionGate
    ) throws {
        func set(_ attribute: String, _ value: AXValue?) throws {
            guard PrimaryScreen.matches(geometry), let live = focusedWindow(), CFEqual(live, window)
            else { throw PrimaryWindowFailure.focusChanged }
            guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }
            guard let value, AXUIElementSetAttributeValue(window, attribute as CFString, value) == .success
            else { throw PrimaryWindowFailure.moveDenied }
        }
        var origin = destination.origin, size = destination.size
        // Move first: a portrait monitor may not accommodate the destination size.
        try set(kAXPositionAttribute, AXValueCreate(.cgPoint, &origin))
        if size != bounds.size {
            try set(kAXSizeAttribute, AXValueCreate(.cgSize, &size))
            try set(kAXPositionAttribute, AXValueCreate(.cgPoint, &origin))
        }
        ObservationHandleStore.invalidateWindowListCache()
    }
}
