import AppKit
import Combine
import OpenSkydiveCore

@MainActor
final class ChatSidebar: NSView {
    private let scroll = NSScrollView()
    private let transcript = NSTextView()
    private let title = NSTextField(labelWithString: "对话记录")
    private var binding: AnyCancellable?
    private var previous: [ChatEntry] = []
    private var offsets: [Int] = []

    init(session: AgentSession) {
        super.init(frame: .zero)
        let divider = NSBox()
        divider.boxType = .separator
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        transcript.isEditable = false
        transcript.isSelectable = true
        transcript.drawsBackground = false
        transcript.isVerticallyResizable = true
        transcript.isHorizontallyResizable = false
        transcript.autoresizingMask = .width
        transcript.textContainer?.widthTracksTextView = true
        transcript.textContainerInset = NSSize(width: 10, height: 5)
        scroll.documentView = transcript
        for view in [divider, title, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 9),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
        binding = session.chat.$entries.combineLatest(session.liveSession.$liveUserTranscript)
            .throttle(for: .milliseconds(60), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] entries, partial in self?.render(entries, partial: partial) }
    }

    required init?(coder: NSCoder) { nil }

    private func render(_ entries: [ChatEntry], partial: String) {
        guard let storage = transcript.textStorage else { return }
        let follow = transcript.bounds.height - scroll.documentVisibleRect.maxY < 12
        let common = zip(previous, entries).prefix { $0 == $1 }.count
        let start = common == 0 ? 0 : offsets[common - 1]
        offsets.removeLast(offsets.count - common)
        storage.beginEditing()
        storage.deleteCharacters(in: NSRange(location: start, length: storage.length - start))
        for entry in entries.dropFirst(common) {
            let color: NSColor
            switch entry.role {
            case .voice, .keyboard: color = .systemTeal
            case .model: color = .systemPurple
            case .tool: color = .systemOrange
            }
            write(entry.title, text: entry.text, color: color, to: storage)
            offsets.append(storage.length)
        }
        if !partial.isEmpty {
            write("用户 · ASR 转写中", text: partial, color: .systemTeal, to: storage)
        } else if entries.isEmpty {
            storage.append(NSAttributedString(string: "等待第一条消息", attributes: [
                .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)
            ]))
        }
        storage.endEditing()
        previous = entries
        if follow && storage.length > 0 {
            transcript.scrollRangeToVisible(NSRange(location: storage.length, length: 0))
        }
    }

    private func write(_ heading: String, text: String, color: NSColor, to storage: NSTextStorage) {
        storage.append(NSAttributedString(string: heading + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: color
        ]))
        storage.append(NSAttributedString(string: text + "\n\n", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor
        ]))
    }
}
