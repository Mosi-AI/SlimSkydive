import Foundation

public enum ExecutionMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case copilot = "实时协作"
    case confirmEach = "逐次确认"
    case guideOnly = "仅视觉引导"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .copilot: "常规点击、输入和滚动自动执行；支付、删除、发送与密码框强制确认"
        case .confirmEach: "每一步操作前先在屏幕高亮目标并等待你确认"
        case .guideOnly: "只在屏幕上画框、箭头和讲解，绝不注入任何点击或按键"
        }
    }
}

public enum MouseButton: String, Codable, Equatable, Sendable {
    case left, right, middle
}

public enum KeyModifier: String, Codable, Equatable, Hashable, Sendable {
    case command, shift, option, control
}

public enum AnnotationKind: String, Codable, Equatable, Sendable {
    case box, circle, arrow, label
}

public struct OverlayAnnotation: Codable, Equatable, Sendable {
    public let kind: AnnotationKind
    public let x: Int
    public let y: Int
    public let width: Int?
    public let height: Int?
    public let toX: Int?
    public let toY: Int?
    public let text: String?

    public static let maxNormalizedCoordinate = 1000

    public init(
        kind: AnnotationKind,
        x: Int,
        y: Int,
        width: Int? = nil,
        height: Int? = nil,
        toX: Int? = nil,
        toY: Int? = nil,
        text: String? = nil
    ) {
        self.kind = kind
        self.x = min(Self.maxNormalizedCoordinate, max(0, x))
        self.y = min(Self.maxNormalizedCoordinate, max(0, y))
        self.width = width.map { min(Self.maxNormalizedCoordinate, max(8, $0)) }
        self.height = height.map { min(Self.maxNormalizedCoordinate, max(8, $0)) }
        self.toX = toX.map { min(Self.maxNormalizedCoordinate, max(0, $0)) }
        self.toY = toY.map { min(Self.maxNormalizedCoordinate, max(0, $0)) }
        self.text = text.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) }
    }

    /// Unified normalized `0..1000 × 0..1000` bounding-box resolver for `.box` and `.circle` annotations:
    /// - When `width == nil && height == nil` (point-centered marker `{"kind":"circle","x":cx,"y":cy}`), centers a `defaultPointSize × defaultPointSize`
    ///   square around `(x, y)` clamped inside `0..1000`.
    /// - When `width` or `height` is provided (`{"kind":"circle"|"box","x":left,"y":top,"width":w,"height":h}`), treats `(x, y)` uniformly as
    ///   the top-left `0..1000` bounding-box corner and preserves full rectangular `(width, height)` so `.circle` circumscribes rectangular
    ///   PDF diagrams, charts, formulas, and UI regions with a fitted ellipse rather than centering on the top-left corner.
    public func resolvedNormalizedRect(defaultPointSize: Int = 76) -> NormalizedRect {
        let maxC = Self.maxNormalizedCoordinate
        if width == nil && height == nil {
            let side = min(maxC, max(16, defaultPointSize))
            let x0 = min(maxC - side, max(0, x - side / 2))
            let y0 = min(maxC - side, max(0, y - side / 2))
            return NormalizedRect(x: x0, y: y0, width: side, height: side)
        }
        let rawW = width ?? height ?? defaultPointSize
        let rawH = height ?? width ?? defaultPointSize
        let w = max(8, min(maxC, rawW))
        let h = max(8, min(maxC, rawH))
        let clampedX = min(maxC - w, max(0, x))
        let clampedY = min(maxC - h, max(0, y))
        return NormalizedRect(x: clampedX, y: clampedY, width: w, height: h)
    }
}

/// Universal desktop control primitives. Zero synthetic case-specific hacks.
public enum AgentStep: Codable, Equatable, Sendable {
    case click(ref: String?, x: Int?, y: Int?, button: MouseButton, count: Int, modifiers: [KeyModifier])
    case move(ref: String?, x: Int?, y: Int?)
    case drag(fromX: Int, fromY: Int, toX: Int, toY: Int)
    case scroll(ref: String?, x: Int?, y: Int?, deltaX: Int, deltaY: Int)
    case type(text: String, ref: String?, x: Int?, y: Int?, clearFirst: Bool, submit: Bool)
    case hotkey(key: String, modifiers: [KeyModifier])
    case invokeMenu(path: String)
    case openApp(name: String)
    case openURL(url: String)
    case wait(milliseconds: Int)
    case zoom(roi: NormalizedRect)
    case observe(
        roi: NormalizedRect?,
        anchors: [TrackedAnchorSeed],
        minObserveMs: Int,
        settleMs: Int,
        maxWaitMs: Int
    )
    case readFile(path: String, startLine: Int?, endLine: Int?)
    case writeFile(path: String, content: String, overwrite: Bool)
    case editFile(path: String, target: String, replacement: String)
    case runCommand(command: String, cwd: String?, timeoutMs: Int)

    /// Strict separation between side-effect-free perception/timing tools and OS-mutating actions:
    /// Read-only tools (`zoom`, `observe`, `wait`, `read_file`) MUST NEVER run pixel-diff dead-action checks,
    /// receive `[未引起界面响应]` stamps, or enter `forbiddenDeadActions`.
    public var isReadOnlyObservationTool: Bool {
        switch self {
        case .zoom, .observe, .wait, .readFile:
            return true
        case .click, .move, .drag, .scroll, .type, .hotkey, .invokeMenu, .openApp, .openURL, .writeFile, .editFile, .runCommand:
            return false
        }
    }

    /// Controlled local workspace tools whose outcome comes from exit codes / byte counts / file slices, not screen pixels.
    public var isWorkspaceTool: Bool {
        switch self {
        case .readFile, .writeFile, .editFile, .runCommand:
            return true
        default:
            return false
        }
    }

    /// Immutable semantic execution receipt resolved at action time against the snapshot that supplied `#ref`.
    /// Eliminates ephemeral `#ID` renumbering drift (e.g. `#57` shifting across `"Play"` -> `"Wheel of Fortune"` -> `"Round 1"`).
    public func resolvedSemanticSummary(in context: UIContextSnapshot?) -> String {
        func describeTarget(ref: String?, x: Int?, y: Int?) -> String {
            if let ref, let el = context?.element(forRef: ref) {
                let cleanLabel = el.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let shownLabel = cleanLabel.isEmpty ? "" : " \"\(String(cleanLabel.prefix(28)))\""
                return "[\(el.role)]\(shownLabel) @(\(el.activationPoint.x),\(el.activationPoint.y))"
            }
            if let x, let y {
                return "(\(x), \(y))"
            }
            if let ref {
                return "#\(ref)"
            }
            return "当前焦点"
        }

        switch self {
        case .click(let ref, let x, let y, let button, let count, let mods):
            let clickName = button == .right ? "右键点击" : (count >= 2 ? "双击" : "点击")
            let modPrefix = mods.isEmpty ? "" : mods.map(\.rawValue).joined(separator: "+") + "+"
            return "\(modPrefix)\(clickName) \(describeTarget(ref: ref, x: x, y: y))"
        case .move(let ref, let x, let y):
            return "移动指针至 \(describeTarget(ref: ref, x: x, y: y))"
        case .scroll(let ref, let x, let y, let dx, let dy):
            let dominant = max(abs(dy), abs(dx))
            let dir = abs(dy) >= abs(dx) ? (dy >= 0 ? "向下" : "向上") : (dx >= 0 ? "向右" : "向左")
            let target = (ref != nil || (x != nil && y != nil)) ? describeTarget(ref: ref, x: x, y: y) : "当前区域"
            return "\(dir)滚动 \(target) (\(dominant)px)"
        case .type(let text, let ref, let x, let y, _, let submit):
            let preview = text.count > 24 ? String(text.prefix(24)) + "…" : text
            let target = (ref != nil || (x != nil && y != nil)) ? " 到 \(describeTarget(ref: ref, x: x, y: y))" : ""
            return "输入「\(preview)」\(target)" + (submit ? " 并回车" : "")
        case .drag, .hotkey, .invokeMenu, .openApp, .openURL, .wait, .zoom, .observe, .readFile, .writeFile, .editFile, .runCommand:
            return summary
        }
    }

    /// Decision #2 Co-Speech Safety Boundary:
    /// Only reversible, non-mutating navigation/positioning primitives may execute mid-utterance before final endpoint confirmation;
    /// clicks, text entry, hotkeys, menu commands, drags, and multi-second observation windows ALWAYS wait behind the final Commit Barrier.
    public var isSafeCoSpeechPrefixStep: Bool {
        switch self {
        case .openApp, .openURL, .scroll, .move:
            return true
        case .click, .drag, .type, .hotkey, .invokeMenu, .wait, .zoom, .observe, .readFile, .writeFile, .editFile, .runCommand:
            return false
        }
    }

    /// Target-resolved semantic signature for loop/oscillation breaking:
    /// Normalizes volatile `#ref` badge shifts and minor coordinate jitter (such as when creating items shifts row `#ID`s)
    /// while preserving target role/label identity and action payload.
    public func semanticLoopSignature(in context: UIContextSnapshot?) -> String {
        switch self {
        case .click(let ref, let x, let y, let button, let count, let mods):
            let modTag = mods.map(\.rawValue).sorted().joined(separator: "+")
            if let ref, let el = context?.element(forRef: ref) {
                let labelKey = el.label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if !labelKey.isEmpty {
                    return "click:\(el.role):\(labelKey.prefix(32)):\(button.rawValue):\(count):\(modTag)"
                }
                return "click:\(el.role):cell(\(el.activationPoint.x / 60),\(el.activationPoint.y / 60)):\(button.rawValue):\(count):\(modTag)"
            }
            if let x, let y {
                // Icon-scale ~1.4% spatial cell (`14` normalized units ≈ 26px on 1080p) blocks dead-spot repeats
                // without falsely aborting 30–80px directional coordinate adjustments on adjacent unmarked icons!
                return "click:xy(\(x / 14),\(y / 14)):\(button.rawValue):\(count):\(modTag)"
            }
            return "click:ref(\(ref ?? "?")):\(button.rawValue):\(count):\(modTag)"

        case .move(let ref, let x, let y):
            if let ref, let el = context?.element(forRef: ref), !el.label.isEmpty {
                return "move:\(el.role):\(el.label.lowercased().prefix(24))"
            }
            return "move:\((x ?? 0) / 80):\((y ?? 0) / 80)"

        case .drag(let fx, let fy, let tx, let ty):
            // Include quantized start & end regions (40 normalized units) so dragging distinct items/cards
            // across different rows or columns never collides with a prior drag of the same relative delta.
            return "drag:(\(fx / 40),\(fy / 40))->(\(tx / 40),\(ty / 40))"

        case .scroll(_, _, _, let dx, let dy):
            let dir = abs(dy) >= abs(dx) ? (dy >= 0 ? "down" : "up") : (dx >= 0 ? "right" : "left")
            return "scroll:\(dir)"

        case .type(let text, _, _, _, let clearFirst, let submit):
            let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return "type:\(normalizedText.prefix(40)):clear=\(clearFirst):submit=\(submit)"

        case .hotkey(let key, let modifiers):
            let modTag = modifiers.map(\.rawValue).sorted().joined(separator: "+")
            return "hotkey:\(modTag):\(key.lowercased())"

        case .invokeMenu(let path):
            return "invoke_menu:\(path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"

        case .openApp(let name):
            return "open_app:\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"

        case .openURL(let url):
            return "open_url:\(url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"

        case .wait:
            return "wait"

        case .zoom(let r):
            return "zoom:\(r.x / 40):\(r.y / 40):\(r.width / 40):\(r.height / 40)"

        case .observe(let roi, _, _, _, _):
            if let r = roi {
                return "observe:\(r.x / 50):\(r.y / 50):\(r.width / 50):\(r.height / 50)"
            }
            return "observe:window"

        case .readFile(let path, let startLine, let endLine):
            return "read_file:\(path.lowercased()):\(startLine ?? 0):\(endLine ?? 0)"

        case .writeFile(let path, let content, _):
            return "write_file:\(path.lowercased()):\(Self.stableFNV1aHex(content))"

        case .editFile(let path, let target, let replacement):
            return "edit_file:\(path.lowercased()):\(Self.stableFNV1aHex(target + "=>" + replacement))"

        case .runCommand(let command, let cwd, _):
            // Normalize counter digits inside identifier-numbered filenames (e.g. probe8.py vs probe9.py)
            // without collapsing distinct numeric arguments like line ranges (`sed -n '1,100p'`) or tuning constants.
            let normalizedCmd = command
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(
                    of: #"([A-Za-z_][A-Za-z0-9_-]*?)\d+(\.[A-Za-z0-9]+)"#,
                    with: "$1#$2",
                    options: .regularExpression
                )
            return "run_command:\((cwd ?? "").lowercased()):\(Self.stableFNV1aHex(normalizedCmd))"
        }
    }

    private static func stableFNV1aHex(_ string: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    public var summary: String {
        switch self {
        case .click(let ref, let x, let y, let button, let count, let mods):
            let target = ref.map { "#\($0)" } ?? "(\(x ?? 0), \(y ?? 0))"
            let clickName = button == .right ? "右键点击" : (count >= 2 ? "双击" : "点击")
            let modPrefix = mods.isEmpty ? "" : mods.map(\.rawValue).joined(separator: "+") + "+"
            return "\(modPrefix)\(clickName) \(target)"
        case .move(let ref, let x, let y):
            let target = ref.map { "#\($0)" } ?? "(\(x ?? 0), \(y ?? 0))"
            return "移动指针至 \(target)"
        case .drag(let fx, let fy, let tx, let ty):
            return "拖拽 (\(fx),\(fy)) → (\(tx),\(ty))"
        case .scroll(let ref, let x, let y, let dx, let dy):
            let target = ref.map { "#\($0)" } ?? (x != nil && y != nil ? "(\(x!), \(y!))" : "当前区域")
            let dominant = max(abs(dy), abs(dx))
            let dir = abs(dy) >= abs(dx) ? (dy >= 0 ? "向下" : "向上") : (dx >= 0 ? "向右" : "向左")
            return "\(dir)滚动 \(target) (\(dominant)px)"
        case .type(let text, let ref, let x, let y, _, let submit):
            let preview = text.count > 24 ? String(text.prefix(24)) + "…" : text
            let target = ref.map { " #\($0)" } ?? (x != nil && y != nil ? " (\(x!),\(y!))" : "")
            return "输入「\(preview)」\(target)" + (submit ? " 并回车" : "")
        case .hotkey(let key, let modifiers):
            if modifiers.isEmpty {
                return "按键 \(key)"
            }
            return "快捷键 \(modifiers.map(\.rawValue).joined(separator: "+"))+\(key)"
        case .invokeMenu(let path):
            return "菜单「\(path)」"
        case .openApp(let name):
            return "打开应用「\(name)」"
        case .openURL(let url):
            return "打开链接 \(url.prefix(48))"
        case .wait(let ms):
            return "等待界面响应 (\(ms)ms)"
        case .zoom(let r):
            return "局部高清放大定位 (\(r.x),\(r.y) \(r.width)×\(r.height))"
        case .observe(_, let anchors, _, _, let maxWaitMs):
            let anchorTag = anchors.isEmpty ? "自动时空追踪" : "追踪 \(anchors.map(\.id).joined(separator: "/"))"
            return "持续盯屏观测 (\(anchorTag), 最长 \(maxWaitMs / 1000)s)"
        case .readFile(let path, let startLine, let endLine):
            let name = URL(fileURLWithPath: path).lastPathComponent
            if let s = startLine, let e = endLine {
                return "读取文件 \(name) (\(s)–\(e)行)"
            } else if let s = startLine {
                return "读取文件 \(name) (自第\(s)行)"
            }
            return "读取文件 \(name)"
        case .writeFile(let path, let content, _):
            return "写入文件 \(URL(fileURLWithPath: path).lastPathComponent) (\(content.utf8.count)B)"
        case .editFile(let path, _, _):
            return "编辑文件 \(URL(fileURLWithPath: path).lastPathComponent)"
        case .runCommand(let command, _, _):
            return "运行命令：\(command.prefix(64))"
        }
    }

    /// Natural-language action label for user-facing HUD display (never exposes raw pixel coordinates or internal `#ID`s).
    public func humanDisplaySummary(in context: UIContextSnapshot?) -> String {
        func friendlyLabel(for ref: String?) -> String? {
            guard let ref, let el = context?.element(forRef: ref) else { return nil }
            let clean = el.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : String(clean.prefix(22))
        }
        switch self {
        case .click(let ref, _, _, let button, let count, _):
            let verb = button == .right ? "右键点击" : (count >= 2 ? "双击" : "点击")
            if let label = friendlyLabel(for: ref) {
                return "\(verb)「\(label)」"
            }
            return "\(verb)页面元素"
        case .move(let ref, _, _):
            if let label = friendlyLabel(for: ref) {
                return "移至「\(label)」"
            }
            return "移动指针"
        case .drag:
            return "拖拽页面元素"
        case .scroll(_, _, _, let dx, let dy):
            let dir = abs(dy) >= abs(dx) ? (dy >= 0 ? "向下" : "向上") : (dx >= 0 ? "向右" : "向左")
            return "\(dir)滚动页面"
        case .type(let text, let ref, _, _, _, let submit):
            let preview = text.count > 20 ? String(text.prefix(20)) + "…" : text
            let suffix = submit ? "并回车" : ""
            if let label = friendlyLabel(for: ref) {
                return "在「\(label)」输入「\(preview)」\(suffix)"
            }
            return "输入「\(preview)」\(suffix)"
        case .hotkey(let key, let modifiers):
            if modifiers.isEmpty { return "按下 \(key)" }
            return "快捷键 \(modifiers.map(\.rawValue).joined(separator: "+"))+\(key)"
        case .invokeMenu(let path):
            return "选择菜单「\(path)」"
        case .openApp(let name):
            return "打开「\(name)」"
        case .openURL:
            return "打开网页"
        case .wait:
            return "等待界面更新"
        case .zoom:
            return "放大查看局部细节"
        case .observe:
            return "观察屏幕动态"
        case .readFile(let path, _, _):
            return "读取「\(URL(fileURLWithPath: path).lastPathComponent)」"
        case .writeFile(let path, _, _):
            return "写入「\(URL(fileURLWithPath: path).lastPathComponent)」"
        case .editFile(let path, _, _):
            return "编辑「\(URL(fileURLWithPath: path).lastPathComponent)」"
        case .runCommand:
            return "执行命令"
        }
    }
}

public enum PlanStatus: String, Codable, Equatable, Sendable {
    case acting
    case waiting
    case completed
    case needsUser = "needs_user"
}

public struct AgentTurnPlan: Codable, Equatable, Sendable {
    public static let maxStepsPerTurn = 4

    public let narration: String
    public let status: PlanStatus
    public let annotations: [OverlayAnnotation]
    public let steps: [AgentStep]
    /// Optional explicit toggle for event-driven background `continuousWatch` auto-tracking.
    public let watch: Bool?
    /// Optional defect report emitted by `request_repair` during the read-only verification phase.
    public let repairDefects: String?

    public init(
        narration: String,
        status: PlanStatus,
        annotations: [OverlayAnnotation] = [],
        steps: [AgentStep] = [],
        watch: Bool? = nil,
        repairDefects: String? = nil
    ) {
        self.narration = String(narration.trimmingCharacters(in: .whitespacesAndNewlines).prefix(800))
        self.status = status
        self.annotations = Array(annotations.prefix(8))
        self.steps = Array(steps.prefix(Self.maxStepsPerTurn))
        self.watch = watch
        self.repairDefects = repairDefects.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000)) }
    }

    public static func stripCodeFences(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```") {
            if let firstNewline = trimmed.firstIndex(of: "\n") {
                trimmed = String(trimmed[trimmed.index(after: firstNewline)...])
            }
            if let closingFence = trimmed.range(of: "```", options: .backwards) {
                trimmed = String(trimmed[..<closingFence.lowerBound])
            }
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    /// Extracts the first balanced JSON object `{...}` (respecting quoted strings and escapes),
    /// recovering cleanly when a streaming model repeats the same single-line JSON object twice.
    public static func extractFirstJSONObject(from text: String) -> String {
        StreamingJSON.firstCompleteObject(in: text)
    }

    public static func parse(_ raw: String) throws -> AgentTurnPlan {
        let cleaned = extractFirstJSONObject(from: stripCodeFences(raw))
        guard cleaned.utf8.count <= 32_768 else {
            throw SlimSkydiveError("模型返回的响应过大，已拒绝执行。")
        }

        struct WireAnnotation: Decodable {
            let kind: String
            let x: Int
            let y: Int
            let width: Int?
            let height: Int?
            let toX: Int?
            let toY: Int?
            let text: String?
        }

        struct WireROI: Decodable {
            let x: Int
            let y: Int
            let width: Int
            let height: Int
        }

        struct WireAnchor: Decodable {
            let id: String?
            let x: Int
            let y: Int
            let width: Int?
            let height: Int?
        }

        struct WireStep: Decodable {
            let action: String
            let ref: String?
            let x: Int?
            let y: Int?
            let toX: Int?
            let toY: Int?
            let direction: String?
            let deltaX: Int?
            let deltaY: Int?
            let button: String?
            let count: Int?
            let modifiers: [String]?
            let text: String?
            let key: String?
            let clearFirst: Bool?
            let submit: Bool?
            let waitMs: Int?
            let minObserveMs: Int?
            let settleMs: Int?
            let maxWaitMs: Int?
            let roi: WireROI?
            let anchors: [WireAnchor]?
        }

        struct WirePlan: Decodable {
            let narration: String
            let status: String
            let annotations: [WireAnnotation]?
            let steps: [WireStep]?
            let watch: Bool?
        }

        guard let data = cleaned.data(using: .utf8) else {
            throw SlimSkydiveError("模型未返回有效的动作 JSON。")
        }
        if let rawObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            rawObj["tool_calls"] != nil
        {
            throw SlimSkydiveError("模型返回了非协议 tool_calls 文本对象，而非标准动作 JSON。")
        }
        guard let wire = try? JSONDecoder().decode(WirePlan.self, from: data),
            let status = PlanStatus(rawValue: wire.status)
        else {
            throw SlimSkydiveError("模型未返回有效的动作 JSON。")
        }

        let maxCoord = OverlayAnnotation.maxNormalizedCoordinate
        let annotations: [OverlayAnnotation] = try (wire.annotations ?? []).prefix(8).map { a in
            guard let kind = AnnotationKind(rawValue: a.kind),
                (0...maxCoord).contains(a.x), (0...maxCoord).contains(a.y)
            else {
                throw SlimSkydiveError("模型标注归一化坐标越界 (需在 0..1000)。")
            }
            if let tx = a.toX, !(0...maxCoord).contains(tx) { throw SlimSkydiveError("模型箭头终点越界 (需在 0..1000)。") }
            if let ty = a.toY, !(0...maxCoord).contains(ty) { throw SlimSkydiveError("模型箭头终点越界 (需在 0..1000)。") }
            return OverlayAnnotation(
                kind: kind, x: a.x, y: a.y, width: a.width, height: a.height,
                toX: a.toX, toY: a.toY, text: a.text
            )
        }

        let rawSteps = wire.steps ?? []
        guard rawSteps.count <= maxStepsPerTurn else {
            throw SlimSkydiveError("单轮动作步数超出安全上限 (\(maxStepsPerTurn))。")
        }

        func parseModifiers(_ list: [String]?) throws -> [KeyModifier] {
            try (list ?? []).map { item in
                switch item.lowercased() {
                case "cmd", "command", "meta": return .command
                case "shift": return .shift
                case "alt", "opt", "option": return .option
                case "ctrl", "control": return .control
                default: throw SlimSkydiveError("未知修饰键：\(item)")
                }
            }
        }

        func validateTarget(ref: String?, x: Int?, y: Int?, allowEmpty: Bool = false) throws -> (String?, Int?, Int?) {
            let cleanRef = ref.map(UIElementSnapshot.normalizeRef).flatMap { $0.isEmpty ? nil : $0 }
            if let x, let y {
                guard (0...maxCoord).contains(x), (0...maxCoord).contains(y) else {
                    throw SlimSkydiveError("目标归一化坐标越界 (需在 0..1000)。")
                }
                return (cleanRef, x, y)
            }
            guard x == nil && y == nil else {
                throw SlimSkydiveError("目标坐标 x 与 y 必须同时提供。")
            }
            if cleanRef != nil || allowEmpty {
                return (cleanRef, nil, nil)
            }
            throw SlimSkydiveError("动作缺少目标 #ref 编号或 (x, y) 归一化坐标。")
        }

        let steps: [AgentStep] = try rawSteps.map { s in
            switch s.action {
            case "click":
                let (ref, x, y) = try validateTarget(ref: s.ref, x: s.x, y: s.y)
                let btn = try s.button.map { raw -> MouseButton in
                    guard let b = MouseButton(rawValue: raw.lowercased()) else {
                        throw SlimSkydiveError("未知鼠标按键：\(raw)")
                    }
                    return b
                } ?? .left
                let count = min(3, max(1, s.count ?? 1))
                let mods = try parseModifiers(s.modifiers)
                return .click(ref: ref, x: x, y: y, button: btn, count: count, modifiers: mods)

            case "move", "hover":
                let (ref, x, y) = try validateTarget(ref: s.ref, x: s.x, y: s.y)
                return .move(ref: ref, x: x, y: y)

            case "drag":
                guard let fx = s.x, let fy = s.y, let tx = s.toX, let ty = s.toY,
                    (0...maxCoord).contains(fx), (0...maxCoord).contains(fy),
                    (0...maxCoord).contains(tx), (0...maxCoord).contains(ty)
                else {
                    throw SlimSkydiveError("拖拽必须提供有效的起点与终点 0..1000 归一化坐标。")
                }
                return .drag(fromX: fx, fromY: fy, toX: tx, toY: ty)

            case "scroll":
                let (ref, x, y) = try validateTarget(ref: s.ref, x: s.x, y: s.y, allowEmpty: true)
                var dx = min(2400, max(-2400, s.deltaX ?? 0))
                var dy = min(2400, max(-2400, s.deltaY ?? 0))
                if let rawDir = s.direction?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawDir.isEmpty {
                    let magY = min(2400, max(80, abs(s.deltaY ?? 260)))
                    let magX = min(2400, max(80, abs(s.deltaX ?? s.deltaY ?? 240)))
                    switch rawDir {
                    case "down":
                        dy = magY
                    case "up":
                        dy = -magY
                    case "right":
                        dx = magX
                    case "left":
                        dx = -magX
                    default:
                        throw SlimSkydiveError("未知滚动方向：\(rawDir)（支持 down/up/left/right）。")
                    }
                } else if dx == 0 && dy == 0 {
                    dy = 260
                }
                guard dx != 0 || dy != 0 else { throw SlimSkydiveError("滚动偏移量不能为 0。") }
                return .scroll(ref: ref, x: x, y: y, deltaX: dx, deltaY: dy)

            case "type":
                guard let text = s.text, !text.isEmpty, text.count <= 2000 else {
                    throw SlimSkydiveError("输入文本为空或过长。")
                }
                let (cleanRef, tx, ty) = try validateTarget(ref: s.ref, x: s.x, y: s.y, allowEmpty: true)
                return .type(
                    text: text,
                    ref: cleanRef,
                    x: tx,
                    y: ty,
                    clearFirst: s.clearFirst ?? false,
                    submit: s.submit ?? false
                )

            case "hotkey", "key":
                guard let key = s.key?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !key.isEmpty, key.count <= 32
                else {
                    throw SlimSkydiveError("按键名称无效。")
                }
                let mods = try parseModifiers(s.modifiers)
                return .hotkey(key: key, modifiers: mods)

            case "invoke_menu", "menu":
                guard let rawPath = s.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !rawPath.isEmpty, rawPath.count <= 140,
                    rawPath.rangeOfCharacter(from: .controlCharacters) == nil,
                    (rawPath.contains(">") || rawPath.contains("/") || rawPath.contains("→") || rawPath.contains("›"))
                else {
                    throw SlimSkydiveError("invoke_menu 需在 text 中提供「一级菜单 > 菜单项」路径（如：文件 > 打开文件夹…）。")
                }
                return .invokeMenu(path: rawPath)

            case "open_app":
                guard let name = s.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !name.isEmpty, name.count <= 120,
                    !name.contains(".."),
                    name.rangeOfCharacter(from: .controlCharacters) == nil
                else {
                    throw SlimSkydiveError("应用名称无效。")
                }
                return .openApp(name: name)

            case "open_url":
                guard let rawURL = s.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                    let url = URL(string: rawURL),
                    let scheme = url.scheme?.lowercased(),
                    ["http", "https"].contains(scheme)
                else {
                    throw SlimSkydiveError("仅允许打开 http/https 链接。")
                }
                return .openURL(url: url.absoluteString)

            case "wait":
                let ms = min(5000, max(150, s.waitMs ?? 800))
                return .wait(milliseconds: ms)

            case "zoom":
                let zr: NormalizedRect
                if let r = s.roi {
                    guard (0...maxCoord).contains(r.x), (0...maxCoord).contains(r.y),
                        r.width >= 40, r.height >= 40,
                        r.x + r.width <= maxCoord + 20, r.y + r.height <= maxCoord + 20
                    else {
                        throw SlimSkydiveError("zoom 的 roi 归一化区域无效 (需在 0..1000)。")
                    }
                    zr = NormalizedRect(
                        x: r.x,
                        y: r.y,
                        width: min(maxCoord - r.x, r.width),
                        height: min(maxCoord - r.y, r.height)
                    )
                } else if let cx = s.x, let cy = s.y, (0...maxCoord).contains(cx), (0...maxCoord).contains(cy) {
                    let zw = 260
                    let zh = 200
                    let zx = min(maxCoord - zw, max(0, cx - zw / 2))
                    let zy = min(maxCoord - zh, max(0, cy - zh / 2))
                    zr = NormalizedRect(x: zx, y: zy, width: zw, height: zh)
                } else {
                    throw SlimSkydiveError("zoom 需要提供 roi 或中心点 (x, y) 归一化坐标。")
                }
                return .zoom(roi: zr)

            case "observe", "watch":
                let parsedROI: NormalizedRect?
                if let r = s.roi {
                    guard (0...maxCoord).contains(r.x), (0...maxCoord).contains(r.y),
                        r.width >= 40, r.height >= 40,
                        r.x + r.width <= maxCoord + 20, r.y + r.height <= maxCoord + 20
                    else {
                        throw SlimSkydiveError("observe 的 roi 归一化区域无效 (需在 0..1000)。")
                    }
                    parsedROI = NormalizedRect(
                        x: r.x,
                        y: r.y,
                        width: min(maxCoord - r.x, r.width),
                        height: min(maxCoord - r.y, r.height)
                    )
                } else if let fx = s.x, let fy = s.y, let tx = s.toX, let ty = s.toY,
                    (0...maxCoord).contains(fx), (0...maxCoord).contains(fy),
                    tx > fx + 40, ty > fy + 40
                {
                    parsedROI = NormalizedRect(x: fx, y: fy, width: min(maxCoord - fx, tx - fx), height: min(maxCoord - fy, ty - fy))
                } else {
                    parsedROI = nil
                }
                let parsedAnchors: [TrackedAnchorSeed] = try (s.anchors ?? []).prefix(6).enumerated().map { idx, a in
                    guard (0...maxCoord).contains(a.x), (0...maxCoord).contains(a.y) else {
                        throw SlimSkydiveError("observe 的追踪锚点坐标越界 (需在 0..1000)。")
                    }
                    let fallbackID = "T\(idx + 1)"
                    return TrackedAnchorSeed(id: a.id ?? fallbackID, x: a.x, y: a.y, width: a.width, height: a.height)
                }
                let minObs = min(18_000, max(300, s.minObserveMs ?? 4_200))
                let settle = min(4_000, max(250, s.settleMs ?? 1_050))
                let maxWait = min(25_000, max(minObs + settle, s.maxWaitMs ?? s.waitMs ?? 18_000))
                return .observe(
                    roi: parsedROI,
                    anchors: parsedAnchors,
                    minObserveMs: minObs,
                    settleMs: settle,
                    maxWaitMs: maxWait
                )

            default:
                throw SlimSkydiveError("不支持的动作类型：\(s.action)")
            }
        }

        let narration = wire.narration.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !narration.isEmpty || !steps.isEmpty || !annotations.isEmpty else {
            throw SlimSkydiveError("模型返回了空计划。")
        }
        if status == .acting && steps.isEmpty && annotations.isEmpty {
            throw SlimSkydiveError("模型返回 status=acting 但未提供任何动作或标注。")
        }

        return AgentTurnPlan(
            narration: narration.isEmpty ? "正在执行…" : narration,
            status: status,
            annotations: annotations,
            steps: steps,
            watch: wire.watch
        )
    }

    public static func extractFirstStreamingStep(from partialJSON: String) -> AgentStep? {
        let cleaned = stripCodeFences(partialJSON)
        guard let firstStepSlice = StreamingJSON.firstObjectInArray(forKey: "steps", from: cleaned) else { return nil }
        let syntheticPlan = #"{"narration":"pre","status":"acting","annotations":[],"steps":["# + firstStepSlice + "]}"
        return (try? parse(syntheticPlan))?.steps.first
    }

    /// Strict JSON Schema compatible with OpenAI Structured Outputs and Codex `outputSchema` (Action-First key order: `steps` -> `status` -> `narration` -> `annotations`).
    public static var jsonSchemaString: String {
        """
        {
          "type": "object",
          "additionalProperties": false,
          "required": ["steps", "status", "narration", "annotations", "watch"],
          "properties": {
            "steps": {
              "type": "array",
              "items": {
                "type": "object",
                "additionalProperties": false,
                "required": [
                  "action", "ref", "x", "y", "toX", "toY", "direction", "deltaX", "deltaY",
                  "button", "count", "modifiers", "text", "key", "clearFirst", "submit", "waitMs",
                  "minObserveMs", "settleMs", "maxWaitMs", "roi", "anchors"
                ],
                "properties": {
                  "action": {
                    "type": "string",
                    "enum": ["click", "move", "drag", "scroll", "type", "hotkey", "invoke_menu", "open_app", "open_url", "wait", "zoom", "observe"]
                  },
                  "ref": { "type": ["string", "null"] },
                  "x": { "type": ["integer", "null"] },
                  "y": { "type": ["integer", "null"] },
                  "toX": { "type": ["integer", "null"] },
                  "toY": { "type": ["integer", "null"] },
                  "direction": { "type": ["string", "null"], "enum": ["down", "up", "left", "right", null] },
                  "deltaX": { "type": ["integer", "null"] },
                  "deltaY": { "type": ["integer", "null"] },
                  "button": { "type": ["string", "null"], "enum": ["left", "right", "middle", null] },
                  "count": { "type": ["integer", "null"] },
                  "modifiers": {
                    "type": ["array", "null"],
                    "items": { "type": "string", "enum": ["command", "shift", "option", "control"] }
                  },
                  "text": { "type": ["string", "null"] },
                  "key": { "type": ["string", "null"] },
                  "clearFirst": { "type": ["boolean", "null"] },
                  "submit": { "type": ["boolean", "null"] },
                  "waitMs": { "type": ["integer", "null"] },
                  "minObserveMs": { "type": ["integer", "null"] },
                  "settleMs": { "type": ["integer", "null"] },
                  "maxWaitMs": { "type": ["integer", "null"] },
                  "roi": {
                    "type": ["object", "null"],
                    "additionalProperties": false,
                    "required": ["x", "y", "width", "height"],
                    "properties": {
                      "x": { "type": "integer" },
                      "y": { "type": "integer" },
                      "width": { "type": "integer" },
                      "height": { "type": "integer" }
                    }
                  },
                  "anchors": {
                    "type": ["array", "null"],
                    "items": {
                      "type": "object",
                      "additionalProperties": false,
                      "required": ["id", "x", "y", "width", "height"],
                      "properties": {
                        "id": { "type": ["string", "null"] },
                        "x": { "type": "integer" },
                        "y": { "type": "integer" },
                        "width": { "type": ["integer", "null"] },
                        "height": { "type": ["integer", "null"] }
                      }
                    }
                  }
                }
              }
            },
            "status": { "type": "string", "enum": ["acting", "waiting", "completed", "needs_user"] },
            "narration": { "type": "string" },
            "watch": { "type": ["boolean", "null"] },
            "annotations": {
              "type": "array",
              "items": {
                "type": "object",
                "additionalProperties": false,
                "required": ["kind", "x", "y", "width", "height", "toX", "toY", "text"],
                "properties": {
                  "kind": { "type": "string", "enum": ["box", "circle", "arrow", "label"] },
                  "x": { "type": "integer" },
                  "y": { "type": "integer" },
                  "width": { "type": ["integer", "null"] },
                  "height": { "type": ["integer", "null"] },
                  "toX": { "type": ["integer", "null"] },
                  "toY": { "type": ["integer", "null"] },
                  "text": { "type": ["string", "null"] }
                }
              }
            }
          }
        }
        """
    }
}
