import CoreGraphics
import Foundation

public struct SlimSkydiveError: LocalizedError, Sendable, Equatable {
    public let message: String
    public init(_ message: String) {
        self.message = message
    }
    public var errorDescription: String? { message }
}

/// Normalized coordinate in [0, 1000] x [0, 1000], top-left origin (0, 0) on the primary display.
public struct NormalizedPoint: Codable, Equatable, Hashable, Sendable {
    public let x: Int
    public let y: Int

    public init(x: Int, y: Int) {
        self.x = min(1000, max(0, x))
        self.y = min(1000, max(0, y))
    }

    public static func validated(x: Int, y: Int) -> NormalizedPoint? {
        guard (0...1000).contains(x), (0...1000).contains(y) else { return nil }
        return NormalizedPoint(x: x, y: y)
    }
}

/// Normalized rectangle in [0, 1000] x [0, 1000], top-left origin (0, 0) on the primary display.
public struct NormalizedRect: Codable, Equatable, Hashable, Sendable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        let clampedX = min(1000, max(0, x))
        let clampedY = min(1000, max(0, y))
        self.x = clampedX
        self.y = clampedY
        self.width = min(1000 - clampedX, max(0, width))
        self.height = min(1000 - clampedY, max(0, height))
    }

    public var center: NormalizedPoint {
        NormalizedPoint(x: x + width / 2, y: y + height / 2)
    }
}

/// Primary display (`CGMainDisplayID`) geometry & coordinate transforms.
/// All observation, visual overlays, window relocation, and synthetic input stay strictly inside `quartzFrame`.
public struct CaptureGeometry: Codable, Equatable, Sendable {
    public let displayID: UInt32
    /// Full bounds of the primary display in Quartz global coordinates (origin is (0, 0) top-left).
    public let quartzFrame: CGRect
    /// Visible work area of the primary display (excluding menu bar and Dock) in Quartz global coordinates.
    public let quartzWorkArea: CGRect
    /// Height of the primary display in logical points, used for Quartz <-> AppKit Y-axis inversion.
    public let primaryDisplayHeight: CGFloat
    public let pixelScale: CGFloat

    public init(
        displayID: UInt32,
        quartzFrame: CGRect,
        quartzWorkArea: CGRect? = nil,
        primaryDisplayHeight: CGFloat? = nil,
        pixelScale: CGFloat = 2.0
    ) {
        self.displayID = displayID
        self.quartzFrame = quartzFrame
        self.quartzWorkArea = quartzWorkArea ?? quartzFrame
        self.primaryDisplayHeight = primaryDisplayHeight ?? quartzFrame.height
        self.pixelScale = max(1.0, pixelScale)
    }

    /// Maps image pixel coordinates `(px in 0..imageWidth, py in 0..imageHeight)` directly to Quartz global points on the primary display.
    public func toQuartzFromImagePixel(x: Int, y: Int, imageWidth: Int, imageHeight: Int) -> CGPoint {
        let w = CGFloat(max(1, imageWidth))
        let h = CGFloat(max(1, imageHeight))
        let rawX = quartzFrame.minX + quartzFrame.width * (CGFloat(x) / w)
        let rawY = quartzFrame.minY + quartzFrame.height * (CGFloat(y) / h)
        let safeBounds = quartzFrame.width > 4 && quartzFrame.height > 4
            ? quartzFrame.insetBy(dx: 1, dy: 1)
            : quartzFrame
        return CGPoint(
            x: min(safeBounds.maxX, max(safeBounds.minX, rawX)),
            y: min(safeBounds.maxY, max(safeBounds.minY, rawY))
        )
    }

    public func toAppKitFromImagePixel(x: Int, y: Int, imageWidth: Int, imageHeight: Int) -> CGPoint {
        quartzToAppKit(toQuartzFromImagePixel(x: x, y: y, imageWidth: imageWidth, imageHeight: imageHeight))
    }

    public func toAppKitRectFromImagePixels(x: Int, y: Int, width: Int, height: Int, imageWidth: Int, imageHeight: Int) -> CGRect {
        let w = CGFloat(max(1, imageWidth))
        let h = CGFloat(max(1, imageHeight))
        let qRect = CGRect(
            x: quartzFrame.minX + quartzFrame.width * (CGFloat(x) / w),
            y: quartzFrame.minY + quartzFrame.height * (CGFloat(y) / h),
            width: quartzFrame.width * (CGFloat(width) / w),
            height: quartzFrame.height * (CGFloat(height) / h)
        )
        return quartzToAppKit(qRect)
    }

    /// Maps normalized [0..1000] coordinates to Quartz global points, clamped strictly inside the primary display.
    public func toQuartz(_ point: NormalizedPoint) -> CGPoint {
        let rawX = quartzFrame.minX + quartzFrame.width * CGFloat(point.x) / 1000.0
        let rawY = quartzFrame.minY + quartzFrame.height * CGFloat(point.y) / 1000.0
        let safeBounds = quartzFrame.width > 4 && quartzFrame.height > 4
            ? quartzFrame.insetBy(dx: 1, dy: 1)
            : quartzFrame
        return CGPoint(
            x: min(safeBounds.maxX, max(safeBounds.minX, rawX)),
            y: min(safeBounds.maxY, max(safeBounds.minY, rawY))
        )
    }

    public func toQuartz(_ rect: NormalizedRect) -> CGRect {
        CGRect(
            x: quartzFrame.minX + quartzFrame.width * CGFloat(rect.x) / 1000.0,
            y: quartzFrame.minY + quartzFrame.height * CGFloat(rect.y) / 1000.0,
            width: quartzFrame.width * CGFloat(rect.width) / 1000.0,
            height: quartzFrame.height * CGFloat(rect.height) / 1000.0
        )
    }

    public func containsWindow(_ windowBounds: CGRect, tolerance: CGFloat = 2.0) -> Bool {
        guard displayID != 0, windowBounds.width > 0, windowBounds.height > 0 else { return false }
        return quartzFrame.insetBy(dx: -tolerance, dy: -tolerance).contains(windowBounds)
    }

    /// Computes a centered, work-area-fitted destination rectangle on the primary display
    /// when a newly opened/activated target app's active window currently sits on a secondary display or overhangs.
    /// Returns `nil` if the window is already completely inside the primary display (no move needed).
    public func relocationDestinationIfOffPrimary(for windowBounds: CGRect) -> CGRect? {
        guard displayID != 0,
            windowBounds.width > 0, windowBounds.height > 0,
            quartzWorkArea.width > 80, quartzWorkArea.height > 80
        else { return nil }
        if containsWindow(windowBounds) {
            return nil
        }
        let targetW = min(quartzWorkArea.width, max(240, windowBounds.width))
        let targetH = min(quartzWorkArea.height, max(180, windowBounds.height))
        let finalW = min(quartzWorkArea.width, targetW)
        let finalH = min(quartzWorkArea.height, targetH)
        let dest = CGRect(
            x: quartzWorkArea.minX + floor((quartzWorkArea.width - finalW) / 2.0),
            y: quartzWorkArea.minY + floor((quartzWorkArea.height - finalH) / 2.0),
            width: finalW,
            height: finalH
        )
        return dest
    }

    public func toNormalized(_ quartzPoint: CGPoint) -> NormalizedPoint? {
        guard quartzFrame.width > 0, quartzFrame.height > 0,
            quartzFrame.contains(quartzPoint)
        else { return nil }
        let nx = Int(((quartzPoint.x - quartzFrame.minX) / quartzFrame.width * 1000.0).rounded())
        let ny = Int(((quartzPoint.y - quartzFrame.minY) / quartzFrame.height * 1000.0).rounded())
        return NormalizedPoint(x: nx, y: ny)
    }

    public func toNormalized(_ quartzRect: CGRect) -> NormalizedRect? {
        guard quartzFrame.width > 0, quartzFrame.height > 0 else { return nil }
        let clipped = quartzRect.intersection(quartzFrame)
        guard !clipped.isNull, !clipped.isEmpty, clipped.width >= 1, clipped.height >= 1 else {
            return nil
        }
        let nx = Int(((clipped.minX - quartzFrame.minX) / quartzFrame.width * 1000.0).rounded())
        let ny = Int(((clipped.minY - quartzFrame.minY) / quartzFrame.height * 1000.0).rounded())
        let nw = max(1, Int((clipped.width / quartzFrame.width * 1000.0).rounded()))
        let nh = max(1, Int((clipped.height / quartzFrame.height * 1000.0).rounded()))
        return NormalizedRect(x: nx, y: ny, width: nw, height: nh)
    }

    public func quartzToAppKit(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryDisplayHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    public func quartzToAppKit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    public func toAppKit(_ point: NormalizedPoint) -> CGPoint {
        quartzToAppKit(toQuartz(point))
    }

    public func toAppKit(_ rect: NormalizedRect) -> CGRect {
        quartzToAppKit(toQuartz(rect))
    }
}

/// Pure, monotonic stability gate for cross-display window relocation and post-fullscreen exit settling.
/// Prevents returning `.ready` on transient WindowServer frames mid-animation before Space reassignment completes,
/// and resets the dwell timer + schedules retries if macOS snaps the window back off-primary.
public struct RelocationStabilityState: Equatable, Sendable {
    public enum Decision: Equatable, Sendable {
        case ready
        case requestMove
        case wait
    }

    public let exitFullscreenSettleMs: Int
    public let postMoveReadyDwellMs: Int
    public let postExitFSReadyDwellMs: Int
    public let moveRetryIntervalMs: Int
    public let maxMoveAttempts: Int

    public private(set) var exitedFullscreenAtMs: Int?
    public private(set) var moveAttempts: Int = 0
    public private(set) var lastMoveAtMs: Int?
    public private(set) var readySinceMs: Int?

    public init(
        exitFullscreenSettleMs: Int = 800,
        postMoveReadyDwellMs: Int = 250,
        postExitFSReadyDwellMs: Int = 450,
        moveRetryIntervalMs: Int = 250,
        maxMoveAttempts: Int = 6
    ) {
        self.exitFullscreenSettleMs = exitFullscreenSettleMs
        self.postMoveReadyDwellMs = postMoveReadyDwellMs
        self.postExitFSReadyDwellMs = postExitFSReadyDwellMs
        self.moveRetryIntervalMs = moveRetryIntervalMs
        self.maxMoveAttempts = maxMoveAttempts
    }

    public mutating func markExitedFullscreen(atMs nowMs: Int) {
        if exitedFullscreenAtMs == nil {
            exitedFullscreenAtMs = nowMs
        }
        readySinceMs = nil
    }

    public mutating func markMoved(atMs nowMs: Int) {
        moveAttempts += 1
        lastMoveAtMs = nowMs
        readySinceMs = nil
    }

    public mutating func evaluate(
        nowMs: Int,
        boundsOnPrimaryAndVisible: Bool,
        posSettable: Bool,
        isFullScreen: Bool
    ) -> Decision {
        if boundsOnPrimaryAndVisible {
            // Fast path: already settled on the primary display with zero relocation or FS exit.
            if moveAttempts == 0 && exitedFullscreenAtMs == nil {
                return .ready
            }
            if let exitMs = exitedFullscreenAtMs, (nowMs - exitMs) < exitFullscreenSettleMs {
                readySinceMs = nil
                return .wait
            }
            guard let since = readySinceMs else {
                readySinceMs = nowMs
                return .wait
            }
            let requiredDwell = exitedFullscreenAtMs != nil ? postExitFSReadyDwellMs : postMoveReadyDwellMs
            return (nowMs - since) >= requiredDwell ? .ready : .wait
        }

        readySinceMs = nil
        guard !isFullScreen, posSettable else {
            return .wait
        }
        if let exitMs = exitedFullscreenAtMs, (nowMs - exitMs) < exitFullscreenSettleMs {
            return .wait
        }
        if moveAttempts == 0 {
            return .requestMove
        }
        if moveAttempts < maxMoveAttempts,
            let lastMove = lastMoveAtMs,
            (nowMs - lastMove) >= moveRetryIntervalMs
        {
            return .requestMove
        }
        return .wait
    }
}
