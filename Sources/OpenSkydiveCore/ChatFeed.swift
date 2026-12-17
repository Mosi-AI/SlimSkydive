import Combine
import Foundation

public struct ChatEntry: Identifiable, Equatable, Sendable {
    public enum Role: Sendable { case voice, keyboard, model, tool }
    public let id: UUID
    public let role: Role
    public let title: String
    public var text: String
}

/// In-memory display history, independent of the context sent to the model.
@MainActor
public final class ChatFeed: ObservableObject {
    @Published public private(set) var entries: [ChatEntry] = []
    private var typingID: UUID?

    func prompt(_ text: String, voice: Bool) {
        append(voice ? .voice : .keyboard, title: voice ? "用户 · ASR" : "用户 · 键盘", text: text)
    }

    func response(_ chunk: String, id: UUID, step: Int) {
        guard !chunk.isEmpty else { return }
        if let i = entries.lastIndex(where: { $0.id == id }) {
            entries[i].text += chunk
        } else {
            append(.model, title: "LLM 回复 · 第 " + String(step) + " 步", text: chunk, id: id)
        }
    }

    func tool(_ action: DSLAction, local: Bool = false) {
        let title = local ? "本地指令 · 已执行" : "系统工具 · 已执行"
        if case .typeDelta(let text) = action {
            if let id = typingID, entries.last?.id == id {
                entries[entries.count - 1].text += text
            } else {
                let id = UUID()
                append(.tool, title: title, text: "输入 · " + text, id: id)
                typingID = id
            }
            return
        }
        typingID = nil
        let text: String
        switch action {
        case .moveAbsolute(let x, let y): text = "移动指针 · " + point(x, y)
        case .moveRelative(let dx, let dy): text = "相对移动 · " + point(dx, dy)
        case .dragTo(let x, let y): text = "拖动至 · " + point(x, y)
        case .click(let x, let y, let button, let count):
            let location = x.flatMap { xx in y.map { point(xx, $0) } } ?? "当前指针"
            text = "点击 · \(button.rawValue) × \(count) · \(location)"
        case .scroll(let dy, let dx, _, _): text = "滚动 · dx \(dx)，dy \(dy)"
        case .pressKey(let key): text = "按键 · " + key
        case .hotkey(let keys): text = "快捷键 · " + keys.joined(separator: " + ")
        case .openApp(let name): text = "打开应用 · " + name
        case .inspect: text = "inspect · 读取辅助功能控件"
        case .selectDisplay(let n): text = "工作屏幕 · " + (n.map(String.init) ?? "切换")
        case .annotate(let a): text = "屏幕批注 · " + a.shape.rawValue
        case .clearAnnotations: text = "清除屏幕批注"
        case .done, .ask, .typeLineFinished, .typeDelta, .wait: return
        }
        append(.tool, title: title, text: text)
    }

    private func point(_ x: Double, _ y: Double) -> String {
        "\(x.formatted())，\(y.formatted())"
    }

    func reset() {
        typingID = nil
        entries.removeAll()
    }

    private func append(_ role: ChatEntry.Role, title: String, text: String, id: UUID = UUID()) {
        entries.append(ChatEntry(id: id, role: role, title: title, text: text))
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
    }
}
