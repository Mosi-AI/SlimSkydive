import CoreGraphics
import Foundation

/// Visual feedback events emitted by `ActionExecutor` / `AgentSession` to drive the click-through
/// `OverlayCanvasPanel` AI Virtual Cursor without moving or hijacking the user's physical mouse.
public enum VirtualCursorEvent: Sendable, Equatable {
    /// Smoothly flies the AI virtual cursor to `cgPoint` (global Quartz CG coordinates, top-left origin) with an optional short badge.
    case move(cgPoint: CGPoint, label: String?)
    /// Triggers an expanding click ripple at `cgPoint` (and moves virtual cursor there).
    case click(cgPoint: CGPoint, button: MouseButtonKind, count: Int)
    /// Triggers a directional scroll pulse at `cgPoint`.
    case scroll(cgPoint: CGPoint, dy: Int32)
    /// Updates the floating pill label next to the AI virtual cursor (e.g. `"⌨️ 输入中..."`, `"⌘T"`).
    case badge(text: String)
    /// Fades out the AI virtual cursor overlay when a task finishes or stops.
    case hide
}
