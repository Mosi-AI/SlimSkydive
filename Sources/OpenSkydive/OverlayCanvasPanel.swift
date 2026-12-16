import AppKit
import CoreGraphics
import OpenSkydiveCore
import QuartzCore

/// Fullscreen, transparent, click-through (`ignoresMouseEvents = true`) overlay window
/// invisible to `ScreenCaptureKit` (excluded via `ownPID`), rendering OpenSkydive's independent AI Virtual Cursor.
@MainActor
final class OverlayCanvasPanel: NSPanel {
    init(frame: NSRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = .screenSaver
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        self.ignoresMouseEvents = true
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Manages the fullscreen click-through AI Virtual Cursor, smooth flight trajectories, click ripples,
/// and action status pills across multi-monitor setups.
@MainActor
final class OverlayCanvasController {
    private let panel: OverlayCanvasPanel
    private let canvasView = NSView()
    private let cursorContainer = CALayer()
    private let cursorShape = CAShapeLayer()
    private let hotspotDot = CAShapeLayer()
    private let badgeBackground = CALayer()
    private let badgeTextLayer = CATextLayer()

    private var currentScreen: NSScreen?
    private var fadeOutTask: Task<Void, Never>?
    private var isVisibleOnScreen = false

    init() {
        let initialScreen = NSScreen.main ?? NSScreen.screens.first
        let initialFrame = initialScreen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        self.currentScreen = initialScreen
        self.panel = OverlayCanvasPanel(frame: initialFrame)
        setupLayers(frame: initialFrame)
    }

    func handle(_ event: VirtualCursorEvent) {
        switch event {
        case .move(let cgPt, let label):
            moveVirtualCursor(toQuartzPoint: cgPt, animated: true)
            updateBadge(label ?? "AI")
            scheduleIdleFadeOut(seconds: 4.5)

        case .click(let cgPt, let button, let count):
            moveVirtualCursor(toQuartzPoint: cgPt, animated: true)
            let tag = count >= 2 ? "双击" : (button == .right ? "右键" : "点击")
            updateBadge("AI · \(tag)")
            spawnClickRipple(atQuartzPoint: cgPt, isRightClick: button == .right, isDouble: count >= 2)
            scheduleIdleFadeOut(seconds: 4.5)

        case .scroll(let cgPt, let dy):
            moveVirtualCursor(toQuartzPoint: cgPt, animated: true)
            updateBadge(dy < 0 ? "AI · 下滑 ↓" : "AI · 上滑 ↑")
            spawnScrollPulse(atQuartzPoint: cgPt, scrollingDown: dy < 0)
            scheduleIdleFadeOut(seconds: 4.0)

        case .badge(let text):
            if isVisibleOnScreen {
                updateBadge(text)
                scheduleIdleFadeOut(seconds: 4.5)
            }

        case .hide:
            scheduleIdleFadeOut(seconds: 1.4)
        }
    }

    // MARK: - Coordinate Mapping (Quartz Top-Left Global -> AppKit Screen & View Local)

    /// Converts a Quartz global point (`CGEvent` / `CGDisplayBounds`, origin top-left of primary display)
    /// into an AppKit global `NSPoint` (origin bottom-left of primary display).
    private static func quartzToAppKitGlobal(_ cgPoint: CGPoint) -> NSPoint {
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        return NSPoint(x: cgPoint.x, y: primaryHeight - cgPoint.y)
    }

    private func ensureOverlayOnScreen(containingAppKitPoint nsGlobal: NSPoint) -> NSPoint {
        let matchedScreen = NSScreen.screens.first(where: { NSPointInRect(nsGlobal, $0.frame) })
            ?? NSScreen.screens.min(by: { a, b in
                hypot(nsGlobal.x - a.frame.midX, nsGlobal.y - a.frame.midY)
                    < hypot(nsGlobal.x - b.frame.midX, nsGlobal.y - b.frame.midY)
            })
            ?? NSScreen.main

        if let targetScreen = matchedScreen, targetScreen !== currentScreen || panel.frame != targetScreen.frame {
            currentScreen = targetScreen
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrame(targetScreen.frame, display: true)
            canvasView.frame = NSRect(origin: .zero, size: targetScreen.frame.size)
            CATransaction.commit()
        }

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        let screenOrigin = panel.frame.origin
        return NSPoint(x: nsGlobal.x - screenOrigin.x, y: nsGlobal.y - screenOrigin.y)
    }

    // MARK: - Cursor & Effects Rendering

    private func setupLayers(frame: NSRect) {
        canvasView.wantsLayer = true
        canvasView.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = canvasView
        guard let rootLayer = canvasView.layer else { return }

        cursorContainer.bounds = CGRect(x: 0, y: 0, width: 160, height: 48)
        cursorContainer.anchorPoint = CGPoint(x: 0, y: 1) // Hotspot anchored at top-left (0, 48 in Y-up layer)
        cursorContainer.opacity = 0.0

        // Sleek Skydive-style cyan/electric-blue pointer arrow (hotspot at (0, 48))
        let arrowPath = CGMutablePath()
        let tip = CGPoint(x: 0, y: 48)
        arrowPath.move(to: tip)
        arrowPath.addLine(to: CGPoint(x: 0, y: 24))
        arrowPath.addLine(to: CGPoint(x: 6.2, y: 29.5))
        arrowPath.addLine(to: CGPoint(x: 11.0, y: 19.5))
        arrowPath.addLine(to: CGPoint(x: 14.8, y: 21.5))
        arrowPath.addLine(to: CGPoint(x: 10.0, y: 31.2))
        arrowPath.addLine(to: CGPoint(x: 17.8, y: 31.2))
        arrowPath.closeSubpath()

        cursorShape.path = arrowPath
        cursorShape.fillColor = NSColor(calibratedRed: 0.05, green: 0.78, blue: 1.0, alpha: 0.96).cgColor
        cursorShape.strokeColor = NSColor.white.cgColor
        cursorShape.lineWidth = 1.8
        cursorShape.shadowColor = NSColor(calibratedRed: 0.0, green: 0.65, blue: 1.0, alpha: 0.85).cgColor
        cursorShape.shadowRadius = 6.0
        cursorShape.shadowOpacity = 0.9
        cursorShape.shadowOffset = .zero
        cursorContainer.addSublayer(cursorShape)

        // Precision hotspot dot at exact tip
        let dotPath = CGPath(ellipseIn: CGRect(x: -2.5, y: 48 - 2.5, width: 5.0, height: 5.0), transform: nil)
        hotspotDot.path = dotPath
        hotspotDot.fillColor = NSColor(calibratedRed: 1.0, green: 0.25, blue: 0.35, alpha: 1.0).cgColor
        cursorContainer.addSublayer(hotspotDot)

        // Floating pill badge next to virtual cursor ("AI · 点击")
        badgeBackground.backgroundColor = NSColor(calibratedRed: 0.04, green: 0.12, blue: 0.20, alpha: 0.86).cgColor
        badgeBackground.cornerRadius = 8.0
        badgeBackground.borderWidth = 1.0
        badgeBackground.borderColor = NSColor(calibratedRed: 0.15, green: 0.82, blue: 1.0, alpha: 0.75).cgColor
        badgeBackground.frame = CGRect(x: 20, y: 14, width: 72, height: 19)

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        badgeTextLayer.contentsScale = scale
        badgeTextLayer.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        badgeTextLayer.fontSize = 10.5
        badgeTextLayer.foregroundColor = NSColor(calibratedRed: 0.78, green: 0.96, blue: 1.0, alpha: 1.0).cgColor
        badgeTextLayer.alignmentMode = .center
        badgeTextLayer.truncationMode = .end
        badgeTextLayer.frame = CGRect(x: 5, y: 2, width: 62, height: 15)
        badgeTextLayer.string = "AI"
        badgeBackground.addSublayer(badgeTextLayer)
        cursorContainer.addSublayer(badgeBackground)

        rootLayer.addSublayer(cursorContainer)
    }

    private func moveVirtualCursor(toQuartzPoint cgPt: CGPoint, animated: Bool) {
        fadeOutTask?.cancel()
        let nsGlobal = Self.quartzToAppKitGlobal(cgPt)
        let previousScreen = currentScreen
        let localPt = ensureOverlayOnScreen(containingAppKitPoint: nsGlobal)
        let switchedScreen = (previousScreen !== currentScreen)

        CATransaction.begin()
        if !animated || !isVisibleOnScreen || switchedScreen {
            CATransaction.setDisableActions(true)
        } else {
            CATransaction.setAnimationDuration(0.13)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        }
        cursorContainer.position = localPt
        cursorContainer.opacity = 1.0
        CATransaction.commit()
        isVisibleOnScreen = true
    }

    private func updateBadge(_ text: String) {
        let clean = text.count > 18 ? String(text.prefix(16)) + "…" : text
        let attr = NSAttributedString(
            string: clean,
            attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .semibold)]
        )
        let pillWidth = min(max(ceil(attr.size().width) + 14, 34), 138)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badgeTextLayer.string = clean
        badgeBackground.frame = CGRect(x: 20, y: 14, width: pillWidth, height: 19)
        badgeTextLayer.frame = CGRect(x: 6, y: 2, width: pillWidth - 12, height: 15)
        CATransaction.commit()
    }

    private func spawnClickRipple(atQuartzPoint cgPt: CGPoint, isRightClick: Bool, isDouble: Bool) {
        guard let rootLayer = canvasView.layer else { return }
        let nsGlobal = Self.quartzToAppKitGlobal(cgPt)
        let localPt = ensureOverlayOnScreen(containingAppKitPoint: nsGlobal)

        let ringCount = isDouble ? 2 : 1
        for idx in 0..<ringCount {
            let ripple = CAShapeLayer()
            let r: CGFloat = 24
            ripple.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
            ripple.position = localPt
            ripple.path = CGPath(ellipseIn: ripple.bounds, transform: nil)
            ripple.fillColor = NSColor.clear.cgColor
            ripple.strokeColor = isRightClick
                ? NSColor.systemOrange.cgColor
                : NSColor(calibratedRed: 0.15, green: 0.88, blue: 1.0, alpha: 0.95).cgColor
            ripple.lineWidth = 2.4
            rootLayer.insertSublayer(ripple, below: cursorContainer)

            let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
            scaleAnim.fromValue = 0.2
            scaleAnim.toValue = 1.45

            let fadeAnim = CABasicAnimation(keyPath: "opacity")
            fadeAnim.fromValue = 0.95
            fadeAnim.toValue = 0.0

            let group = CAAnimationGroup()
            group.animations = [scaleAnim, fadeAnim]
            group.duration = 0.36
            group.beginTime = CACurrentMediaTime() + Double(idx) * 0.09
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false

            CATransaction.begin()
            CATransaction.setCompletionBlock {
                ripple.removeFromSuperlayer()
            }
            ripple.add(group, forKey: "clickRipple")
            CATransaction.commit()
        }
    }

    private func spawnScrollPulse(atQuartzPoint cgPt: CGPoint, scrollingDown: Bool) {
        guard let rootLayer = canvasView.layer else { return }
        let nsGlobal = Self.quartzToAppKitGlobal(cgPt)
        let localPt = ensureOverlayOnScreen(containingAppKitPoint: nsGlobal)

        let pulse = CAShapeLayer()
        pulse.bounds = CGRect(x: 0, y: 0, width: 22, height: 34)
        pulse.position = localPt
        pulse.path = CGPath(roundedRect: pulse.bounds, cornerWidth: 11, cornerHeight: 11, transform: nil)
        pulse.fillColor = NSColor(calibratedRed: 0.1, green: 0.85, blue: 1.0, alpha: 0.22).cgColor
        pulse.strokeColor = NSColor(calibratedRed: 0.2, green: 0.9, blue: 1.0, alpha: 0.8).cgColor
        pulse.lineWidth = 1.5
        rootLayer.insertSublayer(pulse, below: cursorContainer)

        let shift = CABasicAnimation(keyPath: "position.y")
        shift.fromValue = localPt.y
        shift.toValue = localPt.y + (scrollingDown ? -18.0 : 18.0)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [shift, fade]
        group.duration = 0.28
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            pulse.removeFromSuperlayer()
        }
        pulse.add(group, forKey: "scrollPulse")
        CATransaction.commit()
    }

    private func scheduleIdleFadeOut(seconds: Double) {
        fadeOutTask?.cancel()
        fadeOutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.35)
            self.cursorContainer.opacity = 0.0
            CATransaction.commit()
            self.isVisibleOnScreen = false
        }
    }
}
