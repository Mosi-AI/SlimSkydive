import CoreGraphics
import Foundation

public struct ScreenAnnotation: Sendable, Equatable {
    public enum Shape: String, Sendable {
        case box, circle, arrow
    }

    public enum LabelPlacement: Sendable, Equatable {
        case outside, inside
    }

    public let shape: Shape
    public let start: CGPoint
    public let end: CGPoint
    public let label: String
    public let labelPlacement: LabelPlacement

    init?(shape: Shape, start: CGPoint, end: CGPoint, label: String, labelPlacement: LabelPlacement = .outside) {
        guard [start.x, start.y, end.x, end.y].allSatisfy({ (0...CoordinateMapper.scale).contains($0) }),
              start != end,
              shape == .arrow || (start.x != end.x && start.y != end.y) else { return nil }
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if labelPlacement == .inside, shape == .arrow || trimmedLabel.isEmpty { return nil }

        self.shape = shape
        self.start = start
        self.end = end
        self.label = trimmedLabel
        self.labelPlacement = labelPlacement
    }
}

public enum ScreenAnnotationEvent: Sendable, Equatable {
    case draw(ScreenAnnotation, displayID: CGDirectDisplayID, mapper: CoordinateMapper)
    case clear
}

public enum AgentTaskMode: Sendable, Equatable {
    case control, guide

    func allows(_ action: DSLAction) -> Bool {
        if self == .control { return true }
        switch action {
        case .annotate, .clearAnnotations, .selectDisplay, .inspect, .ask, .done:
            return true
        default:
            return false
        }
    }
}
