import CoreGraphics
import Foundation

enum WorkspaceError: LocalizedError {
    case layout, selection, focus

    var errorDescription: String? {
        switch self {
        case .layout: return "所选显示器已断开或布局已改变。请重新选择双屏工作区。"
        case .selection: return "无效的工作屏幕选择。"
        case .focus: return "无法确认键盘焦点在目标屏幕，请聚焦目标窗口后继续。"
        }
    }
}

struct WorkspaceDisplay: Equatable, Sendable {
    let id: CGDirectDisplayID
    let bounds: CGRect
    let pixelWidth: Int
    let pixelHeight: Int

    init(_ id: CGDirectDisplayID) {
        self.id = id
        bounds = CGDisplayBounds(id)
        pixelWidth = CGDisplayPixelsWide(id)
        pixelHeight = CGDisplayPixelsHigh(id)
    }

    func validate() throws {
        guard CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0,
              self == WorkspaceDisplay(id) else { throw WorkspaceError.layout }
    }
}

struct DisplayWorkspace: Sendable {
    let displays: [WorkspaceDisplay]

    init(_ first: CGDirectDisplayID, _ second: CGDirectDisplayID) {
        displays = [WorkspaceDisplay(first), WorkspaceDisplay(second)]
    }

    func validate() throws {
        guard displays[0].id != displays[1].id else { throw WorkspaceError.selection }
        for display in displays { try display.validate() }
    }

    func instructions(active: Int) -> String {
        let layout = displays.enumerated().map { index, display in
            "Display \(index + 1) global bounds (Y down): \(display.bounds)"
        }.joined(separator: ". ")
        return """
        \(layout). First image: detail of display \(active + 1), the ONLY action target.
        Second image: overview of display \(2 - active). Coordinates always refer to the detail image (0..1000).
        The 'display <1|2>' command is available in this workspace. To target the other screen, output 'display \(2 - active)' alone and wait for its detail image.
        After 'open <App Name>', wait for a new frame before issuing any other commands.
        Before using the keyboard, click the intended window or field. Verify the result in a subsequent frame.
        """
    }
}

/// Switching commits this frame to a new target. Commands after the switch
/// cannot use the old image, including when they arrive in a later SSE chunk.
struct DisplaySwitch {
    private(set) var targetIndex: Int?

    mutating func select(_ number: Int?) throws {
        guard let number, (1...2).contains(number) else { throw WorkspaceError.selection }
        targetIndex = number - 1
    }

    func appliedLines(_ lines: [String], stopAfterOpen: Bool = false) -> [String] {
        guard targetIndex != nil || stopAfterOpen else { return lines }
        guard let index = lines.firstIndex(where: { line in
            switch StreamingDSLParser.parseCompleteLine(line) {
            case .selectDisplay: return targetIndex != nil
            case .openApp: return stopAfterOpen
            default: return false
            }
        }) else { return lines }
        return Array(lines[...index])
    }
}
