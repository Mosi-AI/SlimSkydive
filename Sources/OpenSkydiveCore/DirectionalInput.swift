import Foundation

enum InputDirection: String, Equatable, Sendable {
    case up, down, left, right

    var chineseName: String {
        switch self {
        case .up: return "上"
        case .down: return "下"
        case .left: return "左"
        case .right: return "右"
        }
    }

    var scrollDelta: (dy: Int, dx: Int) {
        switch self {
        case .up: return (880, 0)
        case .down: return (-880, 0)
        case .left: return (0, 880)
        case .right: return (0, -880)
        }
    }

    static let all: [Self] = [.up, .down, .left, .right]
}

enum DirectionalInput: Equatable, Sendable {
    case contextual(InputDirection)
    case key(InputDirection)
    case scroll(InputDirection)
    case startStepControl
    case endStepControl
    case resumeAutomaticPlay

    static func match(_ command: String) -> Self? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.last != "?", trimmed.last != "？" else { return nil }
        let text = trimmed.trimmingCharacters(in: .punctuationCharacters).lowercased()
        let compact = text.filter { !$0.isWhitespace }
        let stepTriggers = ["我说方向你才走", "我说方向你再走", "听我指挥", "一步一令", "逐步操控", "一步一步来"]
        if stepTriggers.contains(compact) ||
            (compact.contains("我说方向你才走") && !compact.contains("不用")) ||
            (compact.contains("我说") && compact.contains("你再") && !compact.contains("不用") &&
                InputDirection.all.contains(where: { compact.contains("向\($0.chineseName)") })) {
            return .startStepControl
        }
        if ["退出逐步操控", "退出单步模式", "结束逐步操控"].contains(compact) { return .endStepControl }
        if ["继续自动玩", "你自己继续玩", "你自己玩", "自动玩2048", "你自己继续玩2048"].contains(compact) {
            return .resumeAutomaticPlay
        }

        for direction in InputDirection.all {
            let name = direction.chineseName
            let english = direction.rawValue
            if ["向\(name)", "往\(name)", "向\(name)一步", "往\(name)一步"].contains(compact) {
                return .contextual(direction)
            }
            if ["按\(name)", "按\(name)键", "按一下\(name)键", "按向\(name)键", "向\(name)键",
                "按\(name)方向键", "按一下\(name)方向键", "press\(english)", "press\(english)arrow"].contains(compact) {
                return .key(direction)
            }
            if ["向\(name)滚动", "往\(name)滚动", "滚动向\(name)", "页面向\(name)滚动", "向\(name)滑", "往\(name)滑",
                "向\(name)滚", "往\(name)滚", "\(name)滑", "scroll\(english)"].contains(compact) {
                return .scroll(direction)
            }
        }
        return nil
    }
}
