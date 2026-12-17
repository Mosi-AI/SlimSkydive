import AppKit
import OpenSkydiveCore

/// Permanent caption surface inside the composer. The latest final survives stops and task changes.
@MainActor
final class PanelTranscriptBubble: NSView {
    private let heading = NSTextField(labelWithString: "")
    private let speech = NSTextField(wrappingLabelWithString: "")
    private let previous = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        heading.font = .systemFont(ofSize: 12, weight: .semibold)
        heading.textColor = .labelColor
        speech.font = .systemFont(ofSize: 20, weight: .semibold)
        speech.isSelectable = true
        previous.font = .systemFont(ofSize: 12)
        previous.textColor = .secondaryLabelColor
        previous.isSelectable = true
        let stack = NSStackView(views: [heading, speech, previous])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            speech.widthAnchor.constraint(equalTo: stack.widthAnchor),
            previous.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        update(partial: "", final: "", state: .disconnected, muted: false)
    }
    required init?(coder: NSCoder) { nil }

    func update(partial: String, final: String, state: GeminiLiveState, muted: Bool) {
        let hint: String
        let status: String
        switch state {
        case .disconnected: (status, hint) = ("未开启", "按 ⌥ V 开始语音输入")
        case .connecting: (status, hint) = ("启动中", "正在准备语音识别…")
        case .failed(let message): (status, hint) = ("启动失败", message)
        case .listening: (status, hint) = muted ? ("已静音", "麦克风已静音") : ("正在监听", "请说话…")
        }
        let live = state == .listening && !muted && !partial.isEmpty
        let hasFinal = !final.isEmpty
        heading.stringValue = (live ? "实时转写" : (hasFinal ? "最近定稿" : "语音字幕")) + "  ·  " + status
        speech.stringValue = live ? partial : (hasFinal ? final : hint)
        speech.textColor = live || hasFinal ? .labelColor : .secondaryLabelColor
        previous.isHidden = !(live && hasFinal)
        previous.stringValue = previous.isHidden ? "" : "上一句 · " + final
    }

    override func draw(_ dirtyRect: NSRect) {
        let body = bounds.insetBy(dx: 1, dy: 1)
        let fill = NSColor.controlAccentColor.withAlphaComponent(0.13)
        let shape = NSBezierPath(roundedRect: body, xRadius: 14, yRadius: 14)
        fill.setFill()
        shape.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.46).setStroke()
        shape.stroke()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: 8, y: body.midY - 10, width: 3, height: 20), xRadius: 1.5, yRadius: 1.5).fill()
    }
}
