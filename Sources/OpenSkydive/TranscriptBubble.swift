import AppKit
import Combine
import OpenSkydiveCore

@MainActor
final class TranscriptBubble {
    private let panel = OverlayCanvasPanel(frame: .zero)
    private let surface = NSView()
    private let icon = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private let viewport = NSView()
    private let transcript = NSTextField(wrappingLabelWithString: "")
    private var subscriptions = Set<AnyCancellable>()
    private var dismissal: Task<Void, Never>?
    private var screen: NSScreen?
    private var showingFinal = false
    private let voice: GeminiLiveSession
    private var composerVisible = true
    private var state: GeminiLiveState = .disconnected
    private var muted = false

    init(voice: GeminiLiveSession) {
        self.voice = voice
        panel.title = "SlimSkydive 语音字幕"
        panel.level = .statusBar
        panel.hasShadow = true
        panel.contentView = surface
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 18
        surface.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.10, blue: 0.13, alpha: 0.96).cgColor
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        caption.font = .systemFont(ofSize: 12, weight: .semibold)
        transcript.font = .systemFont(ofSize: 22, weight: .semibold)
        transcript.textColor = .white
        viewport.wantsLayer = true
        viewport.layer?.masksToBounds = true
        for view in [icon, caption, viewport] { surface.addSubview(view) }
        viewport.addSubview(transcript)

        voice.$liveUserTranscript.sink { [weak self] text in
            guard !text.isEmpty else { return }
            self?.show(text, final: false)
        }.store(in: &subscriptions)
        voice.$finalTranscript.dropFirst().sink { [weak self] text in
            guard !text.isEmpty else { return }
            self?.show(text, final: true)
        }.store(in: &subscriptions)
        voice.$state.combineLatest(voice.$isMicMuted)
            .sink { [weak self] state, muted in
                guard let self else { return }
                self.state = state
                self.muted = muted
                self.showStatus()
            }.store(in: &subscriptions)
    }

    func setComposerVisible(_ visible: Bool) {
        composerVisible = visible
        if visible { hide() }
        else if state == .listening, !muted, !voice.liveUserTranscript.isEmpty { show(voice.liveUserTranscript, final: false) }
        else { showStatus() }
    }

    private func showStatus() {
        switch state {
        case .disconnected:
            hide()
        case .connecting:
            render("正在启动语音识别…", label: "语音输入", symbol: "waveform", final: false)
        case .listening:
            render(muted ? "麦克风已静音" : "请说话…", label: muted ? "已静音" : "正在监听",
                   symbol: muted ? "mic.slash" : "waveform", final: false)
        case .failed(let message):
            render(message, label: "语音启动失败", symbol: "exclamationmark.circle", final: false)
        }
    }

    func show(_ text: String, final: Bool) {
        guard !composerVisible else { return }
        render(text, label: final ? "识别定稿" : "实时转写",
               symbol: final ? "checkmark.circle.fill" : "waveform", final: final)
        if final {
            dismissal = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.showStatus()
            }
        }
    }

    private func render(_ text: String, label: String, symbol: String, final: Bool) {
        guard !composerVisible else { return }
        dismissal?.cancel()
        if !panel.isVisible || (showingFinal && !final) {
            screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        }
        showingFinal = final
        transcript.stringValue = text
        caption.stringValue = label
        let tint = final ? NSColor.systemMint : NSColor.systemTeal
        caption.textColor = tint
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = tint
        layout()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func displayLayoutChanged() {
        if panel.isVisible { layout() }
    }

    private func layout() {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let displayID = screen?.deviceDescription[key] as? NSNumber
        screen = NSScreen.screens.first { $0.deviceDescription[key] as? NSNumber == displayID } ?? NSScreen.main
        guard let visible = screen?.visibleFrame, let cell = transcript.cell else { return }
        let width = min(visible.width - 24, max(232, min(640, ceil(transcript.attributedStringValue.size().width) + 48)))
        let textWidth = max(1, width - 36)
        let textHeight = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 100_000)).height)
        let shownHeight = min(textHeight, 116)
        let height = shownHeight + 52
        panel.setFrame(NSRect(x: (visible.midX - width / 2).rounded(), y: visible.minY + 24,
                              width: width, height: height), display: false)
        icon.frame = NSRect(x: 18, y: height - 28, width: 16, height: 16)
        caption.frame = NSRect(x: 40, y: height - 30, width: width - 58, height: 20)
        viewport.frame = NSRect(x: 18, y: 13, width: textWidth, height: shownHeight)
        // Bottom alignment keeps the newest lines visible as a long utterance grows.
        transcript.frame = NSRect(x: 0, y: 0, width: textWidth, height: textHeight)
    }

    func hide() {
        dismissal?.cancel()
        dismissal = nil
        panel.orderOut(nil)
        screen = nil
    }
}
