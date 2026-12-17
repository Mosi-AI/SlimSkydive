import AppKit
import Foundation

public enum GeminiLiveState: Sendable, Equatable {
    case disconnected
    case connecting
    case listening
    case failed(message: String)
}

/// Silent real-time bilingual (Chinese + English tech terms) Voice-Command Listener powered by Gemini Live's
/// low-latency streaming `inputAudioTranscription`.
/// - **Listen-only ("只听不说")**: Never plays chatty voice audio back, never interrupts music playback, never stops after 1 step to ask small-talk questions!
/// - Streams real-time user words into the HUD as you speak, and as soon as you finish a sentence (~620ms pause),
///   dispatches the command directly into OpenSkydive's high-precision multi-step `AgentSession`!
@MainActor
public final class GeminiLiveSession: ObservableObject {
    private static let silentTranscriberInstruction = """
    The user speaks ONLY Mandarin Chinese mixed with common English macOS/tech terms (Chrome, Safari, GitHub, arXiv, Hugging Face, Daily Papers, QQ音乐, 2048). Never transcribe Japanese, Korean, or Vietnamese. Reply only with "." and never converse.
    """

    @Published public private(set) var state: GeminiLiveState = .disconnected
    @Published public private(set) var liveUserTranscript: String = ""
    @Published public private(set) var micLevel: Float = 0.0
    @Published public private(set) var isMicMuted: Bool = false
    @Published public private(set) var hasMicrophoneDevice: Bool = (LiveAudioEngine.detectedMicrophoneName() != nil)

    public let audioEngine = LiveAudioEngine()

    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var sendContinuation: AsyncStream<String>.Continuation?
    private var senderTask: Task<Void, Never>?
    private var receiverTask: Task<Void, Never>?
    private var commitDebounceTask: Task<Void, Never>?
    private var silenceTask: Task<Void, Never>?
    private var utterance = VoiceUtterance()
    private var localSpeechActive = false

    var onSpeechStarted: (() -> Void)?
    var onSpeechFinished: (() -> Void)?
    /// Fired when a complete spoken user command is recognized and ready for silent multi-step execution.
    public var onVoiceCommandCommitted: ((String) -> Void)?
    /// Fired when the user speaks an immediate stop phrase (e.g., "停", "停止", "停下", "别点了").
    public var onVoiceStopRequested: (() -> Void)?
    public var onLogEvent: ((String) -> Void)?

    public init() {
        configureMicrophone(pauseInput: nil)
    }

    init(pauseInput: @escaping @Sendable () -> Void) {
        configureMicrophone(pauseInput: pauseInput)
    }

    private func configureMicrophone(pauseInput: (@Sendable () -> Void)?) {
        audioEngine.onSpeechActivityChanged = { [weak self] active in
            if active { pauseInput?() }
            Task { @MainActor [weak self] in self?.handleLocalSpeechActivity(active) }
        }
        self.audioEngine.onMicLevel = { [weak self] level in
            Task { @MainActor [weak self] in
                self?.micLevel = level
            }
        }
        self.audioEngine.onMicAvailabilityChanged = { [weak self] available, name in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hasMicrophoneDevice = available
                if available {
                    self.log("🎤 已接入麦克风: \(name ?? "Audio Input")")
                }
            }
        }
        self.audioEngine.onMicPCMChunk = { [weak self] pcm16k in
            let b64 = pcm16k.base64EncodedString()
            let json = #"{"realtimeInput":{"audio":{"mimeType":"audio/pcm;rate=16000","data":""# + b64 + #""}}}"#
            Task { @MainActor [weak self] in
                self?.enqueueOutboundJSON(json)
            }
        }
    }

    public var isActive: Bool {
        switch state {
        case .connecting, .listening:
            return true
        case .disconnected, .failed:
            return false
        }
    }

    public func toggleMute() {
        if !hasMicrophoneDevice {
            let ok = audioEngine.tryStartMicrophoneCaptureIfAvailable()
            hasMicrophoneDevice = ok
            if ok {
                isMicMuted = false
                audioEngine.isMuted = false
                log("🎤 麦克风已激活")
            }
            return
        }
        isMicMuted.toggle()
        audioEngine.isMuted = isMicMuted
        if isMicMuted {
            micLevel = 0
            localSpeechActive = false
            discardPendingUtterance()
            onSpeechFinished?()
        }
    }

    /// Starts the silent real-time voice-command listener (mic-only, 0 speaker output, 0 video upload overhead).
    public func start(apiKey: String, model: String, baseURL: String = "") async {
        stop()

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            state = .failed(message: "未配置 GEMINI_API_KEY。请点击 ⚙️ 填入 Google 官方 Gemini Key（或写入 .env）。")
            return
        }

        guard LiveAudioEngine.detectedMicrophoneName() != nil else {
            state = .failed(message: "未检测到麦克风设备，请接入耳麦或连接蓝牙麦克风后再开启语音发令。")
            return
        }

        let micGranted = await LiveAudioEngine.requestMicrophonePermission()
        guard micGranted else {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
            state = .failed(message: "缺少麦克风权限，已打开系统设置 -> 麦克风，请勾选 OpenSkydive 后重试。")
            return
        }

        guard let wsURL = Self.resolveLiveWebSocketURL(baseURL: baseURL) else {
            state = .failed(message: "无效的语音流 WebSocket 地址")
            return
        }

        state = .connecting
        liveUserTranscript = ""

        let normalizedModel = model.hasPrefix("models/") ? model : "models/\(model)"
        DiagnosticLog.info("Silent VoiceCommandListener connecting -> \(wsURL.host ?? "googleapis") (model=\(normalizedModel))")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: cfg)
        self.urlSession = session

        var request = URLRequest(url: wsURL)
        request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        let ws = session.webSocketTask(with: request)
        ws.maximumMessageSize = 4 * 1024 * 1024
        self.webSocketTask = ws
        ws.resume()

        let (outboundStream, outboundCont) = AsyncStream<String>.makeStream()
        self.sendContinuation = outboundCont
        self.senderTask = Task { [weak ws] in
            for await jsonText in outboundStream {
                guard let ws, !Task.isCancelled else { break }
                do {
                    try await ws.send(.string(jsonText))
                } catch {
                    break
                }
            }
        }

        if let setupJSON = Self.buildSetupPayloadJSON(model: normalizedModel) {
            enqueueOutboundJSON(setupJSON)
        }

        self.receiverTask = Task { [weak self] in
            await self?.runReceiveLoop(ws: ws, modelLabel: model)
        }
    }

    public func stop() {
        commitDebounceTask?.cancel()
        commitDebounceTask = nil
        silenceTask?.cancel()
        silenceTask = nil
        utterance.reset()
        localSpeechActive = false
        audioEngine.stop()
        onSpeechFinished?()

        receiverTask?.cancel()
        receiverTask = nil
        sendContinuation?.finish()
        sendContinuation = nil
        senderTask?.cancel()
        senderTask = nil

        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil

        micLevel = 0.0
        if case .failed = state {
            // Keep visible failure banner
        } else {
            state = .disconnected
        }
    }

    // MARK: - WebSocket Protocol & Utterance Commit

    public static func resolveLiveWebSocketURL(baseURL: String) -> URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        if raw.isEmpty || !raw.contains("googleapis.com") {
            return URL(string: "wss://generativelanguage.googleapis.com\(path)")
        }
        raw = raw.replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        while raw.hasSuffix("/") { raw.removeLast() }
        if raw.hasSuffix("/v1beta") { raw.removeLast("/v1beta".count) }
        if raw.contains("BidiGenerateContent") { return URL(string: raw) }
        return URL(string: "\(raw)\(path)")
    }

    static func buildSetupPayloadJSON(model: String) -> String? {
        let payload: [String: Any] = [
            "setup": [
                "model": model,
                "generationConfig": [
                    "responseModalities": ["AUDIO"]
                ],
                "realtimeInputConfig": [
                    "automaticActivityDetection": [
                        "disabled": false,
                        "startOfSpeechSensitivity": "START_SENSITIVITY_LOW",
                        "endOfSpeechSensitivity": "END_SENSITIVITY_LOW",
                        "prefixPaddingMs": 150,
                        "silenceDurationMs": 1000
                    ]
                ],
                "inputAudioTranscription": [:] as [String: Any],
                "systemInstruction": [
                    "parts": [
                        ["text": silentTranscriberInstruction]
                    ]
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func enqueueOutboundJSON(_ json: String) {
        sendContinuation?.yield(json)
    }

    private func runReceiveLoop(ws: URLSessionWebSocketTask, modelLabel: String) async {
        do {
            while !Task.isCancelled {
                let message = try await ws.receive()
                guard !Task.isCancelled, webSocketTask === ws else { return }
                let data: Data = {
                    switch message {
                    case .string(let s): return Data(s.utf8)
                    case .data(let d): return d
                    @unknown default: return Data()
                    }
                }()
                guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                handleInboundObject(root, modelLabel: modelLabel)
            }
        } catch {
            if Task.isCancelled || webSocketTask == nil { return }
            DiagnosticLog.info("VoiceCommandListener WebSocket closed: \(error.localizedDescription)")
            state = .failed(message: "语音监听连接中断: \(error.localizedDescription)")
            stop()
        }
    }

    private func handleInboundObject(_ root: [String: Any], modelLabel: String) {
        if root["setupComplete"] != nil {
            do {
                let micStarted = try audioEngine.start()
                hasMicrophoneDevice = micStarted
                audioEngine.isMuted = isMicMuted
            } catch {
                state = .failed(message: error.localizedDescription)
                stop()
                return
            }
            state = .listening
            log("🎙️ 静默语音发令已开启（只听不说 · 说完自动交给视觉模型连续执行）")
            return
        }

        guard !isMicMuted, let sc = root["serverContent"] as? [String: Any] else {
            return
        }

        if let inTr = sc["inputTranscription"] as? [String: Any],
           let userPiece = inTr["text"] as? String,
           !userPiece.isEmpty {
            // Immediately drop foreign-script hallucination chunks (Japanese/Korean/Vietnamese from music crosstalk)
            if Self.containsDisallowedForeignScript(userPiece) {
                DiagnosticLog.info("Dropping foreign-script ASR hallucination chunk: '\(userPiece)'")
            } else {
                let isFirstPiece = utterance.text.isEmpty
                if utterance.append(userPiece) {
                    if isFirstPiece { onSpeechStarted?() }
                    let preview = Self.normalizeChineseSpacing(utterance.text)
                    liveUserTranscript = preview
                    scheduleUtteranceCommit(afterMs: Self.commitDelayMs(preview))
                }
            }
        }

        // Only force-commit on `turnComplete` if the buffer doesn't look like a dangling half-sentence prefix!
        if (sc["turnComplete"] as? Bool) == true {
            let preview = Self.normalizeChineseSpacing(utterance.text)
            if !preview.isEmpty, Self.looksLikeIncompletePrefix(preview) {
                return
            }
            commitPendingUtteranceNow()
            if !localSpeechActive {
                utterance.reset()
                finishSpeech()
            }
        }
    }

    static func commitDelayMs(_ preview: String) -> UInt64 {
        if isStopCommand(preview) { return 60 }
        if looksLikeIncompletePrefix(preview) { return 1650 }
        if DirectionalInput.match(preview) != nil { return 140 }
        if let last = preview.last, "。！？!?".contains(last) { return 320 }
        if LocalReflexRouter.match(goal: preview) != nil { return 550 }
        return 900
    }

    private func scheduleUtteranceCommit(afterMs: UInt64) {
        commitDebounceTask?.cancel()
        commitDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: afterMs * 1_000_000)
            guard let self, !Task.isCancelled else { return }
            guard !self.localSpeechActive else { return }
            self.commitPendingUtteranceNow()
        }
    }

    private func commitPendingUtteranceNow() {
        commitDebounceTask?.cancel()
        commitDebounceTask = nil

        let cleaned = Self.normalizeChineseSpacing(utterance.consume())
        defer { if !localSpeechActive { finishSpeech() } }
        guard !cleaned.isEmpty else { return }

        // Check for quick voice emergency stop commands ("停", "停止", "停一下", "别点了")
        if Self.isStopCommand(cleaned) {
            liveUserTranscript = "🛑 \(cleaned)"
            log("🛑 语音急停指令: \(cleaned)")
            onVoiceStopRequested?()
            return
        }

        // Filter out 1-char ambient noise / filler syllables ("嗯", "啊", "哦", single punctuation)
        guard !Self.looksLikeIncompletePrefix(cleaned), Self.isMeaningfulVoiceCommand(cleaned) else {
            DiagnosticLog.info("Ignoring short/noise utterance: '\(cleaned)'")
            return
        }

        liveUserTranscript = cleaned
        log("🗣️ 语音下达指令: \(cleaned)")
        onVoiceCommandCommitted?(cleaned)
    }

    private func handleLocalSpeechActivity(_ active: Bool) {
        guard state == .listening, !isMicMuted else {
            onSpeechFinished?()
            return
        }
        localSpeechActive = active
        silenceTask?.cancel()
        if active {
            utterance.speechStarted()
            if utterance.text.isEmpty { onSpeechStarted?() }
            return
        }
        if utterance.consumed {
            finishSpeech()
        } else if !utterance.text.isEmpty {
            scheduleUtteranceCommit(afterMs: Self.commitDelayMs(Self.normalizeChineseSpacing(utterance.text)))
        } else {
            // Release a pause caused by noise even if the recognizer returns no transcription.
            silenceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard let self, !Task.isCancelled, !self.localSpeechActive,
                      self.utterance.text.isEmpty else { return }
                self.finishSpeech()
            }
        }
    }

    private func finishSpeech() {
        silenceTask?.cancel()
        silenceTask = nil
        onSpeechFinished?()
    }

    func discardPendingUtterance() {
        commitDebounceTask?.cancel()
        commitDebounceTask = nil
        _ = utterance.consume()
    }

    /// Removes artificial spaces inserted between CJK characters by streaming ASR (e.g. "打 开 QQ 音 乐" -> "打开 QQ 音乐")
    /// while keeping normal spaces around English words and numbers.
    static func normalizeChineseSpacing(_ input: String) -> String {
        let collapsed = input
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard collapsed.count > 1 else {
            return collapsed.first ?? ""
        }
        var out = collapsed[0]
        for idx in 1..<collapsed.count {
            let prevLast = out.unicodeScalars.last
            let nextFirst = collapsed[idx].unicodeScalars.first
            if let p = prevLast, let n = nextFirst, isCJKScalar(p) && isCJKScalar(n) {
                out += collapsed[idx]
            } else if let p = prevLast, let n = nextFirst,
                      (isCJKScalar(p) && isCJKPunctuation(n)) || (isCJKPunctuation(p) && isCJKScalar(n)) {
                out += collapsed[idx]
            } else {
                out += " " + collapsed[idx]
            }
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        // Fix common spoken ASR homophone for 2048 ("玩 248" / "玩248" -> "玩 2048")
        out = out.replacingOccurrences(of: "玩 248", with: "玩 2048")
            .replacingOccurrences(of: "玩248", with: "玩 2048")
        return out
    }

    /// Rejects Korean Hangul, Japanese Hiragana/Katakana, Vietnamese/extended Latin diacritics, and Cyrillic/Thai/Arabic
    /// hallucinated from background music or headphone crosstalk.
    static func containsDisallowedForeignScript(_ text: String) -> Bool {
        for s in text.unicodeScalars {
            let v = s.value
            // Japanese Hiragana & Katakana
            if (0x3040...0x30FF).contains(v) || (0x31F0...0x31FF).contains(v) { return true }
            // Korean Hangul Syllables & Jamo
            if (0xAC00...0xD7AF).contains(v) || (0x1100...0x11FF).contains(v) || (0x3130...0x318F).contains(v) { return true }
            // Extended Latin with diacritics (Vietnamese / French / Spanish music lyric hallucinations like "sao sảng nè")
            if (0x00C0...0x024F).contains(v) || (0x1E00...0x1EFF).contains(v) { return true }
            // Cyrillic / Arabic / Thai
            if (0x0400...0x06FF).contains(v) || (0x0E00...0x0E7F).contains(v) { return true }
        }
        return false
    }

    private static func isShortCommand(_ text: String) -> Bool {
        DirectionalInput.match(text) != nil || LocalReflexRouter.match(goal: text) != nil
    }

    static func looksLikeIncompletePrefix(_ text: String) -> Bool {
        let stripped = text
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
            .replacingOccurrences(of: "。", with: "")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: " ", with: "")
        let danglingPrefixes: Set<String> = [
            "帮我", "来帮我", "请帮我", "你帮我", "打开", "帮我打开", "去", "帮我去", "搜索", "帮我搜", "最新的", "找一篇"
        ]
        if danglingPrefixes.contains(stripped) { return true }
        if ["帮我搜索", "请搜索", "在浏览器搜索", "在当前页面搜索", "新建网页搜索", "在当前谷歌浏览器搜索"].contains(stripped) { return true }
        if isShortCommand(stripped) { return false }
        return stripped.count <= 2 && !isStopCommand(stripped)
    }

    static func isStopCommand(_ text: String) -> Bool {
        let normalized = normalizeChineseSpacing(text)
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
            .lowercased()
        let firstClause = normalized.split(whereSeparator: { "，。；！,.!;".contains($0) }).first
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let stopPhrases: Set<String> = [
            "停", "停止", "停下", "停一下", "停止一下", "停一停", "先停下", "先停一下", "先停", "停下吧", "停止操作",
            "停止执行", "停止当前任务", "别动", "别动了", "别点了", "别按了", "不要再动了", "暂停",
            "stop", "stop now", "cancel"
        ]
        return stopPhrases.contains(normalized) || firstClause.map(stopPhrases.contains) == true
    }

    static func isMeaningfulVoiceCommand(_ text: String) -> Bool {
        if containsDisallowedForeignScript(text) {
            return false
        }
        let stripped = text
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
            .replacingOccurrences(of: "。", with: "")
            .replacingOccurrences(of: "？", with: "")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: " ", with: "")
        let noiseFillers: Set<String> = ["嗯", "啊", "哦", "呃", "唉", "哈", "喂", "ok", "okay", "uh", "um", "技术"]
        if noiseFillers.contains(stripped.lowercased()) {
            return false
        }
        if DirectionalInput.match(text) != nil { return true }

        let hanCount = stripped.unicodeScalars.filter(isCJKScalar).count
        if hanCount == 0 {
            // Pure English without Chinese: only accept if it begins with an explicit desktop command verb
            let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let allowedEnglishPrefixes = ["open ", "click ", "scroll ", "search ", "play ", "go to "]
            return allowedEnglishPrefixes.contains(where: { lower.hasPrefix($0) })
        }
        return stripped.count >= 3 || isShortCommand(stripped)
    }

    private static func isCJKScalar(_ s: UnicodeScalar) -> Bool {
        (0x4E00...0x9FFF).contains(s.value) || (0x3400...0x4DBF).contains(s.value)
    }

    private static func isCJKPunctuation(_ s: UnicodeScalar) -> Bool {
        (0x3000...0x303F).contains(s.value) || (0xFF00...0xFFEF).contains(s.value)
    }

    private func log(_ entry: String) {
        DiagnosticLog.info(entry)
        onLogEvent?(entry)
    }
}
