import Foundation

/// Single-source Native Tool Calling registry for SlimSkydive.
/// Defines every executable desktop, local-workspace, observation, and control tool once,
/// generating both provider `tools` JSON Schemas and typed `AgentTurnPlan` conversion.
public enum ToolRegistry {
    public struct RawToolCall: Equatable, Sendable {
        public let id: String
        public let name: String
        public let argumentsJSON: String

        public init(id: String, name: String, argumentsJSON: String) {
            self.id = id
            self.name = name
            self.argumentsJSON = argumentsJSON
        }
    }

    /// Incremental assembler for OpenAI-compatible SSE `delta.tool_calls` chunks keyed by `index`.
    public struct StreamingToolCallAssembler: Sendable {
        private struct Buffer {
            var id: String = ""
            var name: String = ""
            var args: String = ""
        }

        private var buffers: [Int: Buffer] = [:]

        public init() {}

        public var hasAnyCall: Bool {
            !buffers.isEmpty
        }

        public mutating func feed(index: Int, id: String?, name: String?, argumentsChunk: String?) {
            var buf = buffers[index] ?? Buffer()
            if let id, !id.isEmpty { buf.id = id }
            if let name, !name.isEmpty { buf.name += name }
            if let argumentsChunk, !argumentsChunk.isEmpty { buf.args += argumentsChunk }
            buffers[index] = buf
        }

        public func assembledCalls() -> [RawToolCall] {
            buffers.keys.sorted().compactMap { idx in
                guard let b = buffers[idx], !b.name.isEmpty else { return nil }
                return RawToolCall(
                    id: b.id.isEmpty ? "call_\(idx)" : b.id,
                    name: b.name,
                    argumentsJSON: b.args.isEmpty ? "{}" : b.args
                )
            }
        }
    }

    /// Compact OpenAI-compatible `tools` definitions generated strictly from one typed catalog.
    /// Every direct desktop action tool requires explicit `status` (`"completed"` | `"acting"`) so 1-turn actions
    /// stop immediately in a single round-trip while genuine multi-stage goals continue cleanly.
    public static func openAIToolsJSONObjects(
        includeWorkspaceTools: Bool = true,
        toolSurface: ToolSurface = .full
    ) -> [[String: Any]] {
        func fn(
            name: String,
            description: String,
            properties: [String: Any],
            required: [String]
        ) -> [String: Any] {
            [
                "type": "function",
                "function": [
                    "name": name,
                    "description": description,
                    "parameters": [
                        "type": "object",
                        "properties": properties,
                        "required": required,
                        "additionalProperties": false,
                    ],
                ],
            ]
        }

        let statusSchema: [String: Any] = [
            "type": "string",
            "enum": ["completed", "acting"],
            "description": "Use 'completed' ONLY when this call finishes the ENTIRE user request; use 'acting' whenever more steps, execution, or verification remain (NEVER 'completed' when clicking Cancel or abandoning an unfinished workflow).",
        ]
        switch toolSurface {
        case .guiOnly:
            return openAIToolsJSONObjects(includeWorkspaceTools: false, toolSurface: .full)
        case .verdictOnly:
            return [
                fn(
                    name: "request_repair",
                    description: "Return concrete defects (errors, warnings, missing requirements, or clear visual/framing problems) so a fresh Repair phase can fix them cleanly.",
                    properties: [
                        "defects": ["type": "string", "description": "Concise numbered list of concrete, actionable defects with file/line references when known."],
                    ],
                    required: ["defects"]
                ),
                fn(
                    name: "finish",
                    description: "Approve and close the task ONLY after confirming every requirement passes cleanly with zero errors/warnings and acceptable visual/output quality.",
                    properties: [
                        "summary": ["type": "string"],
                    ],
                    required: ["summary"]
                ),
            ]
        case .verification:
            return [
                fn(
                    name: "read_file",
                    description: "Read a UTF-8 text file with 1-indexed line numbers (bounded up to 650 lines / 36 KB per call).",
                    properties: [
                        "path": ["type": "string", "description": "Absolute path or ~/... path."],
                        "startLine": ["type": "integer", "minimum": 1],
                        "endLine": ["type": "integer", "minimum": 1],
                    ],
                    required: ["path"]
                ),
                fn(
                    name: "run_command",
                    description: "Run one read-only verification command (check files, exit codes, logs, errors, warnings). Do NOT edit files in this phase.",
                    properties: [
                        "command": ["type": "string"],
                        "cwd": ["type": "string"],
                        "timeoutMs": ["type": "integer", "minimum": 500, "maximum": 60000],
                    ],
                    required: ["command"]
                ),
                fn(
                    name: "request_repair",
                    description: "Return concrete defects (errors, warnings, missing requirements, or clear visual problems) so a fresh Repair phase can fix them cleanly.",
                    properties: [
                        "defects": ["type": "string", "description": "Concise numbered list of concrete, actionable defects with file/line references when known."],
                    ],
                    required: ["defects"]
                ),
                fn(
                    name: "finish",
                    description: "Approve and close the task ONLY after verifying every requirement passes cleanly with zero errors/warnings and acceptable visual/output quality.",
                    properties: [
                        "summary": ["type": "string"],
                    ],
                    required: ["summary"]
                ),
            ]
        case .full:
            break
        }

        var defs: [[String: Any]] = [
            fn(
                name: "click",
                description: "Click a UI element on the Primary Display. Prefer `ref` (#ID from UI ELEMENTS) over normalized `x,y` (0..1000).",
                properties: [
                    "ref": ["type": "string", "description": "Control #ID (without #)."],
                    "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "button": ["type": "string", "enum": ["left", "right", "middle"]],
                    "count": ["type": "integer", "minimum": 1, "maximum": 3],
                    "modifiers": ["type": "array", "items": ["type": "string"]],
                    "status": statusSchema,
                ],
                required: ["status"]
            ),
            fn(
                name: "type",
                description: includeWorkspaceTools
                    ? "Type text into a field (pass `ref` or `(x,y)` when not already focused; pass `clearFirst:true` to replace existing text/numbers and `submit:true` to press Enter atomically). For long source files, prefer `write_file`."
                    : "Type text into a field or modal input (pass `ref` or `(x,y)` when not already focused; pass `clearFirst:true` to replace existing text/numbers and `submit:true` to press Enter atomically in one step).",
                properties: [
                    "text": ["type": "string"],
                    "ref": ["type": "string"],
                    "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "clearFirst": ["type": "boolean"],
                    "submit": ["type": "boolean"],
                    "status": statusSchema,
                ],
                required: ["text", "status"]
            ),
            fn(
                name: "hotkey",
                description: "Press a keyboard key or shortcut (e.g. key='up'/'a'/'return', or key='s' with modifiers=['command']).",
                properties: [
                    "key": ["type": "string"],
                    "modifiers": ["type": "array", "items": ["type": "string"]],
                    "status": statusSchema,
                ],
                required: ["key", "status"]
            ),
            fn(
                name: "invoke_menu",
                description: "Invoke an exact menu path listed in `appMenus` (e.g. 'File > New File…').",
                properties: [
                    "path": ["type": "string"],
                    "status": statusSchema,
                ],
                required: ["path", "status"]
            ),
            fn(
                name: "scroll",
                description: "Scroll at a control `ref` or `(x,y)` coordinate in a clear direction.",
                properties: [
                    "direction": ["type": "string", "enum": ["down", "up", "left", "right"]],
                    "deltaY": ["type": "integer", "description": "Pixel distance (e.g. 130/260/560)."],
                    "ref": ["type": "string"],
                    "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "status": statusSchema,
                ],
                required: ["direction", "status"]
            ),
            fn(
                name: "drag",
                description: "Drag pointer from `(x,y)` to `(toX,toY)` in normalized 0..1000 coordinates.",
                properties: [
                    "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "toX": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "toY": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "status": statusSchema,
                ],
                required: ["x", "y", "toX", "toY", "status"]
            ),
            fn(
                name: "move",
                description: "Hover pointer over a control `ref` or `(x,y)` coordinate.",
                properties: [
                    "ref": ["type": "string"],
                    "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "status": statusSchema,
                ],
                required: ["status"]
            ),
            fn(
                name: "open_app",
                description: "Launch or activate any macOS application listed in `runningApps` or `installedApps` via LaunchServices.",
                properties: [
                    "name": ["type": "string"],
                    "status": statusSchema,
                ],
                required: ["name", "status"]
            ),
            fn(
                name: "open_url",
                description: "Open a web URL in the default browser.",
                properties: [
                    "url": ["type": "string"],
                    "status": statusSchema,
                ],
                required: ["url", "status"]
            ),
            fn(
                name: "wait",
                description: "Wait briefly for async UI/network rendering.",
                properties: [
                    "waitMs": ["type": "integer", "minimum": 100, "maximum": 5000],
                ],
                required: []
            ),
            fn(
                name: "zoom",
                description: "Capture a magnified ROI crop stamped with global 0..1000 ruler ticks before clicking a tiny/unlabelled target.",
                properties: [
                    "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "width": ["type": "integer", "minimum": 40, "maximum": 1000],
                    "height": ["type": "integer", "minimum": 40, "maximum": 1000],
                ],
                required: ["x", "y", "width", "height"]
            ),
            fn(
                name: "observe",
                description: "Run 30 fps spatio-temporal tracking (or rewind the 30s ring buffer) inside an ROI. Set `watch=true` ONLY when continuous multi-round auto-watching is explicitly requested.",
                properties: [
                    "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                    "width": ["type": "integer", "minimum": 40, "maximum": 1000],
                    "height": ["type": "integer", "minimum": 40, "maximum": 1000],
                    "minObserveMs": ["type": "integer"],
                    "settleMs": ["type": "integer"],
                    "maxWaitMs": ["type": "integer"],
                    "watch": ["type": "boolean"],
                ],
                required: []
            ),
            fn(
                name: "annotate",
                description: "Draw visual circle/box/arrow annotations on the Primary Display without injecting input.",
                properties: [
                    "annotations": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "kind": ["type": "string", "enum": ["circle", "box", "arrow"]],
                                "x": ["type": "integer", "minimum": 0, "maximum": 1000],
                                "y": ["type": "integer", "minimum": 0, "maximum": 1000],
                                "width": ["type": "integer", "minimum": 0, "maximum": 1000],
                                "height": ["type": "integer", "minimum": 0, "maximum": 1000],
                                "toX": ["type": "integer", "minimum": 0, "maximum": 1000],
                                "toY": ["type": "integer", "minimum": 0, "maximum": 1000],
                                "text": ["type": "string"],
                            ],
                            "required": ["kind", "x", "y"],
                        ],
                    ],
                    "narration": ["type": "string"],
                ],
                required: ["annotations"]
            ),
            fn(
                name: "ask_user",
                description: "Pause the active task and ask the user a concise clarification or hand off password/CAPTCHA/2FA.",
                properties: [
                    "question": ["type": "string"],
                ],
                required: ["question"]
            ),
            fn(
                name: "finish",
                description: "Explicitly close the active task ONLY after the entire user goal is verified complete.",
                properties: [
                    "summary": [
                        "type": "string",
                        "description": "Complete user-facing result. For any lookup, research, or data-gathering task, ALWAYS include all extracted key numbers, tables, dates, totals, or verified facts verbatim in `summary` (never omit data behind a vague '已读取数据') so the user and subsequent tasks retain the exact figures.",
                    ],
                ],
                required: ["summary"]
            ),
        ]

        if includeWorkspaceTools {
            defs.append(contentsOf: [
                fn(
                    name: "read_file",
                    description: "Read a UTF-8 text file with 1-indexed line numbers (bounded up to 650 lines / 36 KB per call; use startLine/endLine for large files). Much cleaner and faster than spawning shell sed/head/tail commands.",
                    properties: [
                        "path": ["type": "string", "description": "Absolute path or ~/... path."],
                        "startLine": ["type": "integer", "minimum": 1, "description": "1-indexed start line (optional)."],
                        "endLine": ["type": "integer", "minimum": 1, "description": "1-indexed inclusive end line (optional)."],
                    ],
                    required: ["path"]
                ),
                fn(
                    name: "write_file",
                    description: "Write UTF-8 text/code directly to a file (safer and far more reliable than GUI typing for source files). Sensitive system/credential paths are blocked.",
                    properties: [
                        "path": ["type": "string", "description": "Absolute path or ~/... path."],
                        "content": ["type": "string"],
                        "overwrite": ["type": "boolean"],
                    ],
                    required: ["path", "content"]
                ),
                fn(
                    name: "edit_file",
                    description: "Replace exact text inside an existing UTF-8 file without rewriting the whole file (much faster and safer than sed/rewriting). Sensitive system/credential paths are blocked.",
                    properties: [
                        "path": ["type": "string", "description": "Absolute path or ~/... path."],
                        "target": ["type": "string", "description": "Exact existing text to replace."],
                        "replacement": ["type": "string", "description": "Drop-in replacement text."],
                    ],
                    required: ["path", "target", "replacement"]
                ),
                fn(
                    name: "run_command",
                    description: "Run a local shell command (e.g. compile/test/render scripts) with user confirmation in copilot mode and real exitCode/stdout/stderr feedback.",
                    properties: [
                        "command": ["type": "string"],
                        "cwd": ["type": "string"],
                        "timeoutMs": ["type": "integer", "minimum": 500, "maximum": 60000],
                    ],
                    required: ["command"]
                ),
            ])
        }
        return defs
    }

    /// Returns the exact tool names permitted on the given `ToolSurface`, or `nil` when `.full` allows all registered tools.
    public static func allowedToolNames(for surface: ToolSurface) -> Set<String>? {
        switch surface {
        case .full:
            return nil
        case .guiOnly:
            let names = openAIToolsJSONObjects(includeWorkspaceTools: false, toolSurface: .full)
                .compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
            return Set(names)
        case .verification:
            return ["read_file", "run_command", "request_repair", "finish"]
        case .verdictOnly:
            return ["request_repair", "finish"]
        }
    }

    /// Converts native provider tool calls into the existing validated `AgentTurnPlan` execution model.
    public static func buildTurnPlan(
        from calls: [RawToolCall],
        assistantText: String? = nil,
        allowedSurface: ToolSurface = .full
    ) throws -> AgentTurnPlan {
        if let allowed = allowedToolNames(for: allowedSurface) {
            for call in calls where !allowed.contains(call.name) {
                throw SlimSkydiveError(
                    "工具 \(call.name) 在当前阶段（\(allowedSurface.rawValue)）不可用，仅允许调用：\(allowed.sorted().joined(separator: ", "))。"
                )
            }
        }
        var steps: [AgentStep] = []
        var annotations: [OverlayAnnotation] = []
        var explicitControlStatus: PlanStatus?
        var actionToolStatus: PlanStatus?
        var requiresFollowUpInspection = false
        var narrationParts: [String] = []
        var watchFlag: Bool?
        var repairDefects: String?

        if let text = assistantText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            narrationParts.append(text)
        }

        for call in calls {
            guard let data = call.argumentsJSON.data(using: .utf8),
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else {
                throw SlimSkydiveError("工具 \(call.name) 的参数不是有效 JSON。")
            }
            if let rawStatus = (obj["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                let parsedStatus = PlanStatus(rawValue: rawStatus),
                parsedStatus == .completed || parsedStatus == .acting
            {
                actionToolStatus = parsedStatus
            }

            switch call.name {
            case "finish":
                explicitControlStatus = .completed
                if let s = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    narrationParts = [s]
                }

            case "request_repair":
                guard let d = (obj["defects"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !d.isEmpty
                else {
                    throw SlimSkydiveError("request_repair 工具缺少 defects。")
                }
                explicitControlStatus = .acting
                repairDefects = d
                narrationParts = [d]

            case "ask_user":
                explicitControlStatus = .needsUser
                if let q = (obj["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
                    narrationParts = [q]
                }

            case "annotate":
                if let rawAnns = obj["annotations"] as? [[String: Any]] {
                    for a in rawAnns.prefix(8) {
                        guard let kindStr = a["kind"] as? String,
                            let kind = AnnotationKind(rawValue: kindStr),
                            let x = intVal(a["x"]), let y = intVal(a["y"]),
                            (0...1000).contains(x), (0...1000).contains(y)
                        else { continue }
                        annotations.append(
                            OverlayAnnotation(
                                kind: kind,
                                x: x,
                                y: y,
                                width: intVal(a["width"]),
                                height: intVal(a["height"]),
                                toX: intVal(a["toX"]),
                                toY: intVal(a["toY"]),
                                text: a["text"] as? String
                            )
                        )
                    }
                }
                if let n = (obj["narration"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
                    narrationParts.append(n)
                }

            case "click":
                let ref = (obj["ref"] as? String).map(UIElementSnapshot.normalizeRef)
                let x = intVal(obj["x"])
                let y = intVal(obj["y"])
                guard ref != nil || (x != nil && y != nil) else {
                    throw SlimSkydiveError("click 工具缺少 ref 或 (x, y)。")
                }
                if let x, let y, !((0...1000).contains(x) && (0...1000).contains(y)) {
                    throw SlimSkydiveError("click 坐标 (\(x), \(y)) 超出归一化范围 0..1000。")
                }
                let btn = (obj["button"] as? String).flatMap(MouseButton.init(rawValue:)) ?? .left
                let count = max(1, min(3, intVal(obj["count"]) ?? 1))
                let mods = parseModifiers(obj["modifiers"] as? [String])
                steps.append(.click(ref: ref, x: x, y: y, button: btn, count: count, modifiers: mods))

            case "type":
                guard let text = obj["text"] as? String, !text.isEmpty else {
                    throw SlimSkydiveError("type 工具缺少 text。")
                }
                let ref = (obj["ref"] as? String).map(UIElementSnapshot.normalizeRef)
                let x = intVal(obj["x"])
                let y = intVal(obj["y"])
                if let x, let y, !((0...1000).contains(x) && (0...1000).contains(y)) {
                    throw SlimSkydiveError("type 坐标 (\(x), \(y)) 超出归一化范围 0..1000。")
                }
                steps.append(
                    .type(
                        text: text,
                        ref: ref,
                        x: x,
                        y: y,
                        clearFirst: (obj["clearFirst"] as? Bool) ?? false,
                        submit: (obj["submit"] as? Bool) ?? false
                    )
                )

            case "hotkey":
                guard let key = (obj["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
                    throw SlimSkydiveError("hotkey 工具缺少 key。")
                }
                steps.append(.hotkey(key: key, modifiers: parseModifiers(obj["modifiers"] as? [String])))

            case "invoke_menu":
                guard let path = (obj["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
                    throw SlimSkydiveError("invoke_menu 工具缺少 path。")
                }
                steps.append(.invokeMenu(path: path))

            case "scroll":
                let dir = (obj["direction"] as? String)?.lowercased() ?? "down"
                let mag = max(60, min(1200, abs(intVal(obj["deltaY"]) ?? 260)))
                let dx: Int
                let dy: Int
                switch dir {
                case "up": dx = 0; dy = -mag
                case "left": dx = -mag; dy = 0
                case "right": dx = mag; dy = 0
                default: dx = 0; dy = mag
                }
                let ref = (obj["ref"] as? String).map(UIElementSnapshot.normalizeRef)
                steps.append(.scroll(ref: ref, x: intVal(obj["x"]), y: intVal(obj["y"]), deltaX: dx, deltaY: dy))

            case "drag":
                guard let x = intVal(obj["x"]), let y = intVal(obj["y"]),
                    let toX = intVal(obj["toX"]), let toY = intVal(obj["toY"])
                else {
                    throw SlimSkydiveError("drag 工具缺少起止坐标。")
                }
                guard (0...1000).contains(x), (0...1000).contains(y),
                    (0...1000).contains(toX), (0...1000).contains(toY)
                else {
                    throw SlimSkydiveError("drag 坐标超出归一化范围 0..1000。")
                }
                steps.append(.drag(fromX: x, fromY: y, toX: toX, toY: toY))

            case "move":
                let ref = (obj["ref"] as? String).map(UIElementSnapshot.normalizeRef)
                let x = intVal(obj["x"])
                let y = intVal(obj["y"])
                if let x, let y, !((0...1000).contains(x) && (0...1000).contains(y)) {
                    throw SlimSkydiveError("move 坐标 (\(x), \(y)) 超出归一化范围 0..1000。")
                }
                steps.append(.move(ref: ref, x: x, y: y))

            case "open_app":
                guard let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                    throw SlimSkydiveError("open_app 工具缺少 name。")
                }
                steps.append(.openApp(name: name))

            case "open_url":
                guard let url = (obj["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty else {
                    throw SlimSkydiveError("open_url 工具缺少 url。")
                }
                steps.append(.openURL(url: url))

            case "wait":
                let ms = max(100, min(5000, intVal(obj["waitMs"]) ?? 600))
                steps.append(.wait(milliseconds: ms))

            case "zoom":
                guard let x = intVal(obj["x"]), let y = intVal(obj["y"]),
                    let w = intVal(obj["width"]), let h = intVal(obj["height"])
                else {
                    throw SlimSkydiveError("zoom 工具缺少 ROI 参数。")
                }
                let cx = max(0, min(960, x))
                let cy = max(0, min(960, y))
                let cw = max(40, min(1000 - cx, w))
                let ch = max(40, min(1000 - cy, h))
                steps.append(.zoom(roi: NormalizedRect(x: cx, y: cy, width: cw, height: ch)))
                requiresFollowUpInspection = true

            case "observe":
                let roi: NormalizedRect?
                if let x = intVal(obj["x"]), let y = intVal(obj["y"]),
                    let w = intVal(obj["width"]), let h = intVal(obj["height"])
                {
                    let cx = max(0, min(960, x))
                    let cy = max(0, min(960, y))
                    roi = NormalizedRect(x: cx, y: cy, width: max(40, min(1000 - cx, w)), height: max(40, min(1000 - cy, h)))
                } else {
                    roi = nil
                }
                if let w = obj["watch"] as? Bool {
                    watchFlag = w
                }
                steps.append(
                    .observe(
                        roi: roi,
                        anchors: [],
                        minObserveMs: max(1000, min(18000, intVal(obj["minObserveMs"]) ?? 4200)),
                        settleMs: max(300, min(4000, intVal(obj["settleMs"]) ?? 1050)),
                        maxWaitMs: max(3000, min(30000, intVal(obj["maxWaitMs"]) ?? 18000))
                    )
                )
                requiresFollowUpInspection = true

            case "read_file":
                guard let path = (obj["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !path.isEmpty
                else {
                    throw SlimSkydiveError("read_file 工具缺少 path。")
                }
                let startLine = intVal(obj["startLine"]).map { max(1, $0) }
                let endLine = intVal(obj["endLine"]).map { max(1, $0) }
                if let s = startLine, let e = endLine, e < s {
                    throw SlimSkydiveError("read_file 的 endLine 不能小于 startLine。")
                }
                steps.append(.readFile(path: path, startLine: startLine, endLine: endLine))
                requiresFollowUpInspection = true

            case "write_file":
                guard let path = (obj["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !path.isEmpty,
                    let content = obj["content"] as? String
                else {
                    throw SlimSkydiveError("write_file 工具缺少 path 或 content。")
                }
                steps.append(.writeFile(path: path, content: content, overwrite: (obj["overwrite"] as? Bool) ?? true))
                requiresFollowUpInspection = true

            case "edit_file":
                guard let path = (obj["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !path.isEmpty,
                    let target = obj["target"] as? String,
                    !target.isEmpty,
                    let replacement = obj["replacement"] as? String
                else {
                    throw SlimSkydiveError("edit_file 工具缺少 path、target 或 replacement。")
                }
                steps.append(.editFile(path: path, target: target, replacement: replacement))
                requiresFollowUpInspection = true

            case "run_command":
                guard let command = (obj["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !command.isEmpty
                else {
                    throw SlimSkydiveError("run_command 工具缺少 command。")
                }
                let cwd = (obj["cwd"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let timeout = max(500, min(60000, intVal(obj["timeoutMs"]) ?? 15000))
                steps.append(.runCommand(command: command, cwd: (cwd?.isEmpty == true) ? nil : cwd, timeoutMs: timeout))
                requiresFollowUpInspection = true

            default:
                throw SlimSkydiveError("不支持的工具调用：\(call.name)")
            }
        }

        let resolvedStatus: PlanStatus
        if let explicitControlStatus {
            resolvedStatus = explicitControlStatus
        } else if requiresFollowUpInspection {
            // `zoom`, `observe`, `write_file`, and `run_command` emit outputs the model must inspect next turn.
            resolvedStatus = .acting
        } else if !steps.isEmpty && steps.allSatisfy({ if case .wait = $0 { return true }; return false }) {
            resolvedStatus = .waiting
        } else if !steps.isEmpty {
            // Respect explicit per-call `status` from the model; default safely to `.completed` so 1-shot atomic actions
            // never enter an unintended auto-continuation loop when `status` is omitted.
            resolvedStatus = actionToolStatus ?? .completed
        } else if !annotations.isEmpty || !narrationParts.isEmpty {
            resolvedStatus = .completed
        } else {
            throw SlimSkydiveError("模型未返回有效的工具调用或回复。")
        }

        let narration = narrationParts.joined(separator: " ")
        return AgentTurnPlan(
            narration: narration.isEmpty ? (steps.first?.summary ?? "已完成") : narration,
            status: resolvedStatus,
            annotations: annotations,
            steps: steps,
            watch: watchFlag,
            repairDefects: repairDefects
        )
    }

    /// Formats a completed native tool-calling turn as a concise plain-text receipt for multi-turn `historyTurns`.
    /// Deliberately avoids emitting pseudo-JSON with a `"tool_calls"` key so models never echo it inside `delta.content`.
    public static func formatHistorySummary(
        for plan: AgentTurnPlan,
        toolCalls: [RawToolCall]
    ) -> String {
        let items: [String] = toolCalls.map { call in
            if call.name == "write_file",
                let data = call.argumentsJSON.data(using: .utf8),
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                let path = obj["path"] as? String
            {
                let bytes = (obj["content"] as? String)?.utf8.count ?? 0
                return "write_file(path=\(path), bytes=\(bytes))"
            }
            let compactArgs = call.argumentsJSON
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clipped = compactArgs.count > 160 ? String(compactArgs.prefix(160)) + "…" : compactArgs
            return "\(call.name)(\(clipped))"
        }
        let note = plan.narration.prefix(800)
        let suffix = note.isEmpty ? "" : " | \(note)"
        return "Proposed [status=\(plan.status.rawValue)]: " + items.joined(separator: "; ") + suffix
    }

    private static func intVal(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double, d.isFinite { return Int(d.rounded()) }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func parseModifiers(_ raw: [String]?) -> [KeyModifier] {
        (raw ?? []).compactMap { item in
            switch item.lowercased() {
            case "cmd", "command", "meta": return .command
            case "shift": return .shift
            case "alt", "opt", "option": return .option
            case "ctrl", "control": return .control
            default: return nil
            }
        }
    }
}
