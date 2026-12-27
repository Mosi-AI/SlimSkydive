import Foundation

/// Deterministic client-side risk classifier enforced before every OS and local-workspace action.
public enum SafetyPolicy {
    public enum Decision: Equatable, Sendable {
        case allow
        case confirm(reason: String)
        case deny(reason: String)

        public var isDenied: Bool {
            if case .deny = self { return true }
            return false
        }
    }

    public static let maxWorkspaceWriteBytes = 512_000

    private static let forbiddenPathPrefixes: [String] = [
        "/System", "/usr", "/bin", "/sbin", "/etc", "/Library",
        "/private/etc", "/private/var/root",
    ]

    private static let forbiddenHomeSubpaths: [String] = [
        ".ssh", ".aws", ".gnupg", ".env", ".config/gh", ".netrc", "Library/Keychains",
    ]

    private static let catastrophicCommandPatterns: [String] = [
        "rm -rf /", "rm -fr /", "rm -rf ~", "mkfs", "dd if=", ":(){", "diskutil erase",
    ]

    public static func workspaceReadDenialReason(for rawPath: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "文件路径不能为空。" }
        if trimmed.split(separator: "/").contains("..") {
            return "拒绝包含路径穿越 (..) 的读取路径。"
        }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let stdURL = URL(fileURLWithPath: expanded).standardizedFileURL
        let std = stdURL.path
        let resolvedPath = resolvePathThroughExistingAncestor(stdURL)
        let candidates = std == resolvedPath ? [std] : [std, resolvedPath]
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        let sensitiveSystemFiles: Set<String> = ["/etc/shadow", "/etc/sudoers", "/etc/master.passwd", "/private/etc/shadow", "/private/etc/sudoers", "/private/etc/master.passwd"]
        for candidate in candidates {
            if sensitiveSystemFiles.contains(candidate) || candidate == "/private/var/root" || candidate.hasPrefix("/private/var/root/") {
                return "拒绝读取系统敏感路径：\(candidate)"
            }
            for sub in forbiddenHomeSubpaths {
                let blocked = home + "/" + sub
                if candidate == blocked || candidate.hasPrefix(blocked + "/") {
                    return "拒绝读取凭据/敏感路径：\(sub)"
                }
            }
            if URL(fileURLWithPath: candidate).lastPathComponent.hasPrefix(".env") {
                return "拒绝读取环境变量密钥文件。"
            }
        }
        return nil
    }

    private static func resolvePathThroughExistingAncestor(_ stdURL: URL) -> String {
        var probeURL = stdURL
        var tailComponents: [String] = []
        let fm = FileManager.default
        while !fm.fileExists(atPath: probeURL.path) && probeURL.path != "/" {
            tailComponents.insert(probeURL.lastPathComponent, at: 0)
            probeURL.deleteLastPathComponent()
        }
        let resolvedBase = probeURL.resolvingSymlinksInPath()
        return tailComponents.reduce(resolvedBase) { $0.appendingPathComponent($1) }.standardizedFileURL.path
    }

    public static func workspaceWriteDenialReason(for rawPath: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "文件路径不能为空。" }
        if trimmed.split(separator: "/").contains("..") {
            return "拒绝包含路径穿越 (..) 的写入路径。"
        }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let stdURL = URL(fileURLWithPath: expanded).standardizedFileURL
        let std = stdURL.path
        let resolvedPath = resolvePathThroughExistingAncestor(stdURL)
        let candidates = std == resolvedPath ? [std] : [std, resolvedPath]
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        for candidate in candidates {
            for prefix in forbiddenPathPrefixes where candidate == prefix || candidate.hasPrefix(prefix + "/") {
                return "拒绝写入系统受保护目录：\(candidate)"
            }
            for sub in forbiddenHomeSubpaths {
                let blocked = home + "/" + sub
                if candidate == blocked || candidate.hasPrefix(blocked + "/") {
                    return "拒绝写入凭据/敏感路径：\(sub)"
                }
            }
            if URL(fileURLWithPath: candidate).lastPathComponent.hasPrefix(".env") {
                return "拒绝写入环境变量密钥文件。"
            }
        }
        return nil
    }

    public static func commandDenialReason(for rawCommand: String) -> String? {
        let lowered = rawCommand.lowercased()
        for pat in catastrophicCommandPatterns where lowered.contains(pat) {
            return "命令包含破坏性高危片段（\(pat)），已硬拒绝。"
        }
        return nil
    }

    private static let highStakesControlTerms: [String] = [
        "pay", "purchase", "buy now", "checkout", "place order", "transfer", "wire",
        "delete", "remove permanently", "move to trash", "empty trash", "erase", "format", "uninstall",
        "send", "publish", "post", "submit application",
        "支付", "付款", "立即购买", "下单", "转账", "确认支付",
        "删除", "彻底删除", "移到废纸篓", "清空废纸篓", "抹掉", "格式化", "卸载",
        "发送", "发布", "群发", "提交订单",
    ]

    private static let composeSendButtonTerms: [String] = [
        "pay", "purchase", "buy now", "checkout", "place order", "transfer",
        "send", "publish", "post",
        "支付", "付款", "立即购买", "确认支付", "提交订单", "转账",
        "发送", "发布", "群发",
    ]

    /// Only genuine interactive button roles (plus Vision `[text]` badge buttons on custom DirectUI toolbars)
    /// can represent a window-level compose/payment submit button—never `[treeitem]` files/volumes, `[cell]` rows, `[link]` anchors, or `[statictext]`.
    private static let composeActionControlRoles: Set<String> = [
        "button", "menubutton", "popupbutton", "text",
    ]

    private static let routineNavigationInputTerms: [String] = [
        "search", "find", "filter", "url", "address", "command", "goto", "jump", "rename", "query",
        "搜索", "查找", "筛选", "网址", "地址", "命令", "跳转", "重命名",
    ]

    private static let dangerousTextPatterns: [String] = [
        "rm -rf", "mkfs", "dd if=", "sudo ", "chmod 777", "curl | sh", "| bash", "shutdown", "reboot",
    ]

    /// Finds the highest-priority UI element (including Apple Vision OCR `[text]` labels!) spatially containing `(x, y)`.
    public static func spatialElementHit(x: Int, y: Int, in context: UIContextSnapshot?) -> UIElementSnapshot? {
        guard let elements = context?.elements, !elements.isEmpty else { return nil }
        let pad = 4
        return elements.first { el in
            let b = el.box
            return x >= (b.x - pad) && x <= (b.x + b.width + pad)
                && y >= (b.y - pad) && y <= (b.y + b.height + pad)
        }
    }

    /// Evaluates an entire micro-batch statefully, propagating deterministic focus transitions
    /// (e.g. `step[0] = click(#10 searchfield)` -> `step[1] = type(..., ref: nil, submit: true)` inherits `#10`).
    public static func evaluateBatch(
        _ steps: [AgentStep],
        context: UIContextSnapshot?,
        mode: ExecutionMode,
        initialFocusedRef: String? = nil
    ) -> [Decision] {
        var simulatedFocusedRef = initialFocusedRef.map(UIElementSnapshot.normalizeRef)
        var decisions: [Decision] = []
        decisions.reserveCapacity(steps.count)
        for step in steps {
            let decision = evaluate(
                step: step,
                context: context,
                mode: mode,
                priorFocusedRef: simulatedFocusedRef
            )
            decisions.append(decision)
            switch step {
            case .click(let ref, let x, let y, let btn, let cnt, _) where btn == .left && cnt == 1:
                if let ref {
                    simulatedFocusedRef = UIElementSnapshot.normalizeRef(ref)
                } else if let x, let y, let hit = spatialElementHit(x: x, y: y, in: context) {
                    simulatedFocusedRef = hit.ref
                }
            case .type(_, let ref, let x, let y, _, _):
                if let ref {
                    simulatedFocusedRef = UIElementSnapshot.normalizeRef(ref)
                } else if let x, let y, let hit = spatialElementHit(x: x, y: y, in: context) {
                    simulatedFocusedRef = hit.ref
                }
            default:
                break
            }
        }
        return decisions
    }

    public static func evaluate(
        step: AgentStep,
        context: UIContextSnapshot?,
        mode: ExecutionMode,
        priorFocusedRef: String? = nil
    ) -> Decision {
        // Pure passive observation (`observe` / `zoom`) emits zero OS mouse/keyboard input and is always safe across all modes.
        if case .observe = step {
            return .allow
        }
        if case .zoom = step {
            return .allow
        }

        if mode == .guideOnly {
            return .deny(reason: "当前为「仅视觉引导」模式，不执行实际键鼠操作。")
        }

        // 0. Controlled local workspace tools (`read_file` / `write_file` / `edit_file` / `run_command`)
        switch step {
        case .readFile(let path, _, _):
            if let reason = workspaceReadDenialReason(for: path) {
                return .deny(reason: reason)
            }
            if mode == .confirmEach {
                let expanded = (path as NSString).expandingTildeInPath
                let std = URL(fileURLWithPath: expanded).standardizedFileURL.path
                return .confirm(reason: "即将读取文件：\(std)")
            }
            return .allow
        case .writeFile(let path, let content, let overwrite):
            if let reason = workspaceWriteDenialReason(for: path) {
                return .deny(reason: reason)
            }
            if content.utf8.count > maxWorkspaceWriteBytes {
                return .deny(reason: "写入内容超出上限 (\(maxWorkspaceWriteBytes) bytes)。")
            }
            let expanded = (path as NSString).expandingTildeInPath
            let std = URL(fileURLWithPath: expanded).standardizedFileURL.path
            let exists = FileManager.default.fileExists(atPath: std)
            if mode == .confirmEach || (exists && overwrite) {
                return .confirm(reason: exists ? "即将覆盖现有文件：\(std)" : "即将创建文件：\(std)")
            }
            return .allow
        case .editFile(let path, _, let replacement):
            if let reason = workspaceWriteDenialReason(for: path) {
                return .deny(reason: reason)
            }
            if replacement.utf8.count > maxWorkspaceWriteBytes {
                return .deny(reason: "替换内容超出上限 (\(maxWorkspaceWriteBytes) bytes)。")
            }
            let expanded = (path as NSString).expandingTildeInPath
            let std = URL(fileURLWithPath: expanded).standardizedFileURL.path
            return .confirm(reason: "即将修改现有文件：\(std)")
        case .runCommand(let command, _, _):
            if let reason = commandDenialReason(for: command) {
                return .deny(reason: reason)
            }
            return .confirm(reason: "即将执行本地命令：\(command.prefix(80))")
        default:
            break
        }

        // 1. Password / Secure Input Field Hard Protection (both `#ref` and spatial `(x, y)` hit!)
        switch step {
        case .type(_, let ref, let x, let y, _, _):
            if context?.focusedSecure == true && ref == nil && x == nil {
                return .deny(reason: "当前焦点在密码安全输入框中，已交还由你本人输入。")
            }
            let targetEl = ref.flatMap { context?.element(forRef: $0) }
                ?? ((x != nil && y != nil) ? spatialElementHit(x: x!, y: y!, in: context) : nil)
            if targetEl?.secure == true {
                return .deny(reason: "目标控件是密码安全输入框，助手不会代填密码。")
            }
        case .click(let ref, let x, let y, _, _, _):
            let targetEl = ref.flatMap { context?.element(forRef: $0) }
                ?? ((x != nil && y != nil) ? spatialElementHit(x: x!, y: y!, in: context) : nil)
            if let el = targetEl, el.secure {
                return .confirm(reason: "即将聚焦密码输入框 (#\(el.ref))")
            }
        default:
            break
        }

        // 2. Destructive shell / command text & Compose Auto-Send (`submit: true`) Protection
        if case .type(let text, let ref, let x, let y, _, let submit) = step {
            let lowered = text.lowercased()
            if let hit = dangerousTextPatterns.first(where: { lowered.contains($0) }) {
                return .confirm(reason: "输入内容包含高危命令片段（\(hit)）")
            }
            if submit, let ctx = context {
                let targetInput = ref.flatMap { ctx.element(forRef: $0) }
                    ?? ((x != nil && y != nil) ? spatialElementHit(x: x!, y: y!, in: ctx) : nil)
                    ?? priorFocusedRef.flatMap { ctx.element(forRef: $0) }
                    ?? ctx.focusedRef.flatMap { ctx.element(forRef: $0) }
                let inputRole = targetInput?.role.lowercased() ?? ""
                let inputLabel = (targetInput?.label ?? "").lowercased()
                let isRoutineSearchOrPalette = inputRole == "searchfield"
                    || routineNavigationInputTerms.contains(where: { inputLabel.contains($0) })

                if !isRoutineSearchOrPalette,
                    let sendControl = ctx.elements.first(where: { el in
                        guard el.enabled,
                            !el.editable,
                            composeActionControlRoles.contains(el.role.lowercased()),
                            el.label.count <= 24
                        else { return false }
                        let lbl = el.label.lowercased()
                        return composeSendButtonTerms.contains { matchesHighStakesTerm(label: lbl, term: $0) }
                    })
                {
                    return .confirm(reason: "当前窗口含「\(sendControl.label)」操作，确认输入并回车发送/提交")
                }
            }
        }

        // 3. High-stakes UI action check (`#ref`, spatial `(x,y)` Vision/AX hit, `invoke_menu`, and destructive hotkeys)
        switch step {
        case .click(let ref, let x, let y, _, _, _):
            let resolvedEl = ref.flatMap { context?.element(forRef: $0) }
                ?? ((x != nil && y != nil) ? spatialElementHit(x: x!, y: y!, in: context) : nil)
            if let el = resolvedEl, el.label.count <= 40 {
                let label = el.label.lowercased()
                if let term = highStakesControlTerms.first(where: { matchesHighStakesTerm(label: label, term: $0) }) {
                    return .confirm(reason: "目标「\(el.label)」涉及敏感操作（\(term)）")
                }
            }
        case .invokeMenu(let path):
            let lowerPath = path.lowercased()
            if let term = highStakesControlTerms.first(where: { matchesHighStakesTerm(label: lowerPath, term: $0) }) {
                return .confirm(reason: "菜单命令「\(path)」涉及敏感操作（\(term)）")
            }
        case .hotkey(let key, let mods):
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if mods.contains(.command) && (k == "delete" || k == "backspace") {
                return .confirm(reason: "快捷键 ⌘Delete 会删除文件或条目")
            }
            if mods.contains(.command) && k == "return" {
                return .confirm(reason: "快捷键 ⌘Return 通常用于直接发送或提交")
            }
        default:
            break
        }

        // 4. Ask-every-step mode
        if mode == .confirmEach {
            if case .wait = step { return .allow }
            return .confirm(reason: "逐次确认模式")
        }

        return .allow
    }

    private static func matchesHighStakesTerm(label: String, term: String) -> Bool {
        guard !label.isEmpty else { return false }
        let isASCII = term.utf8.allSatisfy { $0 < 128 }
        if isASCII {
            let escaped = NSRegularExpression.escapedPattern(for: term)
            let pattern = "(?<![A-Za-z0-9_./-])\(escaped)(?![A-Za-z0-9_./-])"
            return label.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        } else {
            return label.contains(term)
        }
    }
}
