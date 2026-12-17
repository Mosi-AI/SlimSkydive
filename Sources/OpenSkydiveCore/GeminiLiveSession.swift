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
    @Published public private(set) var finalTranscript = ""
    @Published public private(set) var loadStage = 0
    @Published public private(set) var loadMessage = "模型未加载"
    @Published public private(set) var micLevel: Float = 0.0
    @Published public private(set) var isMicMuted: Bool = false
    @Published public private(set) var hasMicrophoneDevice: Bool = (LiveAudioEngine.detectedMicrophoneName() != nil)

    public let audioEngine = LiveAudioEngine()

    private var localRecognizer: LocalSpeechRecognizer?
    private var sessionID = UUID()
    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var sendContinuation: AsyncStream<String>.Continuation?
    private var senderTask: Task<Void, Never>?
    private var receiverTask: Task<Void, Never>?
    private var commitDebounceTask: Task<Void, Never>?
    private var pendingUtteranceBuffer: String = ""

    public var gateMode: VoiceGateMode = .hardCode {
        didSet { if oldValue != gateMode { cancelGateDecisions() } }
    }
    var decideWithJev: (String) async throws -> Bool = JevVoiceGate.decide
    private var pendingDecisions: [String] = []
    private var decisionTask: Task<Void, Never>?

    var onSpeechStarted: (() -> Void)?
    /// Fired when a complete spoken user command is recognized and ready for silent multi-step execution.
    public var onVoiceCommandCommitted: ((String) -> Void)?
    /// Fired when the user speaks an immediate stop phrase (e.g., "停", "停止", "停下", "别点了").
    public var onVoiceStopRequested: (() -> Void)?
    public var onLogEvent: ((String) -> Void)?

    public init() {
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
            localRecognizer?.discardUtterance()
            if localRecognizer != nil {
                pendingUtteranceBuffer = ""
                liveUserTranscript = ""
            }
        }
    }

    /// Starts the silent real-time voice-command listener (mic-only, 0 speaker output, 0 video upload overhead).
    public func start(apiKey: String, model: String, baseURL: String = "") async {
        stop()

        liveUserTranscript = ""
        let settings = VoiceInputSettings()
        let id = sessionID
        state = .connecting
        audioEngine.onCaptureRecovery = { [weak self] exhausted in
            guard let self, self.sessionID == id else { return }
            if exhausted {
                self.state = .failed(message: "麦克风持续没有返回音频。请检查系统声音输入设备或重新连接耳机，再开启语音。")
                self.stop()
            } else {
                if settings.local {
                    self.loadMessage = "麦克风断流 · 正在重新连接"
                    self.localRecognizer?.discardUtterance()
                    self.pendingUtteranceBuffer = ""
                    self.liveUserTranscript = ""
                }
                self.log("麦克风断流，正在恢复采集")
            }
        }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.local || !trimmedKey.isEmpty else {
            state = .failed(message: "未配置 GEMINI_API_KEY。请点击 ⚙️ 填入 Google 官方 Gemini Key（或写入 .env）。")
            return
        }

        guard LiveAudioEngine.detectedMicrophoneName() != nil else {
            state = .failed(message: "未检测到麦克风设备，请接入耳麦或连接蓝牙麦克风后再开启语音发令。")
            return
        }

        let micGranted = await LiveAudioEngine.requestMicrophonePermission()
        guard id == sessionID else { return }
        guard micGranted else {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
            state = .failed(message: "缺少麦克风权限，已打开系统设置 -> 麦克风，请勾选 OpenSkydive 后重试。")
            return
        }

        if settings.local {
            loadMessage = "正在启动本地识别进程"
            let recognizer = LocalSpeechRecognizer()
            localRecognizer = recognizer
            recognizer.onEvent = { [weak self] event in
                guard let self, self.sessionID == id else { return }
                switch event.kind {
                case "loading":
                    self.loadStage = event.stage ?? 0
                    self.loadMessage = event.text
                case "ready":
                    self.loadStage = 4
                    self.loadMessage = "模型已就绪 · 等待麦克风音频"
                    self.beginListening()
                case "partial", "final":
                    guard !self.isMicMuted else { return }
                    if self.pendingUtteranceBuffer.isEmpty { self.onSpeechStarted?() }
                    self.pendingUtteranceBuffer = event.text
                    self.liveUserTranscript = Self.normalizeChineseSpacing(event.text)
                    if event.kind == "final" { self.commitPendingUtteranceNow() }
                default: break
                }
            }
            recognizer.onFailure = { [weak self] message in
                guard let self, self.sessionID == id else { return }
                self.state = .failed(message: message)
                self.stop()
            }
            audioEngine.onMicPCMChunk = { [weak self] pcm in
                DispatchQueue.main.async {
                    guard let self, self.sessionID == id, !self.isMicMuted else { return }
                    if self.loadMessage != "模型已就绪 · 正在接收麦克风音频" {
                        self.loadMessage = "模型已就绪 · 正在接收麦克风音频"
                        DiagnosticLog.info("LocalASR: receiving microphone PCM")
                    }
                    self.localRecognizer?.send(pcm)
                }
            }
            do { try recognizer.start(settings) }
            catch { state = .failed(message: error.localizedDescription); stop() }
            return
        }
        self.audioEngine.onMicPCMChunk = { [weak self] pcm16k in
            let b64 = pcm16k.base64EncodedString()
            let json = #"{"realtimeInput":{"audio":{"mimeType":"audio/pcm;rate=16000","data":""# + b64 + #""}}}"#
            Task { @MainActor [weak self] in
                guard let self, self.sessionID == id else { return }
                self.enqueueOutboundJSON(json)
            }
        }

        guard let wsURL = Self.resolveLiveWebSocketURL(baseURL: baseURL) else {
            state = .failed(message: "无效的语音流 WebSocket 地址")
            return
        }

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
        cancelGateDecisions()
        sessionID = UUID()
        localRecognizer?.stop()
        localRecognizer = nil
        loadStage = 0
        loadMessage = "模型未加载"
        liveUserTranscript = ""
        commitDebounceTask?.cancel()
        commitDebounceTask = nil
        pendingUtteranceBuffer = ""
        audioEngine.stop()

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
                guard webSocketTask === ws, !Task.isCancelled else { return }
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
            beginListening()
            return
        }

        guard let sc = root["serverContent"] as? [String: Any] else {
            return
        }

        if let inTr = sc["inputTranscription"] as? [String: Any],
           let userPiece = inTr["text"] as? String,
           !userPiece.isEmpty {
            ActivityTimeline.shared.mark(.cloudTranscript)
            // Immediately drop foreign-script hallucination chunks (Japanese/Korean/Vietnamese from music crosstalk)
            if gateMode == .hardCode && Self.containsDisallowedForeignScript(userPiece) {
                DiagnosticLog.info("Dropping foreign-script ASR hallucination chunk: '\(userPiece)'")
                return
            }
            if pendingUtteranceBuffer.isEmpty { onSpeechStarted?() }
            pendingUtteranceBuffer += userPiece
            let preview = Self.normalizeChineseSpacing(pendingUtteranceBuffer)
            liveUserTranscript = preview
            DiagnosticLog.info("VoiceCommand heard chunk: '\(userPiece)' -> buffer='\(preview)'")

            scheduleUtteranceCommit(afterMs: Self.commitDelayMs(preview))
        }

        // Only force-commit on `turnComplete` if the buffer doesn't look like a dangling half-sentence prefix!
        if (sc["turnComplete"] as? Bool) == true, !pendingUtteranceBuffer.isEmpty {
            let preview = Self.normalizeChineseSpacing(pendingUtteranceBuffer)
            if gateMode == .jev || !Self.looksLikeIncompletePrefix(preview) {
                commitPendingUtteranceNow()
            }
        }
    }

    private func beginListening() {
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
    }

    static func commitDelayMs(_ preview: String) -> UInt64 {
        if isStopCommand(preview) { return 120 }
        if looksLikeIncompletePrefix(preview) { return 1650 }
        if let last = preview.last, "。！？!?".contains(last) { return 320 }
        if LocalReflexRouter.match(goal: preview) != nil { return 550 }
        return 900
    }

    private func scheduleUtteranceCommit(afterMs: UInt64) {
        commitDebounceTask?.cancel()
        commitDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: afterMs * 1_000_000)
            guard let self, !Task.isCancelled else { return }
            self.commitPendingUtteranceNow()
        }
    }

    private func commitPendingUtteranceNow() {
        commitDebounceTask?.cancel()
        commitDebounceTask = nil

        let raw = pendingUtteranceBuffer
        pendingUtteranceBuffer = ""
        commitFinalTranscript(raw)
    }

    func commitFinalTranscript(_ raw: String) {
        let cleaned = Self.normalizeChineseSpacing(raw)
        guard !cleaned.isEmpty else { return }
        finalTranscript = cleaned
        liveUserTranscript = ""

        // Check for quick voice emergency stop commands ("停", "停止", "停一下", "别点了")
        if Self.isStopCommand(cleaned) {
            log("🛑 语音急停指令: \(cleaned)")
            cancelGateDecisions()
            onVoiceStopRequested?()
            return
        }

        if gateMode == .jev {
            enqueueGateDecision(cleaned)
            return
        }

        // Filter out 1-char ambient noise / filler syllables ("嗯", "啊", "哦", single punctuation)
        guard !Self.looksLikeIncompletePrefix(cleaned), Self.isMeaningfulVoiceCommand(cleaned) else {
            log("语音已定稿，未提交任务：未识别为完整的指令或提问。")
            return
        }

        submitTranscript(cleaned)
    }

    private func cancelGateDecisions() {
        decisionTask?.cancel()
        decisionTask = nil
        pendingDecisions.removeAll()
    }

    private func enqueueGateDecision(_ text: String) {
        pendingDecisions.append(text)
        guard decisionTask == nil else { return }
        decisionTask = Task {
            while !Task.isCancelled && !pendingDecisions.isEmpty {
                let next = pendingDecisions.removeFirst()
                log("Jev 正在判断语音指令")
                do {
                    let allowed = try await decideWithJev(next)
                    guard !Task.isCancelled else { return }
                    if allowed {
                        log("Jev 判定为 true，提交任务")
                        submitTranscript(next)
                    } else {
                        log("Jev 判定为 false，未提交任务")
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    log("Jev 判定失败，未提交任务：\(error.localizedDescription)")
                }
            }
            if !Task.isCancelled { decisionTask = nil }
        }
    }

    private func submitTranscript(_ cleaned: String) {
        log("🗣️ 语音下达指令: \(cleaned)")
        onVoiceCommandCommitted?(cleaned)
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
        ["向上", "向下", "向左", "向右"].contains(text) || LocalReflexRouter.match(goal: text) != nil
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
        let stripped = text
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
            .replacingOccurrences(of: "。", with: "")
            .replacingOccurrences(of: "！", with: "")
            .replacingOccurrences(of: "，", with: "")
            .lowercased()
        let stopPhrases: Set<String> = [
            "停", "停止", "停下", "停一下", "先停下", "别动", "别点了", "暂停", "stop", "cancel"
        ]
        return stopPhrases.contains(stripped)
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

        let hanCount = stripped.unicodeScalars.filter(isCJKScalar).count
        if hanCount == 0 {
            // Ignore hesitation words for classification; submit the original transcript verbatim.
            let words = text.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }
            let request = words.drop { ["ok", "okay", "um", "uh", "hey", "please"].contains($0) }
            guard let first = request.first, request.count >= 2 else { return false }
            if ["open", "click", "scroll", "search", "play"].contains(first) { return true }
            if request.starts(with: ["go", "to"]) { return request.count > 2 }
            if ["what", "what's", "what’s", "where", "which", "why", "how", "when", "who"].contains(first) {
                return true
            }
            if ["can", "could", "would", "will", "do", "did", "have", "are"].contains(first) {
                return request.dropFirst().first == "you" && request.count > 2
            }
            return false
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
