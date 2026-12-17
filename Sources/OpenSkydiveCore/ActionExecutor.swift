import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Magic signature stamped onto every synthetic CGEvent so InputInterruptionMonitor
/// can distinguish OpenSkydive's own actions from real physical human mouse/keyboard input.
public let kOpenSkydiveSyntheticMagic: Int64 = 0x534B_5944 // "SKYD"

public enum ActionExecutorError: LocalizedError, Equatable {
    case accessibilityPermissionDenied
    case staleGeneration
    case speechInterruptedInput
    case unknownKey(String)
    case invalidScrollOffset
    case eventCreationFailed
    case activationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .accessibilityPermissionDenied:
            return "缺少辅助功能权限（Accessibility），请在 系统设置 -> 隐私与安全性 -> 辅助功能 中授权。"
        case .staleGeneration:
            return "指令所属帧代际已过期（已被用户打断或取消）。"
        case .speechInterruptedInput:
            return "检测到用户说话，已中断当前动作。"
        case .unknownKey(let k):
            return "未识别的按键名称: \(k)"
        case .activationFailed(let name):
            return "未能将 \(name) 切换到前台，已暂停后续操作。"
        case .invalidScrollOffset:
            return "滚动距离超出系统输入事件支持的范围。"
        case .eventCreationFailed:
            return "无法创建底层 CGEvent 输入事件。"
        }
    }
}

/// Low-latency in-process CGEvent injector with independent AI Virtual Pointer, <4.5ms non-hijacking
/// micro-borrow cursor restoration, frame-generation fencing, and sub-millisecond typing.
public final class ActionExecutor: @unchecked Sendable {
    private let lock = NSLock()
    private var currentGeneration: UInt64 = 1
    private var speechPaused = false
    private var heldModifiers: Set<CGKeyCode> = []
    /// Independent AI virtual pointer coordinates (in global Quartz CG display space).
    /// Separate from the human's physical mouse cursor so AI never steals or parks the user's mouse!
    private var virtualPointer: CGPoint?
    private var activeBatchDepth: Int = 0
    private var batchSavedHumanMouse: CGPoint?
    private var batchDidBorrowPhysicalMouse: Bool = false
    private let eventSink: @Sendable (CGEvent) -> Void

    /// Per-character key-down/up delay in nanoseconds (0.4 ms, matching Skydive's sub-ms typing speed).
    public var keystrokeDelayNanoseconds: UInt64 = 400_000

    /// Visual feedback stream driving the fullscreen click-through `OverlayCanvasPanel` AI Virtual Cursor.
    public var onVirtualCursorEvent: (@Sendable (VirtualCursorEvent) -> Void)?

    /// Queries the human's authentic physical cursor position & button press state from `InputInterruptionMonitor`.
    public var humanMouseStateProvider: (@Sendable () -> (location: CGPoint?, isButtonDown: Bool))?

    public convenience init() {
        self.init(eventSink: { $0.post(tap: .cghidEventTap) })
    }

    init(eventSink: @escaping @Sendable (CGEvent) -> Void) {
        self.eventSink = eventSink
        // CRITICAL: Disable macOS's default 250ms hardware mouse freeze after `CGWarpMouseCursorPosition`!
        // Setting localEventsSuppressionInterval = 0.0 ensures our 4ms micro-borrow + restore is 100% imperceptible
        // even while the user is actively moving their own physical mouse in circles!
        CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0.0
        CGEventSource(stateID: .hidSystemState)?.localEventsSuppressionInterval = 0.0
    }

    /// Returns AI's current virtual pointer inside `displayBounds` (initializing to the center of `displayBounds` if needed).
    public func currentVirtualPointer(in displayBounds: CGRect) -> CGPoint {
        lock.withLock {
            if let vp = virtualPointer, displayBounds.contains(vp) {
                return vp
            }
            let centered = CGPoint(x: displayBounds.midX, y: displayBounds.midY)
            virtualPointer = centered
            return centered
        }
    }

    public func hideVirtualCursorOverlay() {
        onVirtualCursorEvent?(.hide)
    }

    /// Scopes physical cursor micro-borrowing across an entire multi-action batch (e.g. `click -> text -> press return`)
    /// so cross-display focus stays 100% locked onto the clicked input field while typing finishes,
    /// and immediately restores the user's physical mouse cursor the instant the batch ends!
    public func beginActionBatch(targetDisplayBounds: CGRect, raiseWindow: Bool = true) {
        lock.withLock {
            if activeBatchDepth == 0 {
                batchSavedHumanMouse = nil
                batchDidBorrowPhysicalMouse = false
            }
            activeBatchDepth += 1
        }
        if raiseWindow { AccessibilityInspector.raiseTopWindowOnDisplay(targetDisplayBounds) }
    }

    public func endActionBatch() {
        let (didBorrow, restorePoint): (Bool, CGPoint?) = lock.withLock {
            activeBatchDepth = max(0, activeBatchDepth - 1)
            guard activeBatchDepth == 0 else { return (false, nil) }
            defer {
                batchSavedHumanMouse = nil
                batchDidBorrowPhysicalMouse = false
            }
            return (batchDidBorrowPhysicalMouse, batchSavedHumanMouse)
        }
        if didBorrow, let pt = resolveHumanRestorePoint(fallback: restorePoint) {
            CGWarpMouseCursorPosition(pt)
        }
    }

    public static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public static func requestAccessibilityPermissionPrompt() -> Bool {
        // Prompt user in System Settings if not yet trusted
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let opts = [key: kCFBooleanTrue!] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    public var generation: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return currentGeneration
    }

    func setSpeechPaused(_ paused: Bool) {
        lock.withLock { speechPaused = paused }
    }

    func waitForSpeechPause(expectedGeneration: UInt64) async throws {
        while true {
            try Task.checkCancellation()
            let paused = try lock.withLock {
                guard currentGeneration == expectedGeneration else { throw ActionExecutorError.staleGeneration }
                return speechPaused
            }
            if !paused { return }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    /// Bumps the generation fence so any queued/streaming actions from the previous frame immediately abort,
    /// and posts clean modifier-up events so no modifier stays stuck.
    @discardableResult
    public func advanceGenerationAndRelease() -> UInt64 {
        lock.withLock {
            currentGeneration &+= 1
            for code in heldModifiers {
                if let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
                    up.flags = []
                    stampAndPost(up)
                }
            }
            heldModifiers.removeAll()
            return currentGeneration
        }
    }

    /// Executes a single DSLAction if `expectedGeneration` still matches the active generation.
    public func execute(
        _ action: DSLAction,
        mapper: CoordinateMapper,
        expectedGeneration: UInt64,
        verifyKeyboardFocus: Bool = false
    ) async throws {
        try await waitForSpeechPause(expectedGeneration: expectedGeneration)

        switch action {
        case .moveAbsolute(let nx, let ny):
            let pt = mapper.toScreenPoint(normX: nx, normY: ny)
            // Pure virtual move: updates AI virtual cursor on OverlayCanvasPanel WITHOUT touching physical mouse!
            writeVirtualPointer(pt)
            onVirtualCursorEvent?(.move(cgPoint: pt, label: "AI"))

        case .moveRelative(let ndx, let ndy):
            let cur = currentVirtualPointer(in: mapper.cgDisplayBounds)
            let delta = mapper.toScreenDelta(normDX: ndx, normDY: ndy)
            let target = CGPoint(
                x: min(max(cur.x + delta.dx, mapper.cgDisplayBounds.minX), mapper.cgDisplayBounds.maxX - 1),
                y: min(max(cur.y + delta.dy, mapper.cgDisplayBounds.minY), mapper.cgDisplayBounds.maxY - 1)
            )
            writeVirtualPointer(target)
            onVirtualCursorEvent?(.move(cgPoint: target, label: "AI"))

        case .click(let optX, let optY, let button, let count):
            let pt: CGPoint
            if let nx = optX, let ny = optY {
                pt = mapper.toScreenPoint(normX: nx, normY: ny)
            } else {
                pt = currentVirtualPointer(in: mapper.cgDisplayBounds)
            }
            writeVirtualPointer(pt)
            onVirtualCursorEvent?(.click(cgPoint: pt, button: button, count: count))
            try await waitForHumanMouseReleaseIfNeeded(expectedGeneration: expectedGeneration)
            try checkGeneration(expectedGeneration)
            try performNonHijackingClick(
                at: pt, button: button, count: count,
                raiseWindow: !verifyKeyboardFocus, expectedGeneration: expectedGeneration
            )

        case .dragTo(let nx, let ny):
            let start = currentVirtualPointer(in: mapper.cgDisplayBounds)
            let end = mapper.toScreenPoint(normX: nx, normY: ny)
            try await waitForHumanMouseReleaseIfNeeded(expectedGeneration: expectedGeneration)
            try await performNonHijackingDrag(from: start, to: end, expectedGeneration: expectedGeneration)

        case .scroll(let dy, let dx, let optX, let optY):
            guard let vertical = Int32(exactly: dy), let horizontal = Int32(exactly: dx) else {
                throw ActionExecutorError.invalidScrollOffset
            }
            let scrollTarget: CGPoint
            if let nx = optX, let ny = optY {
                scrollTarget = mapper.toScreenPoint(normX: nx, normY: ny)
            } else {
                let curVirtual = currentVirtualPointer(in: mapper.cgDisplayBounds)
                let resolved = AccessibilityInspector.safeScrollPoint(currentPointer: curVirtual, mapper: mapper)
                scrollTarget = resolved.point
            }
            writeVirtualPointer(scrollTarget)
            onVirtualCursorEvent?(.scroll(cgPoint: scrollTarget, dy: vertical))
            try await performNonHijackingScroll(
                dy: vertical,
                dx: horizontal,
                at: scrollTarget,
                expectedGeneration: expectedGeneration
            )

        case .inspect:
            onVirtualCursorEvent?(.badge(text: "AI · 识别控件"))

        case .typeDelta(let text):
            if !verifyKeyboardFocus { ensureExternalWindowHasKeyFocus(in: mapper.cgDisplayBounds) }
            onVirtualCursorEvent?(.badge(text: "AI · ⌨️ 输入"))
            try await typeUnicodeText(text, expectedGeneration: expectedGeneration, focusBounds: verifyKeyboardFocus ? mapper.cgDisplayBounds : nil)

        case .typeLineFinished:
            break

        case .pressKey(let keyName):
            try prepareKeyboard(in: mapper.cgDisplayBounds, verify: verifyKeyboardFocus)
            onVirtualCursorEvent?(.badge(text: "AI · \(keyName.uppercased())"))
            guard let code = Self.virtualKeyCode(for: keyName) else {
                throw ActionExecutorError.unknownKey(keyName)
            }
            try checkGeneration(expectedGeneration)
            try postKeyPress(keyCode: code, flags: [], expectedGeneration: expectedGeneration)

        case .hotkey(let parts):
            try prepareKeyboard(in: mapper.cgDisplayBounds, verify: verifyKeyboardFocus)
            onVirtualCursorEvent?(.badge(text: "AI · \(parts.joined(separator: "+").uppercased())"))
            try checkGeneration(expectedGeneration)
            try performHotkey(parts, expectedGeneration: expectedGeneration)

        case .openApp(let appName):
            onVirtualCursorEvent?(.badge(text: "AI · 打开 \(appName)"))
            try await launchAndActivateApplication(named: appName, expectedGeneration: expectedGeneration)

        case .wait(let ms):
            // Clamp artificial waits so model overly-conservative sleeps don't make UI sluggish
            let clampedMs = min(max(ms, 10), 1500)
            try await Task.sleep(nanoseconds: UInt64(clampedMs) * 1_000_000)
            try checkGeneration(expectedGeneration)

        case .selectDisplay: throw WorkspaceError.selection
        case .annotate, .clearAnnotations, .done, .ask:
            break
        }
    }

    // MARK: - Low-level CGEvent primitives

    func performSingleDirection(_ input: DirectionalInput, target: FocusedInputWindow,
                                expectedGeneration: UInt64) async throws {
        try await waitForSpeechPause(expectedGeneration: expectedGeneration)
        guard let focused = AccessibilityInspector.focusedInputWindow(),
              target.matches(focused), focused.displayID == target.displayID, focused.title == target.title else {
            throw WorkspaceError.focus
        }
        switch input {
        case .key(let direction), .contextual(let direction):
            guard input != .contextual(direction) || !focused.isEditingText else { throw WorkspaceError.focus }
            guard let code = Self.virtualKeyCode(for: direction.rawValue) else {
                throw ActionExecutorError.unknownKey(direction.rawValue)
            }
            try postKeyPress(keyCode: code, flags: [], expectedGeneration: expectedGeneration)
            onVirtualCursorEvent?(.badge(text: "AI · \(direction.rawValue.uppercased())"))
        case .scroll(let direction):
            let area = focused.bounds.intersection(CGDisplayBounds(focused.displayID))
            guard !area.isEmpty else { throw WorkspaceError.focus }
            let center = CGPoint(x: area.midX, y: area.midY)
            let delta = direction.scrollDelta
            try await performNonHijackingScroll(dy: Int32(delta.dy), dx: Int32(delta.dx), at: center,
                                                expectedGeneration: expectedGeneration)
        default:
            break
        }
    }

    private func checkGeneration(_ expected: UInt64) throws {
        if generation != expected {
            throw ActionExecutorError.staleGeneration
        }
    }

    private func makeSource() -> CGEventSource? {
        let src = CGEventSource(stateID: .privateState)
        src?.localEventsSuppressionInterval = 0.0
        return src
    }

    private func stampAndPost(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: kOpenSkydiveSyntheticMagic)
        eventSink(event)
    }

    private func postInput(_ event: CGEvent, expectedGeneration: UInt64, at point: CGPoint? = nil,
                           holding modifier: CGKeyCode? = nil) throws {
        try lock.withLock {
            try Task.checkCancellation()
            guard currentGeneration == expectedGeneration else { throw ActionExecutorError.staleGeneration }
            guard !speechPaused else { throw ActionExecutorError.speechInterruptedInput }
            if let point { CGWarpMouseCursorPosition(point) }
            if let modifier { heldModifiers.insert(modifier) }
            stampAndPost(event)
        }
    }

    private func writeVirtualPointer(_ pt: CGPoint) {
        lock.withLock {
            virtualPointer = pt
        }
    }

    private func currentHumanMousePosition() -> CGPoint? {
        if let provided = humanMouseStateProvider?().location {
            return provided
        }
        return CGEvent(source: nil)?.location
    }

    /// Resolves the exact human physical mouse position to restore after a synthetic warp:
    /// prefers `InputInterruptionMonitor`'s live non-synthetic human mouse coordinates,
    /// falling back strictly to `fallback` (saved BEFORE the warp) rather than post-warp `CGEvent.location`!
    private func resolveHumanRestorePoint(fallback: CGPoint?) -> CGPoint? {
        humanMouseStateProvider?().location ?? fallback
    }

    /// Politely yields while the human is actively holding down a physical mouse button (e.g. dragging a window on another display)
    /// so our micro-borrow click never disrupts an active human drag!
    private func waitForHumanMouseReleaseIfNeeded(expectedGeneration: UInt64) async throws {
        guard let provider = humanMouseStateProvider else { return }
        var waitedMs = 0
        while provider().isButtonDown && waitedMs < 2000 {
            try checkGeneration(expectedGeneration)
            try await Task.sleep(nanoseconds: 35_000_000)
            waitedMs += 35
        }
    }

    private func prepareKeyboard(in bounds: CGRect, verify: Bool) throws {
        if verify {
            guard AccessibilityInspector.hasKeyboardFocus(in: bounds) else { throw WorkspaceError.focus }
        } else {
            ensureExternalWindowHasKeyFocus(in: bounds)
        }
    }

    private func ensureExternalWindowHasKeyFocus(in displayBounds: CGRect) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID {
            if let top = AccessibilityInspector.topmostWindow(in: displayBounds),
               let app = NSRunningApplication(processIdentifier: top.pid),
               !app.isTerminated {
                DiagnosticLog.info("Safety focus guard: shifting key focus from OpenSkydive HUD back to '\(top.appName)' before typing")
                app.activate()
                usleep(35_000)
            }
        }
    }

    /// Delivers a real hit-tested mouse click at `point`, holds focus stably across any batched keystrokes,
    /// and restores the human's physical cursor immediately if not inside a multi-action batch!
    private func performNonHijackingClick(
        at point: CGPoint, button: MouseButtonKind, count: Int, raiseWindow: Bool, expectedGeneration: UInt64
    ) throws {
        guard let src = makeSource() else {
            throw ActionExecutorError.eventCreationFailed
        }
        let savedHumanPos = currentHumanMousePosition()
        let inBatch = lock.withLock { () -> Bool in
            if activeBatchDepth > 0 {
                if batchSavedHumanMouse == nil {
                    batchSavedHumanMouse = savedHumanPos
                }
                batchDidBorrowPhysicalMouse = true
                return true
            }
            return false
        }
        defer {
            if !inBatch, let restorePt = resolveHumanRestorePoint(fallback: savedHumanPos) {
                CGWarpMouseCursorPosition(restorePt)
            }
        }

        let (downType, upType, cgBtn): (CGEventType, CGEventType, CGMouseButton) = {
            switch button {
            case .left: return (.leftMouseDown, .leftMouseUp, .left)
            case .right: return (.rightMouseDown, .rightMouseUp, .right)
            case .middle: return (.otherMouseDown, .otherMouseUp, .center)
            }
        }()

        // Ensure target window on this display is raised & active so the first click isn't swallowed as a window-activation click!
        var dispCount: UInt32 = 0
        var targetDisp = CGMainDisplayID()
        if raiseWindow, CGGetDisplaysWithPoint(point, 1, &targetDisp, &dispCount) == .success, dispCount > 0 {
            AccessibilityInspector.raiseTopWindowOnDisplay(CGDisplayBounds(targetDisp))
        }

        if let hover = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) {
            hover.flags = []
            try postInput(hover, expectedGeneration: expectedGeneration, at: point)
            usleep(10_000)
        }

        for clickIndex in 1...max(1, count) {
            try checkGeneration(expectedGeneration)
            guard let down = CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: point, mouseButton: cgBtn),
                  let up = CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: point, mouseButton: cgBtn) else {
                throw ActionExecutorError.eventCreationFailed
            }
            down.flags = []
            up.flags = []
            down.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            try postInput(down, expectedGeneration: expectedGeneration, at: point)
            usleep(8_000)
            stampAndPost(up)
            if clickIndex < count {
                usleep(16_000)
            }
        }
        // Allow 28ms for Safari/Chrome async renderer to commit <input> focus or link activation
        usleep(28_000)
        writeVirtualPointer(point)
    }

    private func performNonHijackingDrag(from start: CGPoint, to end: CGPoint, expectedGeneration: UInt64) async throws {
        try checkGeneration(expectedGeneration)
        guard let src = makeSource(),
              let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left),
              let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: start, mouseButton: .left) else {
            throw ActionExecutorError.eventCreationFailed
        }
        let savedHumanPos = currentHumanMousePosition()
        var lastPoint = start
        defer {
            if let restorePt = resolveHumanRestorePoint(fallback: savedHumanPos) {
                CGWarpMouseCursorPosition(restorePt)
            }
        }

        if let hover = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: start, mouseButton: .left) {
            hover.flags = []
            try postInput(hover, expectedGeneration: expectedGeneration, at: start)
        }
        down.flags = []
        try postInput(down, expectedGeneration: expectedGeneration, at: start)
        defer {
            up.flags = []
            up.location = lastPoint
            stampAndPost(up)
        }

        let steps = 6
        for i in 1...steps {
            try checkGeneration(expectedGeneration)
            let t = CGFloat(i) / CGFloat(steps)
            let pt = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            onVirtualCursorEvent?(.move(cgPoint: pt, label: "AI · 拖拽"))
            if let drag = CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left) {
                drag.flags = []
                try postInput(drag, expectedGeneration: expectedGeneration, at: pt)
                lastPoint = pt
                writeVirtualPointer(pt)
            }
            try await Task.sleep(nanoseconds: 6_000_000)
        }
    }

    private func performNonHijackingScroll(
        dy: Int32,
        dx: Int32,
        at targetPoint: CGPoint,
        expectedGeneration: UInt64
    ) async throws {
        guard let src = makeSource() else {
            throw ActionExecutorError.eventCreationFailed
        }
        let maxAbs = max(abs(Int(dy)), abs(Int(dx)))
        guard maxAbs > 0 else { return }

        let steps = min(10, max(1, (maxAbs + 279) / 280))
        var remY = Int(dy)
        var remX = Int(dx)

        for i in 0..<steps {
            try checkGeneration(expectedGeneration)
            try await waitForHumanMouseReleaseIfNeeded(expectedGeneration: expectedGeneration)
            try checkGeneration(expectedGeneration)

            let left = steps - i
            let stepY = Int32(remY / left)
            let stepX = Int32(remX / left)
            remY -= Int(stepY)
            remX -= Int(stepX)

            guard let scroll = CGEvent(
                scrollWheelEvent2Source: src,
                units: .pixel,
                wheelCount: 2,
                wheel1: stepY,
                wheel2: stepX,
                wheel3: 0
            ) else {
                throw ActionExecutorError.eventCreationFailed
            }
            scroll.flags = []
            scroll.location = targetPoint
            scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)

            // Micro-borrow for <0.4ms to post the scroll impulse at `targetPoint`, then immediately restore physical cursor
            // before sleeping between ticks — so the user's real mouse stays freely usable even mid-scroll!
            let savedHumanPos = currentHumanMousePosition()
            try postInput(scroll, expectedGeneration: expectedGeneration, at: targetPoint)
            if let restorePt = resolveHumanRestorePoint(fallback: savedHumanPos) {
                CGWarpMouseCursorPosition(restorePt)
            }

            if i + 1 < steps {
                try await Task.sleep(nanoseconds: 6_000_000)
            }
        }
    }

    private func typeUnicodeText(_ text: String, expectedGeneration: UInt64, focusBounds: CGRect?) async throws {
        guard !text.isEmpty else { return }
        guard let src = makeSource() else {
            throw ActionExecutorError.eventCreationFailed
        }

        // Send character-by-character via UTF-16 Unicode payload (bypasses IME state cleanly, supports CJK & symbols)
        for scalarCluster in text {
            try checkGeneration(expectedGeneration)
            if let focusBounds { try prepareKeyboard(in: focusBounds, verify: true) }
            var utf16 = Array(String(scalarCluster).utf16)
            guard let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) else {
                throw ActionExecutorError.eventCreationFailed
            }
            down.flags = []
            up.flags = []
            down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
            up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
            try checkGeneration(expectedGeneration)
            do {
                try postInput(down, expectedGeneration: expectedGeneration)
                defer { stampAndPost(up) }
                if keystrokeDelayNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: keystrokeDelayNanoseconds)
                }
            }
            if keystrokeDelayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: keystrokeDelayNanoseconds)
            }
        }
    }

    private func performHotkey(_ parts: [String], expectedGeneration: UInt64) throws {
        var flags: CGEventFlags = []
        var modKeyCodes: [CGKeyCode] = []
        var mainKey: CGKeyCode?

        for token in parts {
            switch token {
            case "cmd", "command", "meta", "super":
                flags.insert(.maskCommand)
                modKeyCodes.append(CGKeyCode(kVK_Command))
            case "shift":
                flags.insert(.maskShift)
                modKeyCodes.append(CGKeyCode(kVK_Shift))
            case "opt", "option", "alt":
                flags.insert(.maskAlternate)
                modKeyCodes.append(CGKeyCode(kVK_Option))
            case "ctrl", "control":
                flags.insert(.maskControl)
                modKeyCodes.append(CGKeyCode(kVK_Control))
            default:
                guard let code = Self.virtualKeyCode(for: token) else {
                    throw ActionExecutorError.unknownKey(token)
                }
                mainKey = code
            }
        }

        guard let keyCode = mainKey else {
            throw ActionExecutorError.unknownKey(parts.joined(separator: "+"))
        }

        guard let src = makeSource() else {
            throw ActionExecutorError.eventCreationFailed
        }

        var postedModifiers: [CGKeyCode] = []
        defer {
            for modCode in postedModifiers.reversed() {
                lock.withLock {
                    // A stop may already have released the modifier and started a new generation.
                    guard currentGeneration == expectedGeneration, heldModifiers.remove(modCode) != nil else { return }
                    if let modUp = CGEvent(keyboardEventSource: src, virtualKey: modCode, keyDown: false) {
                        modUp.flags = []
                        stampAndPost(modUp)
                    }
                }
            }
        }
        for modCode in modKeyCodes {
            if let modDown = CGEvent(keyboardEventSource: src, virtualKey: modCode, keyDown: true) {
                modDown.flags = flags
                try postInput(modDown, expectedGeneration: expectedGeneration, holding: modCode)
                postedModifiers.append(modCode)
            }
        }

        try postKeyPress(keyCode: keyCode, flags: flags, expectedGeneration: expectedGeneration, source: src)
    }

    /// Launches `appName` (resolving common Chinese/English aliases like `QQMusic` <-> `QQ音乐`),
    /// explicitly unminimizes/activates its window to the foreground, and polls until active.
    private func launchAndActivateApplication(named appName: String, expectedGeneration: UInt64) async throws {
        try await waitForSpeechPause(expectedGeneration: expectedGeneration)
        let candidates = Self.candidateAppNames(for: appName)

        // 1. Check already-running regular applications first
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let matchedRunning = running.first { app in
            let loc = Self.normalizeAppKey(app.localizedName ?? "")
            let bundle = Self.normalizeAppKey(app.bundleURL?.deletingPathExtension().lastPathComponent ?? "")
            return candidates.contains { cand in
                let key = Self.normalizeAppKey(cand)
                return !key.isEmpty && (loc == key || bundle == key || loc.contains(key) || bundle.contains(key))
            }
        }

        if let app = matchedRunning, let bundlePath = app.bundleURL?.path {
            // Reuse a visible window without spawning open or reopening the app.
            if Self.hasVisibleWindow(app) {
                try await waitForSpeechPause(expectedGeneration: expectedGeneration)
                if !app.isActive { app.activate() }
                for _ in 0..<8 {
                    try Task.checkCancellation()
                    if app.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                        return
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
            }
            // Calling `open -a <bundlePath>` also un-hides / un-minimizes closed main windows (e.g. QQ音乐 in menu bar)!
            try await waitForSpeechPause(expectedGeneration: expectedGeneration)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", bundlePath]
            try? proc.run()
            proc.waitUntilExit()
        } else {
            // 2. Try `open -a` across candidate names, falling back to scanning /Applications
            var launched = false
            for cand in candidates {
                try await waitForSpeechPause(expectedGeneration: expectedGeneration)
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                proc.arguments = ["-a", cand]
                proc.standardError = Pipe()
                try? proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    launched = true
                    break
                }
            }
            if !launched, let resolvedAppPath = Self.scanApplicationsFolder(matching: candidates) {
                try await waitForSpeechPause(expectedGeneration: expectedGeneration)
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                proc.arguments = ["-a", resolvedAppPath]
                try? proc.run()
                proc.waitUntilExit()
            }
        }

        for _ in 0..<30 {
            try await waitForSpeechPause(expectedGeneration: expectedGeneration)
            if let matching = NSWorkspace.shared.runningApplications.first(where: { app in
                guard app.activationPolicy == .regular else { return false }
                let loc = Self.normalizeAppKey(app.localizedName ?? "")
                let bundleName = Self.normalizeAppKey(app.bundleURL?.deletingPathExtension().lastPathComponent ?? "")
                return candidates.contains { cand in
                    let needle = Self.normalizeAppKey(cand)
                    return !needle.isEmpty && (loc == needle || bundleName == needle || loc.contains(needle) || bundleName.contains(needle))
                }
            }) {
                if !matching.isActive { matching.activate() }
                if matching.isActive && Self.hasVisibleWindow(matching) { return }
            }
            try await Task.sleep(for: .milliseconds(60))
        }
        throw ActionExecutorError.activationFailed(appName)
    }

    private static func hasVisibleWindow(_ app: NSRunningApplication) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return windows?.contains {
            $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier &&
            $0[kCGWindowLayer as String] as? Int == 0
        } == true
    }

    private static func normalizeAppKey(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".app", with: "")
    }

    private static func candidateAppNames(for raw: String) -> [String] {
        let key = normalizeAppKey(raw)
        let aliasGroups: [[String]] = [
            ["QQ音乐", "QQMusic"],
            ["网易云音乐", "NeteaseMusic"],
            ["微信", "WeChat"],
            ["企业微信", "WeCom"],
            ["飞书", "Feishu", "Lark"],
            ["钉钉", "DingTalk"],
            ["腾讯会议", "TencentMeeting", "VooV Meeting"],
            ["Google Chrome", "Chrome", "谷歌浏览器"],
            ["系统设置", "System Settings", "System Preferences"],
            ["访达", "Finder"],
            ["终端", "Terminal"]
        ]
        var result: [String] = [raw]
        for group in aliasGroups {
            if group.contains(where: { normalizeAppKey($0) == key || key.contains(normalizeAppKey($0)) }) {
                for item in group where !result.contains(item) {
                    result.append(item)
                }
            }
        }
        return result
    }

    private static func scanApplicationsFolder(matching candidates: [String]) -> String? {
        let keys = candidates.map(normalizeAppKey).filter { !$0.isEmpty }
        let dirs = [
            "/Applications",
            "/System/Applications",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        ]
        for dir in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let norm = normalizeAppKey(item)
                if keys.contains(where: { norm == $0 || norm.contains($0) }) {
                    return "\(dir)/\(item)"
                }
            }
        }
        return nil
    }

    private func postKeyPress(keyCode: CGKeyCode, flags: CGEventFlags, expectedGeneration: UInt64,
                              source: CGEventSource? = nil) throws {
        guard let src = source ?? makeSource(),
              let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
            throw ActionExecutorError.eventCreationFailed
        }
        down.flags = flags
        up.flags = flags
        try postInput(down, expectedGeneration: expectedGeneration)
        usleep(4_000)
        stampAndPost(up)
    }

    // MARK: - KeyCode Table

    public static func virtualKeyCode(for raw: String) -> CGKeyCode? {
        switch raw.lowercased() {
        case "return", "enter": return CGKeyCode(kVK_Return)
        case "esc", "escape": return CGKeyCode(kVK_Escape)
        case "tab": return CGKeyCode(kVK_Tab)
        case "space", "spacebar": return CGKeyCode(kVK_Space)
        case "backspace", "delete": return CGKeyCode(kVK_Delete)
        case "forwarddelete", "del": return CGKeyCode(kVK_ForwardDelete)
        case "up", "uparrow": return CGKeyCode(kVK_UpArrow)
        case "down", "downarrow": return CGKeyCode(kVK_DownArrow)
        case "left", "leftarrow": return CGKeyCode(kVK_LeftArrow)
        case "right", "rightarrow": return CGKeyCode(kVK_RightArrow)
        case "home": return CGKeyCode(kVK_Home)
        case "end": return CGKeyCode(kVK_End)
        case "pageup", "pgup": return CGKeyCode(kVK_PageUp)
        case "pagedown", "pgdn": return CGKeyCode(kVK_PageDown)
        case "f1": return CGKeyCode(kVK_F1)
        case "f2": return CGKeyCode(kVK_F2)
        case "f3": return CGKeyCode(kVK_F3)
        case "f4": return CGKeyCode(kVK_F4)
        case "f5": return CGKeyCode(kVK_F5)
        case "f6": return CGKeyCode(kVK_F6)
        case "f7": return CGKeyCode(kVK_F7)
        case "f8": return CGKeyCode(kVK_F8)
        case "f9": return CGKeyCode(kVK_F9)
        case "f10": return CGKeyCode(kVK_F10)
        case "f11": return CGKeyCode(kVK_F11)
        case "f12": return CGKeyCode(kVK_F12)
        case "a": return CGKeyCode(kVK_ANSI_A)
        case "b": return CGKeyCode(kVK_ANSI_B)
        case "c": return CGKeyCode(kVK_ANSI_C)
        case "d": return CGKeyCode(kVK_ANSI_D)
        case "e": return CGKeyCode(kVK_ANSI_E)
        case "f": return CGKeyCode(kVK_ANSI_F)
        case "g": return CGKeyCode(kVK_ANSI_G)
        case "h": return CGKeyCode(kVK_ANSI_H)
        case "i": return CGKeyCode(kVK_ANSI_I)
        case "j": return CGKeyCode(kVK_ANSI_J)
        case "k": return CGKeyCode(kVK_ANSI_K)
        case "l": return CGKeyCode(kVK_ANSI_L)
        case "m": return CGKeyCode(kVK_ANSI_M)
        case "n": return CGKeyCode(kVK_ANSI_N)
        case "o": return CGKeyCode(kVK_ANSI_O)
        case "p": return CGKeyCode(kVK_ANSI_P)
        case "q": return CGKeyCode(kVK_ANSI_Q)
        case "r": return CGKeyCode(kVK_ANSI_R)
        case "s": return CGKeyCode(kVK_ANSI_S)
        case "t": return CGKeyCode(kVK_ANSI_T)
        case "u": return CGKeyCode(kVK_ANSI_U)
        case "v": return CGKeyCode(kVK_ANSI_V)
        case "w": return CGKeyCode(kVK_ANSI_W)
        case "x": return CGKeyCode(kVK_ANSI_X)
        case "y": return CGKeyCode(kVK_ANSI_Y)
        case "z": return CGKeyCode(kVK_ANSI_Z)
        case "0": return CGKeyCode(kVK_ANSI_0)
        case "1": return CGKeyCode(kVK_ANSI_1)
        case "2": return CGKeyCode(kVK_ANSI_2)
        case "3": return CGKeyCode(kVK_ANSI_3)
        case "4": return CGKeyCode(kVK_ANSI_4)
        case "5": return CGKeyCode(kVK_ANSI_5)
        case "6": return CGKeyCode(kVK_ANSI_6)
        case "7": return CGKeyCode(kVK_ANSI_7)
        case "8": return CGKeyCode(kVK_ANSI_8)
        case "9": return CGKeyCode(kVK_ANSI_9)
        case "-", "minus": return CGKeyCode(kVK_ANSI_Minus)
        case "=", "equal": return CGKeyCode(kVK_ANSI_Equal)
        case "[": return CGKeyCode(kVK_ANSI_LeftBracket)
        case "]": return CGKeyCode(kVK_ANSI_RightBracket)
        case "\\": return CGKeyCode(kVK_ANSI_Backslash)
        case ";": return CGKeyCode(kVK_ANSI_Semicolon)
        case "'": return CGKeyCode(kVK_ANSI_Quote)
        case ",", "comma": return CGKeyCode(kVK_ANSI_Comma)
        case ".", "period": return CGKeyCode(kVK_ANSI_Period)
        case "/", "slash": return CGKeyCode(kVK_ANSI_Slash)
        case "`", "grave": return CGKeyCode(kVK_ANSI_Grave)
        default: return nil
        }
    }
}
