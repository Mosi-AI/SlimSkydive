import CoreGraphics
import AppKit

/// Maps between the model's 0...1000 normalized screen space (top-left origin)
/// and macOS global CGEvent logical points (top-left origin of primary display).
public struct CoordinateMapper: Sendable, Equatable {
    public static let scale: CGFloat = 1000.0

    /// Target display bounds in CGEvent global coordinates (top-left origin, Y-down).
    public let cgDisplayBounds: CGRect

    public init(cgDisplayBounds: CGRect) {
        self.cgDisplayBounds = cgDisplayBounds
    }

    /// Creates a mapper from an NSScreen (converting AppKit bottom-left Y-up frame to CG top-left Y-down).
    public init(screen: NSScreen, primaryScreenHeight: CGFloat) {
        let appKitFrame = screen.frame
        let cgY = primaryScreenHeight - (appKitFrame.origin.y + appKitFrame.height)
        self.cgDisplayBounds = CGRect(
            x: appKitFrame.origin.x,
            y: cgY,
            width: appKitFrame.width,
            height: appKitFrame.height
        )
    }

    /// Converts model normalized coordinates [0, 1000] to global CGEvent logical points.
    public func toScreenPoint(normX: Double, normY: Double) -> CGPoint {
        let clampedX = min(max(normX, 0.0), Double(Self.scale))
        let clampedY = min(max(normY, 0.0), Double(Self.scale))
        let x = cgDisplayBounds.origin.x + (CGFloat(clampedX) / Self.scale) * cgDisplayBounds.width
        let y = cgDisplayBounds.origin.y + (CGFloat(clampedY) / Self.scale) * cgDisplayBounds.height
        return CGPoint(x: min(x, cgDisplayBounds.maxX - 1), y: min(y, cgDisplayBounds.maxY - 1))
    }

    /// Converts a relative normalized delta [-1000, 1000] to logical point delta.
    public func toScreenDelta(normDX: Double, normDY: Double) -> CGVector {
        let dx = (CGFloat(normDX) / Self.scale) * cgDisplayBounds.width
        let dy = (CGFloat(normDY) / Self.scale) * cgDisplayBounds.height
        return CGVector(dx: dx, dy: dy)
    }

    /// Converts a global CGEvent logical point into [0, 1000] normalized coordinates.
    public func toNormalized(screenPoint: CGPoint) -> (x: Int, y: Int) {
        guard cgDisplayBounds.width > 0, cgDisplayBounds.height > 0 else { return (500, 500) }
        let rx = ((screenPoint.x - cgDisplayBounds.origin.x) / cgDisplayBounds.width) * Self.scale
        let ry = ((screenPoint.y - cgDisplayBounds.origin.y) / cgDisplayBounds.height) * Self.scale
        let nx = Int(min(max(rx.rounded(), 0), Self.scale))
        let ny = Int(min(max(ry.rounded(), 0), Self.scale))
        return (nx, ny)
    }
}
