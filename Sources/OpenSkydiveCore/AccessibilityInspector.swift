import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct InspectedUIElement: Sendable, Equatable {
    public let role: String
    public let label: String
    public let normX: Int
    public let normY: Int
    public let normWidth: Int
    public let normHeight: Int
}

/// On-demand macOS Accessibility (`AXUIElement`) inspector & window geometry helper.
/// Modeled after Skydive's on-demand `inspect` primitive: zero overhead during normal turns,
/// exact sub-pixel UI element coordinates (`0..1000` normalized) when dense links/buttons appear.
/// AX elements are system handles and can be checked from the input executor.
struct FocusedInputWindow: @unchecked Sendable {
    let pid: pid_t
    let window: AXUIElement
    let title: String
    let bounds: CGRect
    let displayID: CGDirectDisplayID
    let isEditingText: Bool

    func matches(_ other: Self) -> Bool {
        pid == other.pid && CFEqual(window, other.window)
    }
}

public enum AccessibilityInspector {

    /// Finds the primary normal (`layer == 0`) external application window on `displayBounds`.
    /// IMPORTANT: Filters out macOS Fullscreen companion toolbar strips (`NSToolbarFullScreenWindow`, height ~80..180pt)
    /// and selects the main content window of the frontmost app on `displayBounds`!
    public static func topmostWindow(in displayBounds: CGRect) -> (pid: pid_t, appName: String, bounds: CGRect)? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let winList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var frontOwnerPID: pid_t?
        var frontAppName: String = "App"
        var bestBounds: CGRect = .zero
        var bestArea: CGFloat = 0

        for win in winList {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != ownPID,
                  let layer = win[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = win[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 240, rect.height >= 220 else {
                continue
            }
            let clipped = rect.intersection(displayBounds)
            guard !clipped.isNull,
                  clipped.width >= 200,
                  clipped.height >= 200,
                  displayBounds.contains(CGPoint(x: rect.midX, y: rect.midY)) else {
                continue
            }

            if frontOwnerPID == nil {
                frontOwnerPID = ownerPID
                frontAppName = (win[kCGWindowOwnerName as String] as? String) ?? "App"
            }

            // Among windows belonging to this frontmost app on `displayBounds`, pick the main content window (largest area)
            if ownerPID == frontOwnerPID {
                let area = clipped.width * clipped.height
                if area > bestArea {
                    bestArea = area
                    bestBounds = rect
                }
            }
        }

        if let pid = frontOwnerPID, bestArea > 0 {
            return (pid, frontAppName, bestBounds)
        }
        return nil
    }

    /// Explicitly raises and focuses the main `AXWindow` lying on `displayBounds` (crucial when an app like Chrome
    /// has multiple windows across 3 monitors so clicks & keystrokes target Display 3's window, not Display 2's!).
    public static func raiseTopWindowOnDisplay(_ displayBounds: CGRect) {
        guard let top = topmostWindow(in: displayBounds) else { return }
        if let app = NSRunningApplication(processIdentifier: top.pid), !app.isTerminated, !app.isActive {
            app.activate()
        }
        guard AXIsProcessTrusted() else { return }
        let axApp = AXUIElementCreateApplication(top.pid)
        AXUIElementSetMessagingTimeout(axApp, 0.05)
        if let wins = elementArrayAttr(axApp, kAXWindowsAttribute as CFString) {
            for w in wins {
                if let r = frameOf(w),
                   r.height >= 220,
                   displayBounds.contains(CGPoint(x: r.midX, y: r.midY)) {
                    _ = AXUIElementPerformAction(w, kAXRaiseAction as CFString)
                    _ = AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
                    _ = AXUIElementSetAttributeValue(w, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    break
                }
            }
        }
    }

    static func hasKeyboardFocus(in bounds: CGRect) -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        guard let window = elementAttr(app, kAXFocusedWindowAttribute as CFString),
              let frame = frameOf(window) else { return false }
        return bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    static func focusedInputWindow() -> FocusedInputWindow? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        guard let window = elementAttr(app, kAXFocusedWindowAttribute as CFString),
              let bounds = frameOf(window), !bounds.isEmpty else { return nil }
        var count: UInt32 = 0
        var displayID: CGDirectDisplayID = 0
        guard CGGetDisplaysWithPoint(CGPoint(x: bounds.midX, y: bounds.midY), 1, &displayID, &count) == .success,
              count == 1 else { return nil }
        let role = elementAttr(app, kAXFocusedUIElementAttribute as CFString)
            .flatMap { stringAttr($0, kAXRoleAttribute as CFString) }
        return FocusedInputWindow(pid: pid, window: window, title: stringAttr(window, kAXTitleAttribute as CFString) ?? "",
                                  bounds: bounds, displayID: displayID,
                                  isEditingText: ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(role ?? ""))
    }

    /// Returns a compact 1-line summary of the active window's normalized `0..1000` bounding box on `mapper.cgDisplayBounds`,
    /// preventing models from confusing "top of a floating app window" with `y=0` of the entire monitor!
    public static func activeWindowNormalizedBoundsSummary(mapper: CoordinateMapper) -> String? {
        guard let top = topmostWindow(in: mapper.cgDisplayBounds) else {
            return nil
        }
        let clipped = top.bounds.intersection(mapper.cgDisplayBounds)
        guard !clipped.isNull, clipped.width > 10, clipped.height > 10 else {
            return nil
        }
        let tl = mapper.toNormalized(screenPoint: CGPoint(x: clipped.minX, y: clipped.minY))
        let br = mapper.toNormalized(screenPoint: CGPoint(x: clipped.maxX, y: clipped.maxY))
        return "ActiveWindow(\(top.appName) in 0..1000): x=\(tl.x)..\(br.x), y=\(tl.y)..\(br.y)"
    }

    /// Returns a safe scrollable content-area point inside the topmost window on `displayBounds`,
    /// avoiding titlebars, browser tab strips, address bars, and outer margins.
    public static func safeScrollPoint(currentPointer: CGPoint, mapper: CoordinateMapper) -> (point: CGPoint, didReposition: Bool) {
        let displayBounds = mapper.cgDisplayBounds

        if let topWin = topmostWindow(in: displayBounds) {
            let win = topWin.bounds.intersection(displayBounds)
            // Inset top by 96pt (clears macOS titlebar + Chrome tabs + URL bar + sticky web nav)
            // and sides by 12% of width (clears left/right fixed sidebars or scroll gutters)
            let topInset = min(96.0, win.height * 0.24)
            let bottomInset = min(36.0, win.height * 0.10)
            let sideInset = min(90.0, win.width * 0.14)
            let safeRect = CGRect(
                x: win.minX + sideInset,
                y: win.minY + topInset,
                width: max(40, win.width - sideInset * 2),
                height: max(40, win.height - topInset - bottomInset)
            )
            if safeRect.contains(currentPointer) {
                return (currentPointer, false)
            }
            let target = CGPoint(x: safeRect.midX, y: safeRect.midY)
            return (target, true)
        }

        // Fallback if no normal window metadata was matched: check normalized safe zone
        let norm = mapper.toNormalized(screenPoint: currentPointer)
        if displayBounds.contains(currentPointer),
           (140...860).contains(norm.x),
           (220...920).contains(norm.y) {
            return (currentPointer, false)
        }
        return (mapper.toScreenPoint(normX: 500, normY: 540), true)
    }

    /// Walks the active window's `AXUIElement` tree on the target display within a strict `~90ms` time budget
    /// and returns a compact Micro-DSL-friendly summary of clickable/interactive elements with exact `0..1000` coordinates.
    public static func inspectInteractiveElements(
        mapper: CoordinateMapper,
        focusNormalized: (x: Double, y: Double)? = nil,
        maxElements: Int = 44,
        timeBudgetMs: Double = 95.0,
        requireTargetDisplay: Bool = false
    ) -> String {
        guard AXIsProcessTrusted() else {
            return "[AX Inspect unavailable: Accessibility permission not granted]"
        }

        let start = ContinuousClock.now
        let displayBounds = mapper.cgDisplayBounds
        let targetInfo = topmostWindow(in: displayBounds)
        let pid: pid_t
        let appName: String

        if let info = targetInfo {
            pid = info.pid
            appName = info.appName
        } else if !requireTargetDisplay, let front = NSWorkspace.shared.frontmostApplication,
                  front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            pid = front.processIdentifier
            appName = front.localizedName ?? "App"
        } else {
            return "[AX Inspect: No target application window found on active display]"
        }

        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.075)

        // Enable Chromium / Electron DOM accessibility tree lazily when `inspect` is invoked
        _ = AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        guard let rootWindow = resolveTargetAXWindow(axApp: axApp, displayBounds: displayBounds, requireTargetDisplay: requireTargetDisplay) else {
            return "[AX Inspect: \(appName) exposed no accessible window]"
        }

        var collected: [InspectedUIElement] = []
        var queue: [(element: AXUIElement, depth: Int)] = [(rootWindow, 0)]
        var head = 0
        let maxVisited = 850
        let maxDepth = 16

        while head < queue.count && head < maxVisited {
            if elapsedMs(since: start) >= timeBudgetMs {
                break
            }
            let (node, depth) = queue[head]
            head += 1

            let roleRaw = stringAttr(node, kAXRoleAttribute as CFString) ?? ""

            if let item = extractInteractiveElement(
                node: node,
                roleRaw: roleRaw,
                mapper: mapper,
                includeStaticText: focusNormalized != nil
            ) {
                if !isDuplicate(item, in: collected) {
                    collected.append(item)
                }
            }

            guard depth < maxDepth else { continue }

            // Expand visible children (`AXVisibleChildren` first for ScrollAreas/WebAreas if available, else `AXChildren`)
            let children = childrenOf(node, roleRaw: roleRaw)
            for child in children {
                if queue.count >= maxVisited { break }
                queue.append((child, depth + 1))
            }
        }

        guard !collected.isEmpty else {
            return "[AX Inspect (\(appName)): 0 interactive elements exposed — use visual coordinates]"
        }

        let selected: [InspectedUIElement]
        let header: String
        if let focus = focusNormalized {
            let ranked = collected.sorted { a, b in
                let da = hypot(Double(a.normX) - focus.x, Double(a.normY) - focus.y)
                let db = hypot(Double(b.normX) - focus.x, Double(b.normY) - focus.y)
                return da < db
            }
            let nearby = ranked.filter {
                hypot(Double($0.normX) - focus.x, Double($0.normY) - focus.y) <= 340.0
            }
            let pool = nearby.isEmpty ? ranked : nearby
            selected = Array(pool.prefix(maxElements))
            header = "[AX Elements near \(Int(focus.x.rounded())),\(Int(focus.y.rounded())) in \(appName) — click exact X,Y]"
        } else {
            let sorted = collected.sorted { a, b in
                let rowA = a.normY / 20
                let rowB = b.normY / 20
                if rowA != rowB { return rowA < rowB }
                return a.normX < b.normX
            }
            selected = Array(sorted.prefix(maxElements))
            header = "[AX Interactive Elements in \(appName) — click exact X,Y]"
        }

        var lines: [String] = [header]
        lines.reserveCapacity(selected.count + 1)
        for el in selected {
            lines.append("- \(el.role) \"\(el.label)\" @ \(el.normX),\(el.normY)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - AX Helpers

    private static func resolveTargetAXWindow(axApp: AXUIElement, displayBounds: CGRect, requireTargetDisplay: Bool) -> AXUIElement? {
        var candidates: [AXUIElement] = []
        if let focused = elementAttr(axApp, kAXFocusedWindowAttribute as CFString) {
            candidates.append(focused)
        }
        if let main = elementAttr(axApp, kAXMainWindowAttribute as CFString) {
            candidates.append(main)
        }
        if let list = elementArrayAttr(axApp, kAXWindowsAttribute as CFString) {
            candidates.append(contentsOf: list)
        }

        // Prefer a window whose center sits on our locked/active display
        for win in candidates {
            if let rect = frameOf(win),
               displayBounds.contains(CGPoint(x: rect.midX, y: rect.midY)) {
                return win
            }
        }
        return requireTargetDisplay ? nil : candidates.first
    }

    private static func extractInteractiveElement(
        node: AXUIElement,
        roleRaw: String,
        mapper: CoordinateMapper,
        includeStaticText: Bool
    ) -> InspectedUIElement? {
        let shortRole: String? = {
            switch roleRaw {
            case "AXLink":
                return "Link"
            case "AXButton", "AXPopUpButton", "AXMenuButton", "AXDisclosureTriangle":
                return "Button"
            case "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox":
                return "Input"
            case "AXRadioButton", "AXTab":
                return "Tab"
            case "AXMenuItem":
                return "Menu"
            case "AXCheckBox", "AXSwitch":
                return "Toggle"
            case "AXStaticText", "AXHeading":
                return includeStaticText ? "Text" : nil
            default:
                return nil
            }
        }()

        guard let role = shortRole,
              let rect = frameOf(node),
              rect.width >= 6, rect.height >= 6,
              rect.width <= mapper.cgDisplayBounds.width * 0.96,
              rect.height <= mapper.cgDisplayBounds.height * 0.85 else {
            return nil
        }

        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard mapper.cgDisplayBounds.contains(center) else {
            return nil
        }

        let rawLabel = bestLabel(for: node, role: role)
        if rawLabel.isEmpty && role != "Input" {
            return nil
        }
        let cleanedLabel = cleanLabel(rawLabel.isEmpty ? "(input)" : rawLabel)

        let normCenter = mapper.toNormalized(screenPoint: center)
        let normW = max(1, Int(((rect.width / max(1, mapper.cgDisplayBounds.width)) * 1000.0).rounded()))
        let normH = max(1, Int(((rect.height / max(1, mapper.cgDisplayBounds.height)) * 1000.0).rounded()))

        return InspectedUIElement(
            role: role,
            label: cleanedLabel,
            normX: normCenter.x,
            normY: normCenter.y,
            normWidth: normW,
            normHeight: normH
        )
    }

    private static func bestLabel(for node: AXUIElement, role: String) -> String {
        for attr in [
            kAXTitleAttribute as CFString,
            kAXDescriptionAttribute as CFString,
            kAXPlaceholderValueAttribute as CFString
        ] {
            if let s = stringAttr(node, attr)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        if let val = stringAttr(node, kAXValueAttribute as CFString)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !val.isEmpty,
           val.count <= 90 {
            return val
        }
        // Many AXLink / AXButton nodes wrap a single AXStaticText child holding the visible link text
        if role == "Link" || role == "Button" {
            if let kids = elementArrayAttr(node, kAXChildrenAttribute as CFString) {
                for kid in kids.prefix(4) {
                    if let s = (stringAttr(kid, kAXValueAttribute as CFString) ?? stringAttr(kid, kAXTitleAttribute as CFString))?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !s.isEmpty {
                        return s
                    }
                }
            }
        }
        return ""
    }

    private static func cleanLabel(_ raw: String) -> String {
        let singleLine = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\"", with: "'")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        if singleLine.count <= 68 {
            return singleLine
        }
        return String(singleLine.prefix(65)) + "..."
    }

    private static func isDuplicate(_ candidate: InspectedUIElement, in list: [InspectedUIElement]) -> Bool {
        list.contains { existing in
            existing.label == candidate.label
                && abs(existing.normX - candidate.normX) <= 6
                && abs(existing.normY - candidate.normY) <= 6
        }
    }

    private static func childrenOf(_ node: AXUIElement, roleRaw: String) -> [AXUIElement] {
        if roleRaw == "AXScrollArea" || roleRaw == "AXWebArea" || roleRaw == "AXList" || roleRaw == "AXOutline" {
            if let vis = elementArrayAttr(node, kAXVisibleChildrenAttribute as CFString), !vis.isEmpty {
                return Array(vis.prefix(80))
            }
        }
        if let all = elementArrayAttr(node, kAXChildrenAttribute as CFString) {
            return Array(all.prefix(80))
        }
        return []
    }

    private static func frameOf(_ node: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(node, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }

    static func focusedBrowserTitle(pid: pid_t) -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier == pid,
              ["com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac"].contains(app.bundleIdentifier ?? "") else { return nil }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.06)
        guard let window = elementAttr(element, kAXFocusedWindowAttribute as CFString) else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.06)
        return stringAttr(window, kAXTitleAttribute as CFString)
    }

    private static func stringAttr(_ node: AXUIElement, _ attr: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, attr, &ref) == .success,
              let str = ref as? String else {
            return nil
        }
        return str
    }

    private static func elementAttr(_ node: AXUIElement, _ attr: CFString) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, attr, &ref) == .success,
              let val = ref,
              CFGetTypeID(val) == AXUIElementGetTypeID() else {
            return nil
        }
        return (val as! AXUIElement)
    }

    private static func elementArrayAttr(_ node: AXUIElement, _ attr: CFString) -> [AXUIElement]? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, attr, &ref) == .success,
              let arr = ref as? [AXUIElement] else {
            return nil
        }
        return arr
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: .now)
        return Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1_000_000_000_000_000.0
    }
}
