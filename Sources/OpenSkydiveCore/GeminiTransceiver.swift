import Foundation

public enum BackendMode: String, Sendable, CaseIterable {
    case openAICompatible = "openai"
    case geminiAPI = "gemini-api"

    public var displayName: String {
        switch self {
        case .openAICompatible:
            return "OpenAI 兼容 / 中转站 (/v1/chat/completions)"
        case .geminiAPI:
            return "Google Gemini 原生 (/v1beta)"
        }
    }
}

public enum ReasoningEffort: String, CaseIterable, Sendable {
    case none, low, medium
}

public struct GeminiConfiguration: Sendable {
    public var backend: BackendMode
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var selectedReasoningEffort: ReasoningEffort?
    public var reasoningEffort: ReasoningEffort {
        selectedReasoningEffort ?? (usesDMXTerraReasoning ? .none : .low)
    }

    public var supportsOpenAIReasoning: Bool {
        let name = model.lowercased()
        return backend == .openAICompatible && ["gpt-5", "gpt-6", "o1", "o3", "o4"].contains { name.hasPrefix($0) }
    }

    public var thinkingLevel: String
    public var maxRetainedFrames: Int
    public var geminiLiveApiKey: String
    public var geminiLiveModel: String

    public static let defaultGeminiBaseURL = "https://generativelanguage.googleapis.com"
    public static let defaultOpenAIBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gemini-3.5-flash-lite"
    public static let defaultLiveModel = "gemini-3.1-flash-live-preview"
    public static let presetLiveModels = [
        "gemini-3.1-flash-live-preview",
        "gemini-4-live",
        "gemini-3.8-live",
        "gemini-2.5-flash-native-audio-latest"
    ]
    public static let presetModels = [
        "qwen3-vl-plus",
        "gemini-3.5-flash-lite",
        "gpt-6.1-sol",
        "gpt-5.4-nano",
        "gpt-4o-mini",
        "gpt-4o",
        "gemini-3-flash-preview"
    ]
    public static let defaultThinkingLevel = "LOW"

    private static let defaultsBackendKey = "openskydive.backendMode"
    private static let defaultsBaseURLKey = "openskydive.baseURL"
    private static let defaultsApiKeyKey = "openskydive.geminiApiKey"
    private static let defaultsModelKey = "openskydive.geminiModel"
    private static let defaultsLiveApiKeyKey = "openskydive.geminiLiveApiKey"
    private static let defaultsLiveModelKey = "openskydive.geminiLiveModel"

    public init(
        backend: BackendMode = .openAICompatible,
        baseURL: String = "",
        apiKey: String = "",
        model: String = Self.defaultModel,
        thinkingLevel: String = Self.defaultThinkingLevel,
        maxRetainedFrames: Int = 1,
        geminiLiveApiKey: String = "",
        geminiLiveModel: String = Self.defaultLiveModel
    ) {
        self.backend = backend
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.thinkingLevel = thinkingLevel
        self.maxRetainedFrames = maxRetainedFrames
        self.geminiLiveApiKey = geminiLiveApiKey
        self.geminiLiveModel = geminiLiveModel
    }

    /// Resolves backend, relay baseURL, API key, and model.
    /// Priority: Explicit Process Environment (`env`) > User-saved UI Preferences (`UserDefaults`) > `.env` bootstrap file (`dotEnv`) > Defaults.
    public static func loadFromEnvironment() -> GeminiConfiguration {
        let env = ProcessInfo.processInfo.environment
        let dotEnv = Self.parseDotEnvFiles()

        func nonEmpty(_ s: String?) -> String? {
            guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }

        let cleanedBaseURL = nonEmpty(env["OPENSKYDIVE_BASE_URL"])
            ?? nonEmpty(env["OPENAI_BASE_URL"])
            ?? nonEmpty(env["GEMINI_BASE_URL"])
            ?? nonEmpty(UserDefaults.standard.string(forKey: defaultsBaseURLKey))
            ?? nonEmpty(dotEnv["OPENSKYDIVE_BASE_URL"])
            ?? nonEmpty(dotEnv["OPENAI_BASE_URL"])
            ?? nonEmpty(dotEnv["GEMINI_BASE_URL"])
            ?? ""

        let cleanedKey = nonEmpty(env["OPENSKYDIVE_API_KEY"])
            ?? nonEmpty(env["OPENAI_API_KEY"])
            ?? nonEmpty(env["GEMINI_API_KEY"])
            ?? nonEmpty(env["GOOGLE_API_KEY"])
            ?? nonEmpty(UserDefaults.standard.string(forKey: defaultsApiKeyKey))
            ?? nonEmpty(dotEnv["OPENSKYDIVE_API_KEY"])
            ?? nonEmpty(dotEnv["OPENAI_API_KEY"])
            ?? nonEmpty(dotEnv["GEMINI_API_KEY"])
            ?? nonEmpty(dotEnv["GOOGLE_API_KEY"])
            ?? ""

        let rawBackend = nonEmpty(env["OPENSKYDIVE_BACKEND"])
            ?? nonEmpty(UserDefaults.standard.string(forKey: defaultsBackendKey))
            ?? nonEmpty(dotEnv["OPENSKYDIVE_BACKEND"])

        let inferredBackend: BackendMode = {
            if !cleanedBaseURL.isEmpty {
                if cleanedBaseURL.contains("/v1beta") || cleanedBaseURL.contains("googleapis.com") {
                    return .geminiAPI
                }
                return .openAICompatible
            }
            if !cleanedKey.isEmpty {
                if env["OPENAI_API_KEY"] != nil || dotEnv["OPENAI_API_KEY"] != nil {
                    return .openAICompatible
                }
                return .geminiAPI
            }
            return .geminiAPI
        }()
        let resolvedBackend = rawBackend.flatMap(BackendMode.init(rawValue:)) ?? inferredBackend

        let cleanedModel = nonEmpty(env["OPENSKYDIVE_MODEL"])
            ?? nonEmpty(env["OPENAI_MODEL"])
            ?? nonEmpty(env["GEMINI_MODEL"])
            ?? nonEmpty(UserDefaults.standard.string(forKey: defaultsModelKey))
            ?? nonEmpty(dotEnv["OPENSKYDIVE_MODEL"])
            ?? nonEmpty(dotEnv["OPENAI_MODEL"])
            ?? nonEmpty(dotEnv["GEMINI_MODEL"])
            ?? ""
        let fallbackModel = Self.defaultModel

        let rawThinking = nonEmpty(env["GEMINI_THINKING_LEVEL"])
            ?? nonEmpty(dotEnv["GEMINI_THINKING_LEVEL"])
            ?? Self.defaultThinkingLevel

        let resolvedLiveKey = nonEmpty(env["GEMINI_LIVE_API_KEY"])
            ?? nonEmpty(env["GEMINI_API_KEY"])
            ?? nonEmpty(env["GOOGLE_API_KEY"])
            ?? nonEmpty(UserDefaults.standard.string(forKey: defaultsLiveApiKeyKey))
            ?? nonEmpty(dotEnv["GEMINI_LIVE_API_KEY"])
            ?? nonEmpty(dotEnv["GEMINI_API_KEY"])
            ?? nonEmpty(dotEnv["GOOGLE_API_KEY"])
            ?? (resolvedBackend == .geminiAPI ? cleanedKey : "")

        let resolvedLiveModel = nonEmpty(env["OPENSKYDIVE_LIVE_MODEL"])
            ?? nonEmpty(UserDefaults.standard.string(forKey: defaultsLiveModelKey))
            ?? nonEmpty(dotEnv["OPENSKYDIVE_LIVE_MODEL"])
            ?? Self.defaultLiveModel

        var finalBackend = resolvedBackend
        var finalModel = cleanedModel.isEmpty ? fallbackModel : cleanedModel
        // Auto-upgrade legacy slow middleman `gemini-3.1-flash-lite` preset to direct official Google `gemini-3.5-flash-lite` (~1.3s TTFT) when official key is available
        if finalModel == "gemini-3.1-flash-lite", !resolvedLiveKey.isEmpty {
            finalModel = "gemini-3.5-flash-lite"
            finalBackend = .geminiAPI
        }

        var config = GeminiConfiguration(
            backend: finalBackend,
            baseURL: cleanedBaseURL,
            apiKey: cleanedKey,
            model: finalModel,
            thinkingLevel: rawThinking,
            geminiLiveApiKey: resolvedLiveKey,
            geminiLiveModel: resolvedLiveModel
        )
        config.selectedReasoningEffort = UserDefaults.standard.string(forKey: "openskydive.reasoningEffort")
            .flatMap(ReasoningEffort.init(rawValue:))
        return config
    }

    public static func saveToUserDefaults(
        backend: BackendMode,
        baseURL: String,
        apiKey: String,
        model: String,
        geminiLiveApiKey: String? = nil,
        geminiLiveModel: String? = nil
    ) {
        UserDefaults.standard.set(backend.rawValue, forKey: defaultsBackendKey)
        UserDefaults.standard.set(baseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: defaultsBaseURLKey)
        UserDefaults.standard.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: defaultsApiKeyKey)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedModel.isEmpty {
            UserDefaults.standard.set(trimmedModel, forKey: defaultsModelKey)
        }
        if let liveKey = geminiLiveApiKey {
            UserDefaults.standard.set(liveKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: defaultsLiveApiKeyKey)
        }
        if let liveModel = geminiLiveModel?.trimmingCharacters(in: .whitespacesAndNewlines), !liveModel.isEmpty {
            UserDefaults.standard.set(liveModel, forKey: defaultsLiveModelKey)
        }
    }

    public mutating func saveReasoningEffort(_ effort: ReasoningEffort) {
        selectedReasoningEffort = effort
        UserDefaults.standard.set(effort.rawValue, forKey: "openskydive.reasoningEffort")
    }

    var usesDMXTerraReasoning: Bool {
        guard model.lowercased() == "gpt-6.1-terra",
              let host = URL(string: baseURL)?.host?.lowercased() else { return false }
        return host == "dmxapi.cn" || host.hasSuffix(".dmxapi.cn")
    }

    /// Normalizes a user-supplied relay URL into a `/v1/chat/completions` endpoint.
    public static func resolveOpenAIChatCompletionsURL(baseURL: String) -> URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            raw = defaultOpenAIBaseURL
        }
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        if raw.hasSuffix("/chat/completions") {
            return URL(string: raw)
        }
        if raw.hasSuffix("/v1") || raw.hasSuffix("/v1beta/openai") {
            return URL(string: "\(raw)/chat/completions")
        }
        return URL(string: "\(raw)/v1/chat/completions")
    }

    /// Normalizes a user-supplied base URL into a Gemini `/v1beta/models/{model}:streamGenerateContent?alt=sse` endpoint.
    public static func resolveGeminiStreamURL(baseURL: String, model: String) -> URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            raw = defaultGeminiBaseURL
        }
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        if raw.hasSuffix("/v1beta") {
            raw.removeLast("/v1beta".count)
        }
        let escapedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        return URL(string: "\(raw)/v1beta/models/\(escapedModel):streamGenerateContent?alt=sse")
    }

    private static func parseDotEnvFiles() -> [String: String] {
        var merged: [String: String] = [:]
        let homeEnv = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".env").path
        let cwdEnv = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".env").path
        let bundleAdjacentEnv = URL(fileURLWithPath: Bundle.main.bundlePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".env")
            .path

        for path in [homeEnv, bundleAdjacentEnv, cwdEnv] {
            guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for rawLine in content.components(separatedBy: .newlines) {
                var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix("#") { continue }
                if line.hasPrefix("export ") {
                    line.removeFirst("export ".count)
                    line = line.trimmingCharacters(in: .whitespaces)
                }
                guard let eq = line.firstIndex(of: "=") else { continue }
                let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
                var val = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                    if val.count >= 2 {
                        val.removeFirst()
                        val.removeLast()
                    }
                }
                if !key.isEmpty {
                    merged[key] = val
                }
            }
        }
        return merged
    }
}

/// Sliding-window conversation history that keeps only the most recent `maxRetainedFrames` screen images
/// in base64 so Prefill latency stays flat even over long multi-step tasks.
public struct RollingContext: Sendable {
    public struct TurnRecord: Sendable {
        public let stepNumber: Int
        public let frameMetaText: String
        public var overviewBase64: String?
        public var jpegBase64: String?
        public var modelResponseDSL: String
    }

    public let userGoal: String
    public let priorExchanges: [ConversationExchange]
    public let maxRetainedFrames: Int
    public let taskMode: AgentTaskMode
    public private(set) var turns: [TurnRecord] = []

    public init(
        userGoal: String,
        priorExchanges: [ConversationExchange] = [],
        maxRetainedFrames: Int = 2,
        taskMode: AgentTaskMode = .control
    ) {
        self.userGoal = userGoal
        self.priorExchanges = priorExchanges
        self.maxRetainedFrames = max(1, maxRetainedFrames)
        self.taskMode = taskMode
    }

    /// Formats the task header including compact text-only multi-turn conversation history when present.
    public func formattedGoalHeader() -> String {
        guard !priorExchanges.isEmpty else {
            return "Current Task: \(userGoal)"
        }
        var lines = [taskMode == .guide
            ? "Previous conversation and guidance. Use the latest screenshot to check what the user has done."
            : "Background history (ALREADY COMPLETED — do NOT re-execute old goals!):"]
        for (idx, item) in priorExchanges.suffix(3).enumerated() {
            lines.append("  \(idx + 1). Past request: \(item.userPrompt) -> Outcome: \(item.assistantOutcome)")
        }
        lines.append("CURRENT ACTIVE TASK (execute ONLY this request now): \(userGoal)")
        return lines.joined(separator: "\n")
    }

    public mutating func beginTurn(stepNumber: Int, frameMetaText: String, jpegData: Data, overview: Data? = nil) {
        turns.append(
            TurnRecord(
                stepNumber: stepNumber,
                frameMetaText: frameMetaText,
                overviewBase64: overview?.base64EncodedString(),
                jpegBase64: jpegData.base64EncodedString(),
                modelResponseDSL: ""
            )
        )
        compactOlderFrames()
    }

    public mutating func completeLatestTurn(modelDSL: String) {
        guard !turns.isEmpty else { return }
        turns[turns.count - 1].modelResponseDSL = modelDSL.isEmpty ? "# (no action)" : modelDSL
    }

    private mutating func compactOlderFrames() {
        guard turns.count > maxRetainedFrames else { return }
        let cutoff = turns.count - maxRetainedFrames
        for idx in 0..<cutoff {
            turns[idx].overviewBase64 = nil
            turns[idx].jpegBase64 = nil
        }
    }

    /// Serializes the rolling window into Gemini native `contents` JSON array structure.
    public func buildGeminiContents() -> [[String: Any]] {
        var contents: [[String: Any]] = []

        for (index, turn) in turns.enumerated() {
            var userParts: [[String: Any]] = []
            let header = (index == 0) ? "\(formattedGoalHeader())\n\(turn.frameMetaText)" : turn.frameMetaText
            userParts.append(["text": header])

            if let b64 = turn.jpegBase64 {
                userParts.append([
                    "inlineData": [
                        "mimeType": "image/jpeg",
                        "data": b64
                    ]
                ])
            } else {
                userParts.append([
                    "text": "[Earlier screen frame #\(turn.stepNumber) omitted for speed]"
                ])
            }

            if let overview = turn.overviewBase64 {
                userParts.append(["inlineData": ["mimeType": "image/jpeg", "data": overview]])
            }
            contents.append([
                "role": "user",
                "parts": userParts
            ])

            if !turn.modelResponseDSL.isEmpty {
                contents.append([
                    "role": "model",
                    "parts": [
                        ["text": turn.modelResponseDSL]
                    ]
                ])
            }
        }

        return contents
    }

    /// Serializes the rolling window into OpenAI-compatible `/v1/chat/completions` multimodal `messages` array.
    public func buildOpenAIMessages(systemPrompt: String) -> [[String: Any]] {
        var messages: [[String: Any]] = [
            [
                "role": "system",
                "content": systemPrompt
            ]
        ]

        for (index, turn) in turns.enumerated() {
            let header = (index == 0) ? "\(formattedGoalHeader())\n\(turn.frameMetaText)" : turn.frameMetaText
            if let b64 = turn.jpegBase64 {
                var contentParts: [[String: Any]] = [
                    [
                        "type": "text",
                        "text": header
                    ],
                    [
                        "type": "image_url",
                        "image_url": [
                            "url": "data:image/jpeg;base64,\(b64)"
                        ]
                    ]
                ]
                if let overview = turn.overviewBase64 {
                    contentParts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(overview)"]])
                }
                messages.append([
                    "role": "user",
                    "content": contentParts
                ])
            } else {
                messages.append([
                    "role": "user",
                    "content": "\(header)\n[Earlier screen frame #\(turn.stepNumber) omitted for speed]"
                ])
            }

            if !turn.modelResponseDSL.isEmpty {
                messages.append([
                    "role": "assistant",
                    "content": turn.modelResponseDSL
                ])
            }
        }

        return messages
    }
}

public enum GeminiTransceiverError: LocalizedError {
    case missingAPIKey
    case invalidEndpoint(String)
    case httpError(statusCode: Int, body: String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "未填写 API Key。请点击悬浮窗右上角 ⚙️ 填入中转站 API Key（或写入 .env）。"
        case .invalidEndpoint(let raw):
            return "无效的 API 地址: \(raw)"
        case .httpError(let code, let body):
            return "API 返回 HTTP \(code): \(body.prefix(260))"
        }
    }
}

/// Persistent HTTP/2 SSE streaming client supporting both OpenAI-compatible relay stations (`/v1/chat/completions`)
/// and Gemini native / reverse-proxy endpoints (`/v1beta/models/...:streamGenerateContent`).
public final class GeminiTransceiver: @unchecked Sendable {
    private static let annotationCommands = """
    box X1,Y1,X2,Y2 "short label"
    box X1,Y1,X2,Y2 inside "short text"
    circle X1,Y1,X2,Y2 "short label"
    circle X1,Y1,X2,Y2 inside "short text"
    arrow X1,Y1,X2,Y2 "short label"
    clear_annotations
    Each shape uses the current detail image coordinates (0..1000). Vertical and horizontal guides mark every 100 units, starting from the top left. For a circle give the corners of its bounding rectangle.
    Arrows point from the first pair to the second. Optional labels use the user's language.
    For interior text, use inside with the requested wording and enough space.
    Label text wraps automatically. Use the literal escape `\\n` inside a quoted label for a line break and `\\"` for a quotation mark. Keep each command on a single line.
    Use 'display <1|2>' on its own when workspace metadata offers a second display. Draw only after its detail image arrives.
    """

    public static let systemInstruction = """
    SlimSkydive executes your DSL on the user's Mac and returns the next screenshot. Interpret the goal and current frame, break it into actions, and execute across multiple turns as needed. Emit only raw Micro-DSL, one command per line. No plan, Markdown or JSON.

    Use the visible app directly. For a hidden or closed app, open it by exact name. Shortcuts may follow immediately, but wait for a new frame before clicking. In Chrome/Safari, focus the address bar with hotkey cmd+l (new tab: hotkey cmd+t), then text the exact URL/query and press return. Never click y<140 to focus the bar or open a tab. Check the next frame and wait if loading without repeating the search.
    Coordinates span the full monitor, top-left 0,0 to bottom-right 1000,1000. The yellow/black cursor's red tip marks its position. Interpolate between X guides (bottom labels) and Y guides (right labels) at 100..900. Stay within ActiveWindow bounds for its controls and prefer matching [AX Interactive Elements] @ X,Y centers.
    Negative scroll DY moves down, positive up. Alternatives: press pagedown or hotkey cmd+down/up. Avoid cmd+end.
    For action requests, issue commands and use done only after the screenshot confirms the goal. After open, click or press return, verify on the next frame. For continuous game play, keep taking multiple moves each turn. For questions, navigate until the answer is readable, then give the full answer in the user's language with done (multiline allowed). Before sending, paying, deleting or other irreversible actions, ask for confirmation.

    open <app name>
    inspect [X,Y]
    click X,Y
    move X,Y
    click
    click right
    double_click X,Y
    drag X,Y
    scroll DY,DX
    text <literal UTF-8 text to type>
    press <return|escape|tab|space|backspace|pagedown|pageup|up|down|left|right>
    hotkey <cmd+l|cmd+t|cmd+w|cmd+f|cmd+down|cmd+up|cmd+c|cmd+v|cmd+a|...>
    wait <milliseconds 50..1500>
    done <summary or detailed multi-line answer>
    ask <question>
    \(annotationCommands)
    For marking requests, use only annotations and done.
    """

    static func systemInstruction(for mode: AgentTaskMode) -> String {
        if mode == .control { return systemInstruction }
        return """
        Guide only. The user operates the Mac. Break the goal into steps from the latest screenshot. Emit only raw Micro-DSL, one command per line:
        \(annotationCommands)
        inspect [X,Y]
        ask <one short instruction for the user to perform>
        done <short result in the user's language>

        Mark the next visible target, then ask the user to act. For hidden targets ask the user to reveal them. Check the next frame before continuing. Use done only when complete.
        """
    }

    private let lock = NSLock()
    private let session: URLSession
    private var config: GeminiConfiguration
    private var supportsThinkingConfig: Bool = true
    private var lastWarmup: (host: String, time: ContinuousClock.Instant)?

    public init(configuration: GeminiConfiguration = .loadFromEnvironment()) {
        self.config = configuration
        let urlConfig = URLSessionConfiguration.ephemeral
        urlConfig.timeoutIntervalForRequest = 35
        urlConfig.timeoutIntervalForResource = 120
        urlConfig.httpMaximumConnectionsPerHost = 2
        urlConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: urlConfig)
    }

    public func updateConfiguration(_ newConfig: GeminiConfiguration) {
        lock.lock()
        let changed = (config.model != newConfig.model) || (config.baseURL != newConfig.baseURL)
        config = newConfig
        if changed {
            supportsThinkingConfig = true
        }
        lock.unlock()
    }

    public func currentConfiguration() -> GeminiConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    /// Pre-warms DNS + TCP + TLS 1.3 + HTTP/2 connection to the configured relay or Google host
    /// while the user is typing in the launcher, saving 150-300ms handshake latency on submit.
    public func prewarmConnection() {
        let cfg = currentConfiguration()
        let targetURL: URL? = {
            switch cfg.backend {
            case .openAICompatible:
                guard let full = GeminiConfiguration.resolveOpenAIChatCompletionsURL(baseURL: cfg.baseURL),
                      var comps = URLComponents(url: full, resolvingAgainstBaseURL: false) else {
                    return nil
                }
                comps.path = "/v1/models"
                return comps.url
            case .geminiAPI:
                if cfg.baseURL.isEmpty || cfg.baseURL.contains("dmxapi") {
                    return URL(string: "https://generativelanguage.googleapis.com/$discovery/rest?version=v1beta")
                }
                return URL(string: cfg.baseURL)
            }
        }()

        guard let url = targetURL, let host = url.host else { return }
        let shouldWarm = lock.withLock {
            if let prior = lastWarmup, prior.host == host,
               prior.time.duration(to: .now) < .seconds(25) { return false }
            lastWarmup = (host, .now)
            return true
        }
        guard shouldWarm else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 5
        let trace = ActivityTimeline.shared.begin(.apiWarmup)
        session.dataTask(with: req) { _, _, _ in ActivityTimeline.shared.end(trace) }.resume()
    }

    /// Streams raw Micro-DSL text deltas using either OpenAI-compatible SSE (`/v1/chat/completions`)
    /// or Gemini native SSE (`/v1beta/models/...:streamGenerateContent?alt=sse`).
    public func streamTurn(
        context: RollingContext,
        onFirstToken: @Sendable () -> Void,
        onTextChunk: @Sendable (String) async throws -> Void
    ) async throws {
        let (cfg, useThinking): (GeminiConfiguration, Bool) = lock.withLock {
            (config, supportsThinkingConfig)
        }

        let effectiveAPIKey: String = {
            if cfg.backend == .geminiAPI, !cfg.geminiLiveApiKey.isEmpty {
                return cfg.geminiLiveApiKey
            }
            return cfg.apiKey.isEmpty ? cfg.geminiLiveApiKey : cfg.apiKey
        }()

        guard !effectiveAPIKey.isEmpty else {
            throw GeminiTransceiverError.missingAPIKey
        }

        switch cfg.backend {
        case .openAICompatible:
            let isReasoningSeries = cfg.supportsOpenAIReasoning
            do {
                try await performOpenAISSEStream(
                    cfg: cfg,
                    context: context,
                    includeLegacySamplingParams: !isReasoningSeries,
                    includeReasoningEffort: isReasoningSeries,
                    onFirstToken: onFirstToken,
                    onTextChunk: onTextChunk
                )
            } catch let GeminiTransceiverError.httpError(code, body)
                where code == 400 && !cfg.usesDMXTerraReasoning && (
                    body.localizedCaseInsensitiveContains("temperature")
                    || body.localizedCaseInsensitiveContains("max_tokens")
                    || body.localizedCaseInsensitiveContains("reasoning_effort")
                ) {
                try await performOpenAISSEStream(
                    cfg: cfg,
                    context: context,
                    includeLegacySamplingParams: false,
                    includeReasoningEffort: false,
                    onFirstToken: onFirstToken,
                    onTextChunk: onTextChunk
                )
            }

        case .geminiAPI:
            do {
                try await performGeminiSSEStream(
                    cfg: cfg,
                    context: context,
                    includeThinkingConfig: useThinking,
                    onFirstToken: onFirstToken,
                    onTextChunk: onTextChunk
                )
            } catch let GeminiTransceiverError.httpError(code, body)
                where code == 400 && useThinking && (body.localizedCaseInsensitiveContains("thinking")) {
                lock.withLock {
                    supportsThinkingConfig = false
                }
                try await performGeminiSSEStream(
                    cfg: cfg,
                    context: context,
                    includeThinkingConfig: false,
                    onFirstToken: onFirstToken,
                    onTextChunk: onTextChunk
                )
            }
        }
    }

    // MARK: - OpenAI-Compatible Relay SSE (/v1/chat/completions)

    private func performOpenAISSEStream(
        cfg: GeminiConfiguration,
        context: RollingContext,
        includeLegacySamplingParams: Bool,
        includeReasoningEffort: Bool,
        onFirstToken: @Sendable () -> Void,
        onTextChunk: @Sendable (String) async throws -> Void
    ) async throws {
        guard let url = GeminiConfiguration.resolveOpenAIChatCompletionsURL(baseURL: cfg.baseURL) else {
            throw GeminiTransceiverError.invalidEndpoint(cfg.baseURL)
        }

        DiagnosticLog.info("OpenAI-compatible SSE request -> \(url.absoluteString) (model=\(cfg.model))")

        var payload: [String: Any] = [
            "model": cfg.model,
            "messages": context.buildOpenAIMessages(systemPrompt: Self.systemInstruction(for: context.taskMode)),
            "stream": true
        ]
        if includeLegacySamplingParams {
            payload["temperature"] = 0.1
            payload["max_tokens"] = 1024
        }
        if cfg.usesDMXTerraReasoning {
            payload["reasoning"] = ["effort": cfg.reasoningEffort.rawValue]
            payload["reasoning_effort"] = cfg.reasoningEffort.rawValue
        } else if includeReasoningEffort {
            payload["reasoning_effort"] = cfg.reasoningEffort.rawValue
        }

        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = bodyData

        var trace = ActivityTimeline.shared.begin(.apiWait)
        defer { ActivityTimeline.shared.end(trace) }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeminiTransceiverError.invalidEndpoint(url.absoluteString)
        }

        if !(200..<300).contains(http.statusCode) {
            var errorBytes: [UInt8] = []
            for try await b in bytes.prefix(2048) {
                errorBytes.append(b)
            }
            let errBody = String(bytes: errorBytes, encoding: .utf8) ?? ""
            DiagnosticLog.info("OpenAI-compatible HTTP \(http.statusCode): \(errBody.prefix(240))")
            throw GeminiTransceiverError.httpError(statusCode: http.statusCode, body: errBody)
        }

        var didSeeFirstToken = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonSlice = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if jsonSlice == "[DONE]" { return }
            if jsonSlice.isEmpty { continue }

            guard let data = jsonSlice.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if let errObj = root["error"] as? [String: Any],
               let msg = errObj["message"] as? String {
                throw GeminiTransceiverError.httpError(statusCode: 500, body: msg)
            }

            guard let choices = root["choices"] as? [[String: Any]],
                  let firstChoice = choices.first,
                  let delta = firstChoice["delta"] as? [String: Any] else {
                continue
            }

            if let text = delta["content"] as? String, !text.isEmpty {
                if !didSeeFirstToken {
                    didSeeFirstToken = true
                    ActivityTimeline.shared.end(trace)
                    trace = ActivityTimeline.shared.begin(.apiStream)
                    onFirstToken()
                }
                try await onTextChunk(text)
            } else if let contentParts = delta["content"] as? [[String: Any]] {
                for part in contentParts {
                    if let text = part["text"] as? String, !text.isEmpty {
                        if !didSeeFirstToken {
                            didSeeFirstToken = true
                            ActivityTimeline.shared.end(trace)
                            trace = ActivityTimeline.shared.begin(.apiStream)
                            onFirstToken()
                        }
                        try await onTextChunk(text)
                    }
                }
            }
        }
    }

    // MARK: - Gemini Native / Reverse-Proxy SSE (/v1beta/models/...:streamGenerateContent)

    private func performGeminiSSEStream(
        cfg: GeminiConfiguration,
        context: RollingContext,
        includeThinkingConfig: Bool,
        onFirstToken: @Sendable () -> Void,
        onTextChunk: @Sendable (String) async throws -> Void
    ) async throws {
        // When user selects Official Gemini Direct (`🚀直连`) while `cfg.baseURL` still holds an OpenAI relay URL,
        // route directly to `generativelanguage.googleapis.com` with `geminiLiveApiKey`!
        let useOfficialDirect = !cfg.geminiLiveApiKey.isEmpty
            && (cfg.baseURL.isEmpty || (!cfg.baseURL.contains("googleapis.com") && !cfg.baseURL.contains("/v1beta")))
        let effectiveBaseURL = useOfficialDirect ? GeminiConfiguration.defaultGeminiBaseURL : cfg.baseURL
        let effectiveKey = useOfficialDirect ? cfg.geminiLiveApiKey : (cfg.apiKey.isEmpty ? cfg.geminiLiveApiKey : cfg.apiKey)

        guard let url = GeminiConfiguration.resolveGeminiStreamURL(baseURL: effectiveBaseURL, model: cfg.model) else {
            throw GeminiTransceiverError.invalidEndpoint(effectiveBaseURL)
        }

        DiagnosticLog.info("Gemini native SSE request -> \(url.host ?? "googleapis") (model=\(cfg.model), officialDirect=\(useOfficialDirect))")

        var generationConfig: [String: Any] = [
            "temperature": 0.1,
            "maxOutputTokens": 1024
        ]
        if includeThinkingConfig && !cfg.thinkingLevel.isEmpty && cfg.thinkingLevel.uppercased() != "OFF" {
            generationConfig["thinkingConfig"] = [
                "includeThoughts": false,
                "thinkingLevel": cfg.thinkingLevel.uppercased()
            ]
        }

        let payload: [String: Any] = [
            "systemInstruction": [
                "parts": [
                    ["text": Self.systemInstruction(for: context.taskMode)]
                ]
            ],
            "contents": context.buildGeminiContents(),
            "generationConfig": generationConfig
        ]

        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(effectiveKey, forHTTPHeaderField: "x-goog-api-key")
        if !effectiveBaseURL.isEmpty && !useOfficialDirect {
            // Many Gemini reverse-proxy relays check Authorization: Bearer instead of x-goog-api-key
            request.setValue("Bearer \(effectiveKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = bodyData

        var trace = ActivityTimeline.shared.begin(.apiWait)
        defer { ActivityTimeline.shared.end(trace) }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeminiTransceiverError.invalidEndpoint(url.absoluteString)
        }

        if !(200..<300).contains(http.statusCode) {
            var errorBytes: [UInt8] = []
            for try await b in bytes.prefix(2048) {
                errorBytes.append(b)
            }
            let errBody = String(bytes: errorBytes, encoding: .utf8) ?? ""
            DiagnosticLog.info("Gemini SSE HTTP \(http.statusCode): \(errBody.prefix(240))")
            throw GeminiTransceiverError.httpError(statusCode: http.statusCode, body: errBody)
        }

        var didSeeFirstToken = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonSlice = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if jsonSlice == "[DONE]" { return }
            if jsonSlice.isEmpty { continue }

            guard let data = jsonSlice.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let firstCandidate = candidates.first,
                  let content = firstCandidate["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                continue
            }

            for part in parts {
                if let isThought = part["thought"] as? Bool, isThought {
                    continue
                }
                if let text = part["text"] as? String, !text.isEmpty {
                    if !didSeeFirstToken {
                        didSeeFirstToken = true
                        ActivityTimeline.shared.end(trace)
                        trace = ActivityTimeline.shared.begin(.apiStream)
                        onFirstToken()
                    }
                    try await onTextChunk(text)
                }
            }
        }
    }
}
