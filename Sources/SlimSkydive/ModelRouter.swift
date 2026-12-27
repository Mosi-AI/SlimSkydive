import Foundation
import SlimSkydiveCore
import Security

enum KeychainSecrets {
    private static func baseQuery(_ provider: ProviderKind) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.slimskydive.vision",
            kSecAttrAccount as String: provider.rawValue,
        ]
    }

    static func save(_ key: String, for provider: ProviderKind) throws {
        guard provider.requiresAPIKey else { return }
        var spec = baseQuery(provider)
        let payload = [kSecValueData as String: Data(key.utf8)]
        let status: OSStatus
        if key.isEmpty {
            status = SecItemDelete(spec as CFDictionary)
        } else {
            let updated = SecItemUpdate(spec as CFDictionary, payload as CFDictionary)
            if updated == errSecItemNotFound {
                spec.merge(payload) { _, new in new }
                spec[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(spec as CFDictionary, nil)
            } else {
                status = updated
            }
        }
        guard status == errSecSuccess || (key.isEmpty && status == errSecItemNotFound) else {
            throw SlimSkydiveError("系统钥匙串写入失败（状态码 \(status)）。")
        }
    }

    static func read(_ provider: ProviderKind) throws -> String {
        var spec = baseQuery(provider)
        spec[kSecReturnData as String] = true
        var item: CFTypeRef?
        if SecItemCopyMatching(spec as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data,
            let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !key.isEmpty
        {
            return key
        }
        if let envKey = readFromEnvironmentOrDotEnv(for: provider) {
            return envKey
        }
        throw SlimSkydiveError("请先在「设置」中填入 \(provider.rawValue) 的 API Key，或写入 ~/.env (\(provider.envKeyName ?? "API_KEY"))。")
    }

    static func hasKey(_ provider: ProviderKind) -> Bool {
        (try? read(provider)) != nil
    }

    private static func readFromEnvironmentOrDotEnv(for provider: ProviderKind) -> String? {
        guard let varName = provider.envKeyName else { return nil }
        if let direct = ProcessInfo.processInfo.environment[varName]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !direct.isEmpty
        {
            return direct
        }
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".env"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".env"),
        ]
        for fileURL in candidates {
            guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            for rawLine in contents.split(whereSeparator: \.isNewline) {
                var line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                if line.hasPrefix("export ") {
                    line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                }
                guard line.hasPrefix(varName + "=") else { continue }
                var val = String(line.dropFirst(varName.count + 1)).trimmingCharacters(in: .whitespaces)
                if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")),
                    val.count >= 2
                {
                    val = String(val.dropFirst().dropLast())
                }
                if !val.isEmpty {
                    return val
                }
            }
        }
        return nil
    }
}

struct PlannedTurnResult: Sendable {
    let rawReply: String
    let plan: AgentTurnPlan
    let protocolMode: String
    let toolSchemaCount: Int
    let toolCalls: [ToolRegistry.RawToolCall]
    let reasoningContent: String
    let finishReason: String?
    let usage: TokenUsageTrace?
    enum Retry { case format }
    let retry: Retry?
    let retryReason: String?
    let firstAttemptRaw: String?
}

struct PlannerReply: Sendable {
    let content: String
    let toolCalls: [ToolRegistry.RawToolCall]
    var reasoningContent: String = ""
    var finishReason: String?
    var usage: TokenUsageTrace?

    func decoded(allowedSurface: ToolSurface = .full) throws -> (raw: String, plan: AgentTurnPlan) {
        guard !toolCalls.isEmpty else {
            if let parsed = try? AgentTurnPlan.parse(content) {
                return (content, parsed)
            }
            // Standard Native Tools completion: when the model returns a genuine natural-language
            // answer with zero `tool_calls` (and NOT a malformed JSON / leaked tool-call payload),
            // accept it cleanly as `.completed` instead of failing a finished task.
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty,
                !trimmed.hasPrefix("{"),
                !trimmed.hasPrefix("["),
                !trimmed.contains("\"tool_calls\""),
                !trimmed.contains("\"action\":")
            {
                let plan = AgentTurnPlan(narration: trimmed, status: .completed, annotations: [], steps: [])
                return (trimmed, plan)
            }
            return (content, try AgentTurnPlan.parse(content))
        }
        let plan = try ToolRegistry.buildTurnPlan(from: toolCalls, assistantText: content, allowedSurface: allowedSurface)
        return (ToolRegistry.formatHistorySummary(for: plan, toolCalls: toolCalls), plan)
    }
}

protocol PlannerService: Sendable {
    func hasStatefulContext(for provider: ProviderKind) async -> Bool
    func warmup(provider: ProviderKind, model: String, systemInstruction: String) async
    func complete(
        _ request: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws -> String
    func completeChatCompletionsWithTools(
        _ query: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws -> PlannerReply
    func resetConversation() async
    func disconnect() async
}

extension PlannerService {
    /// Routes OpenAI-compatible/DeepSeek turns through native `tools` calling with a single safe retry budget,
    /// never falling back to free-form JSON for auth/quota/server errors or malformed arguments.
    func planTurn(
        _ request: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)? = nil,
        canRetrySafely: @Sendable () -> Bool = { true }
    ) async throws -> PlannedTurnResult {
        let schemaCount = ToolRegistry.openAIToolsJSONObjects(toolSurface: request.toolSurface).count

        func retry(native: Bool, reason: String, firstRaw: String?) async throws -> PlannedTurnResult {
            try Task.checkCancellation()
            guard canRetrySafely() else { throw CancellationError() }
            let query = request.retryRequest(useNativeTools: native, rejectionReason: reason)
            if native {
                let reply = try await completeChatCompletionsWithTools(query, onPartialText: onPartialText)
                let (raw, plan) = try reply.decoded(allowedSurface: request.toolSurface)
                return PlannedTurnResult(
                    rawReply: raw,
                    plan: plan,
                    protocolMode: "Native Tools",
                    toolSchemaCount: schemaCount,
                    toolCalls: reply.toolCalls,
                    reasoningContent: reply.reasoningContent,
                    finishReason: reply.finishReason,
                    usage: reply.usage,
                    retry: .format,
                    retryReason: reason,
                    firstAttemptRaw: firstRaw
                )
            } else {
                let raw = try await complete(query, onPartialText: onPartialText)
                let plan = try AgentTurnPlan.parse(raw)
                return PlannedTurnResult(
                    rawReply: raw,
                    plan: plan,
                    protocolMode: (request.provider == .deepSeek || request.provider == .openAICompatible) ? "JSON Fallback" : "JSON",
                    toolSchemaCount: 0,
                    toolCalls: [],
                    reasoningContent: "",
                    finishReason: nil,
                    usage: nil,
                    retry: .format,
                    retryReason: reason,
                    firstAttemptRaw: firstRaw
                )
            }
        }

        switch request.provider {
        case .deepSeek, .openAICompatible:
            let reply: PlannerReply
            do {
                reply = try await completeChatCompletionsWithTools(request, onPartialText: onPartialText)
            } catch let error as SlimSkydiveError where error.message.contains("被截断") || error.message.contains("max_tokens") {
                return try await retry(native: true, reason: error.message, firstRaw: nil)
            } catch let error as SlimSkydiveError where Self.shouldFallbackFromTools(error) {
                return try await retry(native: false, reason: error.message, firstRaw: nil)
            }
            // A malformed proposal is not a provider capability failure. Keep workspace
            // tools available on retry, without allowing shell commands in free-form JSON.
            do {
                let (raw, plan) = try reply.decoded(allowedSurface: request.toolSurface)
                return PlannedTurnResult(
                    rawReply: raw,
                    plan: plan,
                    protocolMode: "Native Tools",
                    toolSchemaCount: schemaCount,
                    toolCalls: reply.toolCalls,
                    reasoningContent: reply.reasoningContent,
                    finishReason: reply.finishReason,
                    usage: reply.usage,
                    retry: nil,
                    retryReason: nil,
                    firstAttemptRaw: nil
                )
            } catch {
                let firstSummary = reply.toolCalls.isEmpty
                    ? reply.content
                    : reply.toolCalls.map { "\($0.name)(\($0.argumentsJSON))" }.joined(separator: "; ")
                return try await retry(native: true, reason: error.localizedDescription, firstRaw: firstSummary)
            }
        default:
            let raw = try await complete(request, onPartialText: onPartialText)
            do {
                return PlannedTurnResult(
                    rawReply: raw,
                    plan: try AgentTurnPlan.parse(raw),
                    protocolMode: "JSON",
                    toolSchemaCount: 0,
                    toolCalls: [],
                    reasoningContent: "",
                    finishReason: nil,
                    usage: nil,
                    retry: nil,
                    retryReason: nil,
                    firstAttemptRaw: nil
                )
            } catch {
                return try await retry(native: false, reason: error.localizedDescription, firstRaw: raw)
            }
        }
    }

    private static func shouldFallbackFromTools(_ error: SlimSkydiveError) -> Bool {
        let msg = error.message
        if msg.contains("HTTP 401") || msg.contains("HTTP 403") || msg.contains("HTTP 404")
            || msg.contains("HTTP 429") || msg.contains("HTTP 5")
            || msg.contains("被截断") || msg.contains("max_tokens")
        {
            return false
        }
        return msg.contains("HTTP 400") || msg.contains("返回内容为空") || msg.contains("JSON")
            || msg.contains("工具") || msg.contains("tool_calls") || msg.contains("未提供任何动作")
            || msg.contains("未返回有效")
    }
}

private final class DisallowRedirectsDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Unified multi-provider model router:
/// - `.codex`: Warm `CodexAppServerClient` JSON-RPC daemon with incremental thread context & `turn/interrupt`
/// - `.openAI`: Persistent `wss://api.openai.com/v1/responses` WebSocket with `previous_response_id` & Strict JSON Schema
/// - `.anthropic`, `.gemini`, `.openAICompatible`, `.ollama`: Clean HTTPS / local HTTP clients with structured JSON output
actor ModelRouter: PlannerService {
    private let urlSession: URLSession
    private let codexServer = CodexAppServerClient()

    private var openAISocket: URLSessionWebSocketTask?
    private var openAIPreviousResponseID: String?
    private var openAISocketInFlight = false

    /// Generous output cap across providers; plain-JSON SSE turns terminate early via
    /// `StreamingJSON.ObjectBalanceTracker` once the top-level `{...}` closes, so raising this cap
    /// adds zero latency to short turns while preventing mid-script truncation in `write_file`.
    private static let maxOutputTokens = 16_384

    private static let nativeToolContract =
        "TOOL CALLING MODE: Invoke the provided tool functions to act on the desktop or local workspace (prefer `ref` over `(x,y)` when listed). On every desktop action tool, set required `status='completed'` when this call finishes the entire user request and `status='acting'` whenever more steps or verification remain. You may batch multiple deterministic sequential tool calls in one turn when layout will not unexpectedly shift—for example, filling an entire table row in one turn using alternating `type` (without submit) + `hotkey('tab')` calls rather than emitting a standalone `tab` into an empty cell. For local files, use `read_file` for bounded line-numbered inspection, `write_file` to create new files/scripts, `edit_file` for exact targeted in-place patches (avoid shell `sed` slicing loops or rewriting whole files for small changes), and `run_command` to execute/verify CLI tools (batch independent probes into a single command). Use `ask_user` to clarify or hand off passwords/CAPTCHA, and call `finish` once every requirement and check passes. Keep any text narration brief."

    private static let verificationToolContract =
        "VERIFICATION MODE: You are an independent read-only reviewer. Use `run_command` or `read_file` to confirm outputs, exit codes, errors, warnings, and any attached image against the user goal. Do NOT modify files in this phase. Call `finish(summary)` when everything passes cleanly, or `request_repair(defects)` with concise actionable fixes if concrete defects remain."

    private static let verdictToolContract =
        "VERIFICATION VERDICT: You have already inspected the workspace outputs and attached visual result. Make your final judgment now: call `finish(summary)` if every requirement passes cleanly with zero errors/warnings and acceptable quality, OR call `request_repair(defects)` with concise actionable defects if anything still needs fixing."

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 4
        self.urlSession = URLSession(configuration: config, delegate: DisallowRedirectsDelegate(), delegateQueue: nil)
    }

    func hasStatefulContext(for provider: ProviderKind) async -> Bool {
        switch provider {
        case .codex:
            return false
        case .openAI:
            return openAIPreviousResponseID != nil && openAISocket != nil
        default:
            return false
        }
    }

    func warmup(provider: ProviderKind, model: String, systemInstruction: String) async {
        switch provider {
        case .deepSeek:
            await prewarmHTTPSConnection(for: .deepSeek, baseURL: ProviderKind.deepSeek.defaultBaseURL)
        case .codex:
            await codexServer.warmup(model: model, systemInstruction: systemInstruction)
        case .openAI:
            try? ensureOpenAISocketConnected()
        default:
            break
        }
    }

    func resetConversation() async {
        openAIPreviousResponseID = nil
        await codexServer.resetThread()
    }

    func disconnect() async {
        openAIPreviousResponseID = nil
        openAISocket?.cancel(with: .goingAway, reason: nil)
        openAISocket = nil
        await codexServer.shutdown()
    }

    func complete(
        _ request: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        switch request.provider {
        case .deepSeek:
            // Concurrent HTTP/2 multiplexed SSE stream: allows Speculative Preflight and immediate cancellation handoff with 0ms lock wait!
            return try await completeDeepSeek(request, onPartialText: onPartialText)
        case .codex:
            return try await codexServer.complete(request, onPartialText: onPartialText)
        case .openAI:
            guard !openAISocketInFlight else {
                throw SlimSkydiveError("上一轮 OpenAI WebSocket 请求尚未结束，请稍候。")
            }
            openAISocketInFlight = true
            defer { openAISocketInFlight = false }
            return try await completeOpenAIWebSocket(request, onPartialText: onPartialText)
        case .anthropic:
            return try await completeAnthropic(request)
        case .gemini:
            return try await completeGemini(request)
        case .openAICompatible:
            return try await completeOpenAICompatible(request, onPartialText: onPartialText)
        case .ollama:
            return try await completeOllama(request)
        }
    }

    // MARK: - OpenAI Responses WebSocket (Persistent + `previous_response_id` + Strict JSON Schema)

    private func ensureOpenAISocketConnected() throws {
        guard openAISocket == nil else { return }
        let apiKey = try KeychainSecrets.read(.openAI)
        var req = URLRequest(url: URL(string: "wss://api.openai.com/v1/responses")!)
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let ws = urlSession.webSocketTask(with: req)
        ws.resume()
        openAISocket = ws
        Stage.record(.warmupReady)
    }

    private func dropOpenAISocket() {
        openAISocket?.cancel(with: .goingAway, reason: nil)
        openAISocket = nil
        openAIPreviousResponseID = nil
    }

    private func completeOpenAIWebSocket(
        _ query: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws -> String {
        try ensureOpenAISocketConnected()
        guard let ws = openAISocket else { throw CancellationError() }

        guard let schemaData = query.jsonSchema.data(using: .utf8),
            let schemaObj = try JSONSerialization.jsonObject(with: schemaData) as? [String: Any]
        else {
            throw SlimSkydiveError("动作 JSON Schema 解析失败。")
        }

        var content: [[String: Any]] = [["type": "input_text", "text": query.turnPrompt]]
        if let refImg = query.referenceFrameJPEG {
            content.append([
                "type": "input_image",
                "image_url": "data:image/jpeg;base64," + refImg.base64EncodedString(),
            ])
        }
        if let preEncodedURL = query.currentFrameDataURL {
            content.append([
                "type": "input_image",
                "image_url": preEncodedURL,
            ])
        } else if let curImg = query.currentFrameJPEG {
            content.append([
                "type": "input_image",
                "image_url": "data:image/jpeg;base64," + curImg.base64EncodedString(),
            ])
        }

        let wireEffort = query.effort == .none ? "low" : query.effort.rawValue
        var payload: [String: Any] = [
            "type": "response.create",
            "model": query.model,
            "store": true,
            "instructions": query.systemInstruction,
            "reasoning": ["effort": wireEffort],
            "input": [["role": "user", "content": content]],
            "text": [
                "format": [
                    "type": "json_schema",
                    "name": "skydive_turn_plan",
                    "strict": true,
                    "schema": schemaObj,
                ]
            ],
        ]
        if query.isIncrementalTurn, let prevID = openAIPreviousResponseID {
            payload["previous_response_id"] = prevID
        }

        let jsonBytes = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let messageString = String(decoding: jsonBytes, as: UTF8.self)

        do {
            let (replyText, newResponseID) = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await ws.send(.string(messageString))
                var streamed = ""
                while true {
                    try Task.checkCancellation()
                    let packet: Data
                    switch try await ws.receive() {
                    case .data(let d): packet = d
                    case .string(let s): packet = Data(s.utf8)
                    @unknown default: throw SlimSkydiveError("未知的 WebSocket 消息帧。")
                    }
                    guard let event = try JSONSerialization.jsonObject(with: packet) as? [String: Any],
                        let type = event["type"] as? String
                    else { continue }

                    switch type {
                    case "response.output_text.delta":
                        if let delta = event["delta"] as? String, !delta.isEmpty {
                            streamed += delta
                            Stage.record(.modelDeltaReceived)
                            onPartialText?(streamed)
                        }
                    case "response.completed":
                        let responseObj = (event["response"] as? [String: Any]) ?? event
                        let respID = responseObj["id"] as? String
                        let full = Self.extractOpenAIOutputText(from: responseObj) ?? streamed
                        guard !full.isEmpty else {
                            throw SlimSkydiveError("OpenAI 返回内容为空。")
                        }
                        return (full, respID)
                    case "response.failed", "response.incomplete", "error", "response.cancelled":
                        let errMsg = ((event["error"] as? [String: Any])?["message"] as? String)
                            ?? "OpenAI Responses 请求未完成，请检查模型名称与额度。"
                        throw SlimSkydiveError(errMsg)
                    default:
                        continue
                    }
                }
            } onCancel: {
                ws.cancel(with: .goingAway, reason: nil)
            }
            if let newResponseID {
                openAIPreviousResponseID = newResponseID
            }
            return replyText
        } catch {
            dropOpenAISocket()
            throw error
        }
    }

    private static func extractOpenAIOutputText(from response: [String: Any]) -> String? {
        guard let outputs = response["output"] as? [[String: Any]] else { return nil }
        for item in outputs where item["type"] as? String == "message" {
            if let contents = item["content"] as? [[String: Any]] {
                for part in contents where part["type"] as? String == "output_text" {
                    if let text = part["text"] as? String, !text.isEmpty {
                        return text
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Anthropic Claude

    private func completeAnthropic(_ query: PlannerRequest) async throws -> String {
        let apiKey = try KeychainSecrets.read(.anthropic)
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        var blocks: [[String: Any]] = []
        for img in [query.referenceFrameJPEG, query.currentFrameJPEG].compactMap({ $0 }) {
            blocks.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/jpeg",
                    "data": img.base64EncodedString(),
                ],
            ])
        }
        blocks.append([
            "type": "text",
            "text": query.turnPrompt + "\n\n" + PromptBuilder.compactJSONContract,
        ])

        var messages: [[String: Any]] = []
        for turn in query.historyTurns {
            var parts: [[String: Any]] = [["type": "text", "text": turn.userText]]
            if let histImg = turn.imageJPEG {
                parts.append([
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": histImg.base64EncodedString(),
                    ],
                ])
            }
            messages.append(["role": "user", "content": parts])
            messages.append(["role": "assistant", "content": turn.assistantJSON])
        }
        messages.append(["role": "user", "content": blocks])

        let body: [String: Any] = [
            "model": query.model,
            "max_tokens": 1024,
            "system": query.systemInstruction,
            "messages": messages,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let (data, resp) = try await urlSession.data(for: req)
        try Self.verifyHTTP200(resp, data: data, provider: "Anthropic")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let content = root["content"] as? [[String: Any]],
            let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String
        else {
            throw SlimSkydiveError("无法解析 Anthropic 返回内容。")
        }
        return text
    }

    // MARK: - Google Gemini

    private func completeGemini(_ query: PlannerRequest) async throws -> String {
        let apiKey = try KeychainSecrets.read(.gemini)
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(query.model):generateContent") else {
            throw SlimSkydiveError("Gemini 模型名称格式无效。")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        var parts: [[String: Any]] = [
            ["text": query.turnPrompt + "\n\n" + PromptBuilder.compactJSONContract]
        ]
        for img in [query.referenceFrameJPEG, query.currentFrameJPEG].compactMap({ $0 }) {
            parts.append([
                "inline_data": [
                    "mime_type": "image/jpeg",
                    "data": img.base64EncodedString(),
                ]
            ])
        }

        var contents: [[String: Any]] = []
        for turn in query.historyTurns {
            var hParts: [[String: Any]] = [["text": turn.userText]]
            if let histImg = turn.imageJPEG {
                hParts.append([
                    "inline_data": [
                        "mime_type": "image/jpeg",
                        "data": histImg.base64EncodedString(),
                    ]
                ])
            }
            contents.append(["role": "user", "parts": hParts])
            contents.append(["role": "model", "parts": [["text": turn.assistantJSON]]])
        }
        contents.append(["role": "user", "parts": parts])

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": query.systemInstruction]]],
            "contents": contents,
            "generationConfig": [
                "responseMimeType": "application/json"
            ],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let (data, resp) = try await urlSession.data(for: req)
        try Self.verifyHTTP200(resp, data: data, provider: "Gemini")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let first = (root["candidates"] as? [[String: Any]])?.first,
            let content = first["content"] as? [String: Any],
            let text = (content["parts"] as? [[String: Any]])?.last?["text"] as? String
        else {
            throw SlimSkydiveError("无法解析 Gemini 返回内容。")
        }
        return text
    }

    // MARK: - DeepSeek V4.1 Flash (`deepseek-flash`) Ultra-Low-Latency Multimodal SSE Client

    private func prewarmHTTPSConnection(for provider: ProviderKind, baseURL: String) async {
        guard let apiKey = try? KeychainSecrets.read(provider) else { return }
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/models") else { return }
        Stage.record(.warmupStarted)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 4.0
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        _ = try? await urlSession.data(for: req)
        Stage.record(.warmupReady)
    }

    private func buildChatCompletionsURL(for provider: ProviderKind, baseURL: String) throws -> URL {
        let base = (baseURL.isEmpty ? provider.defaultBaseURL : baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/chat/completions"),
            let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else {
            throw SlimSkydiveError("\(provider == .deepSeek ? "DeepSeek" : "OpenAI 兼容接口") Base URL 无效。")
        }
        return url
    }

    nonisolated func buildChatCompletionsRequest(
        _ query: PlannerRequest,
        url: URL,
        apiKey: String,
        useNativeTools: Bool,
        includeThinkingControl: Bool,
        effortOverride: ReasoningEffort? = nil
    ) throws -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        // Text-first prefix ordering (`[System] + [Invariant UI Scene Text] -> [Dynamic Image LAST]`):
        // Preserves server KV-cache hit tokens across turns even when screen pixels change.
        var userParts: [[String: Any]] = [
            ["type": "text", "text": query.turnPrompt]
        ]
        if let refImg = query.referenceFrameJPEG {
            userParts.append([
                "type": "image_url",
                "image_url": ["url": "data:image/jpeg;base64," + refImg.base64EncodedString()],
            ])
        }
        if let preEncodedURL = query.currentFrameDataURL {
            userParts.append([
                "type": "image_url",
                "image_url": ["url": preEncodedURL],
            ])
        } else if let curImg = query.currentFrameJPEG {
            userParts.append([
                "type": "image_url",
                "image_url": ["url": "data:image/jpeg;base64," + curImg.base64EncodedString()],
            ])
        }

        let contractSuffix: String
        if useNativeTools {
            switch query.toolSurface {
            case .full, .guiOnly: contractSuffix = Self.nativeToolContract
            case .verification: contractSuffix = Self.verificationToolContract
            case .verdictOnly: contractSuffix = Self.verdictToolContract
            }
        } else {
            contractSuffix = PromptBuilder.compactJSONContract
        }
        var messages: [[String: Any]] = [
            ["role": "system", "content": query.systemInstruction + "\n\n" + contractSuffix]
        ]
        for turn in query.historyTurns {
            var hParts: [[String: Any]] = [["type": "text", "text": turn.userText]]
            if let histImg = turn.imageJPEG {
                hParts.append([
                    "type": "image_url",
                    "image_url": ["url": "data:image/jpeg;base64," + histImg.base64EncodedString()],
                ])
            }
            messages.append(["role": "user", "content": hParts])
            if useNativeTools && !turn.toolInteractions.isEmpty {
                let wireCalls: [[String: Any]] = turn.toolInteractions.map { item in
                    [
                        "id": item.id,
                        "type": "function",
                        "function": [
                            "name": item.name,
                            "arguments": item.argumentsJSON,
                        ],
                    ]
                }
                messages.append(["role": "assistant", "content": "", "tool_calls": wireCalls])
                for item in turn.toolInteractions {
                    messages.append([
                        "role": "tool",
                        "tool_call_id": item.id,
                        "content": item.result,
                    ])
                }
            } else {
                messages.append(["role": "assistant", "content": turn.assistantJSON])
            }
        }
        messages.append(["role": "user", "content": userParts])

        var body: [String: Any] = [
            "model": query.model,
            "stream": true,
            "stream_options": ["include_usage": true],
            "temperature": 0.1,
            "max_tokens": Self.maxOutputTokens,
            "messages": messages,
        ]
        if useNativeTools {
            body["tools"] = ToolRegistry.openAIToolsJSONObjects(toolSurface: query.toolSurface)
            body["tool_choice"] = "auto"
        } else {
            body["response_format"] = ["type": "json_object"]
        }

        if includeThinkingControl && query.provider == .deepSeek {
            let effectiveEffort = effortOverride ?? query.effort
            switch effectiveEffort {
            case .none:
                body["thinking"] = ["type": "disabled"]
            case .low, .medium:
                body["reasoning_effort"] = "low"
            case .high:
                body["reasoning_effort"] = "high"
            }
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return req
    }

    func completeChatCompletionsWithTools(
        _ query: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws -> PlannerReply {
        let providerLabel = query.provider == .deepSeek ? "DeepSeek" : "OpenAI-Compatible"
        let apiKey = try KeychainSecrets.read(query.provider)
        let url = try buildChatCompletionsURL(for: query.provider, baseURL: query.baseURL)
        let base = (query.baseURL.isEmpty ? query.provider.defaultBaseURL : query.baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        do {
            let req = try buildChatCompletionsRequest(
                query,
                url: url,
                apiKey: apiKey,
                useNativeTools: true,
                includeThinkingControl: query.provider == .deepSeek
            )
            return try await streamChatCompletionsSSE(
                request: req,
                providerLabel: providerLabel,
                allowJSONEarlyStop: false,
                onPartialText: onPartialText
            )
        } catch is CancellationError {
            if query.provider == .deepSeek {
                Task { await self.prewarmHTTPSConnection(for: .deepSeek, baseURL: base) }
            }
            throw CancellationError()
        } catch let err as SlimSkydiveError where query.provider == .deepSeek
            && query.effort != .none && err.message.contains("返回内容为空")
        {
            let req = try buildChatCompletionsRequest(
                query,
                url: url,
                apiKey: apiKey,
                useNativeTools: true,
                includeThinkingControl: true,
                effortOverride: ReasoningEffort.none
            )
            return try await streamChatCompletionsSSE(
                request: req,
                providerLabel: providerLabel,
                allowJSONEarlyStop: false,
                onPartialText: onPartialText
            )
        } catch let err as SlimSkydiveError where query.provider == .deepSeek
            && err.message.contains("HTTP 400")
            && (err.message.contains("thinking") || err.message.contains("reasoning_effort"))
        {
            let req = try buildChatCompletionsRequest(
                query,
                url: url,
                apiKey: apiKey,
                useNativeTools: true,
                includeThinkingControl: false
            )
            return try await streamChatCompletionsSSE(
                request: req,
                providerLabel: providerLabel,
                allowJSONEarlyStop: false,
                onPartialText: onPartialText
            )
        }
    }

    private func completeDeepSeek(
        _ query: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws -> String {
        let apiKey = try KeychainSecrets.read(.deepSeek)
        let url = try buildChatCompletionsURL(for: .deepSeek, baseURL: query.baseURL)
        let base = (query.baseURL.isEmpty ? ProviderKind.deepSeek.defaultBaseURL : query.baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        do {
            let req = try buildChatCompletionsRequest(
                query,
                url: url,
                apiKey: apiKey,
                useNativeTools: false,
                includeThinkingControl: true
            )
            return try await streamChatCompletionsSSE(
                request: req,
                providerLabel: "DeepSeek",
                onPartialText: onPartialText
            ).content
        } catch is CancellationError {
            // Re-warm TLS/HTTP2 tunnel asynchronously after mid-stream cancellation (prevents proxy RST_STREAM cold-reconnect spike on next turn)
            Task { await self.prewarmHTTPSConnection(for: .deepSeek, baseURL: base) }
            throw CancellationError()
        } catch let err as SlimSkydiveError where query.effort != .none && err.message.contains("返回内容为空") {
            let req = try buildChatCompletionsRequest(
                query,
                url: url,
                apiKey: apiKey,
                useNativeTools: false,
                includeThinkingControl: true,
                effortOverride: ReasoningEffort.none
            )
            return try await streamChatCompletionsSSE(
                request: req,
                providerLabel: "DeepSeek",
                onPartialText: onPartialText
            ).content
        } catch let err as SlimSkydiveError where err.message.contains("HTTP 400")
            && (err.message.contains("thinking") || err.message.contains("reasoning_effort"))
        {
            let req = try buildChatCompletionsRequest(
                query,
                url: url,
                apiKey: apiKey,
                useNativeTools: false,
                includeThinkingControl: false
            )
            return try await streamChatCompletionsSSE(
                request: req,
                providerLabel: "DeepSeek",
                onPartialText: onPartialText
            ).content
        }
    }

    // MARK: - OpenAI-Compatible Chat Completions (OpenRouter / Qwen / vLLM / LM Studio) with SSE Streaming

    private func completeOpenAICompatible(
        _ query: PlannerRequest,
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws -> String {
        let apiKey = try KeychainSecrets.read(.openAICompatible)
        let url = try buildChatCompletionsURL(for: .openAICompatible, baseURL: query.baseURL)
        let req = try buildChatCompletionsRequest(
            query,
            url: url,
            apiKey: apiKey,
            useNativeTools: false,
            includeThinkingControl: false
        )
        return try await streamChatCompletionsSSE(
            request: req,
            providerLabel: "OpenAI-Compatible",
            onPartialText: onPartialText
        ).content
    }

    private func streamChatCompletionsSSE(
        request: URLRequest,
        providerLabel: String,
        allowJSONEarlyStop: Bool = true,
        onPartialText: (@Sendable (String) -> Void)?
    ) async throws -> PlannerReply {
        let (bytes, resp) = try await urlSession.bytes(for: request)
        guard let http = resp as? HTTPURLResponse else {
            throw SlimSkydiveError("\(providerLabel) 网络响应异常。")
        }
        if !(200..<300).contains(http.statusCode) {
            var errorBody = ""
            for try await line in bytes.lines {
                errorBody += line + "\n"
                if errorBody.utf8.count > 4096 { break }
            }
            var detail = errorBody.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = detail.data(using: .utf8),
                let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let errObj = root["error"] as? [String: Any],
                let msg = errObj["message"] as? String
            {
                detail = msg
            }
            let suffix = detail.isEmpty ? "请检查模型名称、API Key 与网络。" : String(detail.prefix(240))
            throw SlimSkydiveError("\(providerLabel) 请求失败（HTTP \(http.statusCode)）：\(suffix)")
        }

        var accumulatedContent = ""
        var accumulatedReasoning = ""
        var rawFallbackLines: [String] = []
        var sawSSEData = false
        var sawFirstReasoningToken = false
        var sawFirstToolDelta = false
        var lastFinishReason: String?
        var usageTrace: TokenUsageTrace?
        var hitTokenLimit = false
        var jsonBalance = StreamingJSON.ObjectBalanceTracker()
        var toolAssembler = ToolRegistry.StreamingToolCallAssembler()

        func parseUsage(from dict: [String: Any]) {
            guard let u = dict["usage"] as? [String: Any] else { return }
            let prompt = (u["prompt_tokens"] as? Int) ?? 0
            let completion = (u["completion_tokens"] as? Int) ?? 0
            let details = u["prompt_tokens_details"] as? [String: Any]
            let cacheHit = (u["prompt_cache_hit_tokens"] as? Int)
                ?? (details?["cached_tokens"] as? Int)
                ?? 0
            if prompt > 0 || completion > 0 {
                usageTrace = TokenUsageTrace(promptTokens: prompt, completionTokens: completion, cacheHitTokens: cacheHit)
            }
        }

        func ingestToolCallsArray(_ rawCalls: [[String: Any]]) {
            for entry in rawCalls {
                let idx = (entry["index"] as? Int) ?? 0
                let id = entry["id"] as? String
                let fnObj = entry["function"] as? [String: Any]
                let name = fnObj?["name"] as? String
                let args = fnObj?["arguments"] as? String
                toolAssembler.feed(index: idx, id: id, name: name, argumentsChunk: args)
            }
            if !sawFirstToolDelta {
                sawFirstToolDelta = true
                Stage.record(.modelDeltaReceived)
            }
            let preview = toolAssembler.assembledCalls()
                .map { "\($0.name)(\($0.argumentsJSON.count) chars)…" }
                .joined(separator: " | ")
            onPartialText?(accumulatedContent.isEmpty ? preview : accumulatedContent + "\n" + preview)
        }

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix(":") { continue }

            if trimmed.hasPrefix("data:") {
                sawSSEData = true
                let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" {
                    break
                }
                guard let chunkData = payload.data(using: .utf8),
                    let chunk = try? JSONSerialization.jsonObject(with: chunkData) as? [String: Any]
                else { continue }
                parseUsage(from: chunk)
                guard let choice = (chunk["choices"] as? [[String: Any]])?.first else { continue }

                if let delta = choice["delta"] as? [String: Any] {
                    if let toolDeltas = delta["tool_calls"] as? [[String: Any]], !toolDeltas.isEmpty {
                        ingestToolCallsArray(toolDeltas)
                    }
                    if let content = delta["content"] as? String, !content.isEmpty {
                        accumulatedContent += content
                        Stage.record(.modelDeltaReceived)
                        onPartialText?(accumulatedContent)
                        // Early-stop ONLY when answering in plain JSON text without native `tool_calls`.
                        if allowJSONEarlyStop && !toolAssembler.hasAnyCall && jsonBalance.feed(content) {
                            break
                        }
                    } else if let reasoning = delta["reasoning_content"] as? String, !reasoning.isEmpty {
                        if accumulatedReasoning.utf8.count < 16_384 {
                            accumulatedReasoning += reasoning
                        }
                        if !sawFirstReasoningToken {
                            sawFirstReasoningToken = true
                            Stage.record(.modelDeltaReceived)
                        }
                    }
                } else if let msg = choice["message"] as? [String: Any] {
                    if let toolCalls = msg["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                        ingestToolCallsArray(toolCalls)
                    }
                    if let content = msg["content"] as? String, !content.isEmpty {
                        accumulatedContent += content
                        Stage.record(.modelDeltaReceived)
                        onPartialText?(accumulatedContent)
                        if allowJSONEarlyStop && !toolAssembler.hasAnyCall && jsonBalance.feed(content) {
                            break
                        }
                    }
                }

                if let finishReason = choice["finish_reason"] as? String {
                    lastFinishReason = finishReason
                    if finishReason == "length" {
                        hitTokenLimit = true
                    } else if finishReason == "tool_calls" || finishReason == "stop" {
                        // Don't break before trailing `usage` chunk when stream_options is active and we have native tools;
                        // DeepSeek sends usage in the same or immediately next chunk before `[DONE]`.
                        if allowJSONEarlyStop {
                            break
                        }
                    }
                }
            } else if !sawSSEData {
                rawFallbackLines.append(trimmed)
            }
        }

        if hitTokenLimit {
            throw SlimSkydiveError("\(providerLabel) 输出达到 max_tokens 上限 (\(Self.maxOutputTokens)) 被截断，请精简脚本或分步写入。")
        }

        let assembledCalls = toolAssembler.assembledCalls()
        if !assembledCalls.isEmpty || !accumulatedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PlannerReply(
                content: accumulatedContent,
                toolCalls: assembledCalls,
                reasoningContent: accumulatedReasoning,
                finishReason: lastFinishReason,
                usage: usageTrace
            )
        }

        // Fallback if an OpenAI-compatible server ignored `stream: true` and returned a single JSON body
        let joined = rawFallbackLines.joined(separator: "\n")
        if let data = joined.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            parseUsage(from: root)
            if let choice = (root["choices"] as? [[String: Any]])?.first,
                let message = choice["message"] as? [String: Any]
            {
                if let rawCalls = message["tool_calls"] as? [[String: Any]], !rawCalls.isEmpty {
                    ingestToolCallsArray(rawCalls)
                }
                let text = (message["content"] as? String) ?? ""
                let finish = choice["finish_reason"] as? String
                let fallbackCalls = toolAssembler.assembledCalls()
                if !fallbackCalls.isEmpty || !text.isEmpty {
                    return PlannerReply(
                        content: text,
                        toolCalls: fallbackCalls,
                        reasoningContent: (message["reasoning_content"] as? String) ?? "",
                        finishReason: finish,
                        usage: usageTrace
                    )
                }
            }
        }

        throw SlimSkydiveError("\(providerLabel) 返回内容为空。")
    }

    // MARK: - Local Ollama

    private func completeOllama(_ query: PlannerRequest) async throws -> String {
        let base = (query.baseURL.isEmpty ? ProviderKind.ollama.defaultBaseURL : query.baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/api/chat") else {
            throw SlimSkydiveError("Ollama 地址无效。")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var userMsg: [String: Any] = [
            "role": "user",
            "content": query.turnPrompt + "\n\nRequired JSON Schema:\n" + query.jsonSchema,
        ]
        let images = [query.referenceFrameJPEG, query.currentFrameJPEG].compactMap { $0?.base64EncodedString() }
        if !images.isEmpty {
            userMsg["images"] = images
        }

        var formatValue: Any = "json"
        if let schemaData = query.jsonSchema.data(using: .utf8),
            let schemaObj = try? JSONSerialization.jsonObject(with: schemaData)
        {
            formatValue = schemaObj
        }

        var ollamaMessages: [[String: Any]] = [
            ["role": "system", "content": query.systemInstruction]
        ]
        for turn in query.historyTurns {
            var hm: [String: Any] = ["role": "user", "content": turn.userText]
            if let histImg = turn.imageJPEG {
                hm["images"] = [histImg.base64EncodedString()]
            }
            ollamaMessages.append(hm)
            ollamaMessages.append(["role": "assistant", "content": turn.assistantJSON])
        }
        ollamaMessages.append(userMsg)

        let body: [String: Any] = [
            "model": query.model,
            "stream": false,
            "format": formatValue,
            "messages": ollamaMessages,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let (data, resp) = try await urlSession.data(for: req)
        try Self.verifyHTTP200(resp, data: data, provider: "Ollama")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = root["message"] as? [String: Any],
            let text = message["content"] as? String
        else {
            throw SlimSkydiveError("无法解析 Ollama 返回内容。")
        }
        return text
    }

    private static func verifyHTTP200(_ response: URLResponse, data: Data, provider: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw SlimSkydiveError("\(provider) 网络响应异常。")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SlimSkydiveError("\(provider) 请求失败（HTTP \(http.statusCode)），请检查模型名称、API Key 与网络。")
        }
    }
}
