import AppKit
import Combine
import OpenSkydiveCore

@MainActor
final class FloatingComposerPanel: NSPanel {
    var onCommandK: (() -> Void)?

    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 670, height: 140),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.level = .statusBar
        // `.stationary` + `.ignoresCycle` keeps the panel nailed to the screen where the user summoned it,
        // preventing macOS WindowServer from teleporting it to another monitor when an app activates there!
        self.collectionBehavior = [.stationary, .ignoresCycle]
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = true
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true
        self.hidesOnDeactivate = false
        self.standardWindowButton(.closeButton)?.isHidden = true
        self.standardWindowButton(.miniaturizeButton)?.isHidden = true
        self.standardWindowButton(.zoomButton)?.isHidden = true
        self.contentView = contentView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
            onCommandK?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Pure AppKit HUD controller with multi-turn follow-up conversation memory, expandable selectable/clickable Answer Card,
/// 1-click Fast/Balanced/Smart model preset switcher, and automatic permission guidance.
@MainActor
final class FloatingComposerController: NSObject, NSTextFieldDelegate {
    private static let quickPresetModels: [(label: String, model: String, forceOfficialGemini: Bool, tip: String)] = [
        ("⚡极速", "qwen3-vl-plus", false, "qwen3-vl-plus (~0.8s 首字，专精 0..1000 视觉点击坐标)"),
        ("🚀直连", "gemini-3.5-flash-lite", true, "Google 官方直连 gemini-3.5-flash-lite (~1.2s 首字，免中转延迟)"),
        ("🧠深度", "gpt-6.1-sol", false, "gpt-6.1-sol (适合复杂网页检索、多篇论文对比总结)")
    ]

    let panel: FloatingComposerPanel
    private let session: AgentSession
    private var cancellables: Set<AnyCancellable> = []

    private let rootEffectView = NSVisualEffectView()
    private let statusDot = NSView()
    private let promptField = NSTextField()
    private let liveVoiceButton = NSButton()
    private let muteMicButton = NSButton()
    private let newChatButton = NSButton()
    private let actionButton = NSButton()
    private let gearButton = NSButton()
    private let closeButton = NSButton()

    private let statusLabel = NSTextField(labelWithString: "")
    private let quickModelSegment = NSSegmentedControl()
    private let telemetryBadge = NSTextField(labelWithString: "")

    // Multi-line expandable Answer / Summary Card
    private let answerCardContainer = NSView()
    private let answerTitleLabel = NSTextField(labelWithString: "💬 回答")
    private let copyAnswerButton = NSButton()
    private let dismissAnswerButton = NSButton()
    private let answerScrollView = NSScrollView()
    private let answerTextView = NSTextView()
    private var answerScrollHeightConstraint: NSLayoutConstraint?
    private var currentAnswerPlainText: String = ""

    private let logLabel = NSTextField(labelWithString: "")

    private let permissionRow = NSStackView()
    private let permissionLabel = NSTextField(labelWithString: "")
    private var permissionPollTimer: Timer?

    private let settingsContainer = NSStackView()
    private let backendPopup = NSPopUpButton()
    private let baseURLRow = NSStackView()
    private let baseURLField = NSTextField()
    private let modelCombo = NSComboBox()
    private let apiKeyRow = NSStackView()
    private let apiKeyField = NSSecureTextField()
    private let liveModelCombo = NSComboBox()
    private let liveApiKeyField = NSSecureTextField()

    private var isRunningTask = false
    weak var previousTargetApp: NSRunningApplication?
    /// Screen where the user summoned the panel — locked so resizing or activating apps on other screens never teleports the HUD.
    var pinnedScreen: NSScreen?

    init(session: AgentSession) {
        self.session = session
        self.panel = FloatingComposerPanel(contentView: rootEffectView)
        super.init()
        self.panel.onCommandK = { [weak self] in
            self?.onNewConversationClicked()
        }
        buildUI()
        bindSession()
        startPermissionMonitor()
    }

    func focusPrompt() {
        panel.makeFirstResponder(promptField)
    }

    func triggerVoiceToggleFromHotKey() {
        if !panel.isVisible {
            panel.orderFront(nil)
        }
        onToggleLiveVoice()
    }

    private func buildUI() {
        rootEffectView.material = .hudWindow
        rootEffectView.blendingMode = .behindWindow
        rootEffectView.state = .active
        rootEffectView.wantsLayer = true
        rootEffectView.layer?.cornerRadius = 16
        rootEffectView.layer?.masksToBounds = true
        rootEffectView.layer?.borderWidth = 1
        rootEffectView.layer?.borderColor = NSColor.separatorColor.cgColor

        // Status dot
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 5
        statusDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 10),
            statusDot.heightAnchor.constraint(equalToConstant: 10)
        ])

        // Single-line prompt field
        promptField.placeholderString = defaultPromptPlaceholder()
        promptField.isBordered = false
        promptField.drawsBackground = false
        promptField.focusRingType = .none
        promptField.font = .systemFont(ofSize: 15, weight: .medium)
        promptField.usesSingleLineMode = true
        promptField.cell?.wraps = false
        promptField.cell?.isScrollable = true
        promptField.cell?.sendsActionOnEndEditing = false
        promptField.delegate = self
        promptField.target = self
        promptField.action = #selector(onPromptSubmit)

        liveVoiceButton.title = "🎙️ 语音(⌥V)"
        liveVoiceButton.bezelStyle = .rounded
        liveVoiceButton.controlSize = .small
        liveVoiceButton.toolTip = "开启/关闭静默语音发令 (快捷键 Option+V)：只听不说、不抢窗口焦点、不占音乐声道"
        liveVoiceButton.target = self
        liveVoiceButton.action = #selector(onToggleLiveVoice)
        liveVoiceButton.setContentHuggingPriority(.required, for: .horizontal)

        muteMicButton.title = "🎤"
        muteMicButton.bezelStyle = .rounded
        muteMicButton.controlSize = .small
        muteMicButton.toolTip = "静音 / 取消静音麦克风"
        muteMicButton.target = self
        muteMicButton.action = #selector(onToggleMicMute)
        muteMicButton.setContentHuggingPriority(.required, for: .horizontal)
        muteMicButton.isHidden = true

        newChatButton.title = "新对话"
        newChatButton.bezelStyle = .rounded
        newChatButton.controlSize = .small
        newChatButton.toolTip = "清空多轮对话上下文与回答面板 (⌘K)"
        newChatButton.target = self
        newChatButton.action = #selector(onNewConversationClicked)
        newChatButton.setContentHuggingPriority(.required, for: .horizontal)
        newChatButton.isHidden = true

        actionButton.title = "执行 ↵"
        actionButton.bezelStyle = .rounded
        actionButton.controlSize = .small
        actionButton.target = self
        actionButton.action = #selector(onPrimaryActionClicked)
        actionButton.setContentHuggingPriority(.required, for: .horizontal)

        gearButton.title = "⚙️"
        gearButton.isBordered = false
        gearButton.target = self
        gearButton.action = #selector(onToggleSettings)
        gearButton.toolTip = "配置中转站 / Gemini Live 模型与密钥"
        gearButton.setContentHuggingPriority(.required, for: .horizontal)

        closeButton.title = "✕"
        closeButton.isBordered = false
        closeButton.target = self
        closeButton.action = #selector(onHideClicked)
        closeButton.toolTip = "隐藏面板 (Option+Space 重新呼出)"
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = NSStackView(views: [
            statusDot,
            promptField,
            liveVoiceButton,
            muteMicButton,
            newChatButton,
            actionButton,
            gearButton,
            closeButton
        ])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8

        // Status, 1-Click Model Preset Switcher & Telemetry Row
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        quickModelSegment.segmentCount = Self.quickPresetModels.count
        quickModelSegment.segmentStyle = .roundRect
        quickModelSegment.trackingMode = .selectOne
        quickModelSegment.controlSize = .small
        quickModelSegment.font = .systemFont(ofSize: 11, weight: .medium)
        for (idx, item) in Self.quickPresetModels.enumerated() {
            quickModelSegment.setLabel(item.label, forSegment: idx)
            quickModelSegment.setToolTip(item.tip, forSegment: idx)
        }
        quickModelSegment.target = self
        quickModelSegment.action = #selector(onQuickModelSelected)
        quickModelSegment.setContentHuggingPriority(.required, for: .horizontal)

        telemetryBadge.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        telemetryBadge.textColor = .secondaryLabelColor
        telemetryBadge.alignment = .right
        telemetryBadge.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        let secondRow = NSStackView(views: [statusLabel, spacer, telemetryBadge, quickModelSegment])
        secondRow.orientation = .horizontal
        secondRow.alignment = .centerY
        secondRow.spacing = 8

        // Multi-line Answer / Summary Card
        buildAnswerCard()

        // Automatic Permission Guide Bar (visible whenever Accessibility or Screen Recording is missing)
        permissionLabel.font = .systemFont(ofSize: 12, weight: .medium)
        permissionLabel.textColor = .systemOrange
        permissionLabel.lineBreakMode = .byTruncatingTail

        let promptPermBtn = NSButton(title: "去系统设置授权", target: self, action: #selector(onOpenMissingPermissionSettings))
        promptPermBtn.bezelStyle = .rounded
        promptPermBtn.controlSize = .small
        promptPermBtn.setContentHuggingPriority(.required, for: .horizontal)

        let revealAppBtn = NSButton(title: "📂 Finder定位App(直接拖入)", target: self, action: #selector(onRevealAppInFinder))
        revealAppBtn.bezelStyle = .rounded
        revealAppBtn.controlSize = .small
        revealAppBtn.toolTip = "在 Finder 中高亮选中 OpenSkydive.app，可直接拖进系统设置列表"
        revealAppBtn.setContentHuggingPriority(.required, for: .horizontal)

        let resetPermBtn = NSButton(title: "🔄 重弹授权框", target: self, action: #selector(onResetAndRepromptPermissions))
        resetPermBtn.bezelStyle = .rounded
        resetPermBtn.controlSize = .small
        resetPermBtn.toolTip = "重编译后若旧开关失效，自动清除旧签名记录并重新弹出 macOS 原生授权框"
        resetPermBtn.setContentHuggingPriority(.required, for: .horizontal)

        permissionRow.orientation = .horizontal
        permissionRow.alignment = .centerY
        permissionRow.spacing = 6
        permissionRow.addArrangedSubview(permissionLabel)
        permissionRow.addArrangedSubview(NSView())
        permissionRow.addArrangedSubview(promptPermBtn)
        permissionRow.addArrangedSubview(revealAppBtn)
        permissionRow.addArrangedSubview(resetPermBtn)
        permissionRow.translatesAutoresizingMaskIntoConstraints = false

        // Recent streaming DSL log preview
        logLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logLabel.textColor = .tertiaryLabelColor
        logLabel.maximumNumberOfLines = 2
        logLabel.lineBreakMode = .byTruncatingMiddle
        logLabel.isHidden = true

        // Collapsible settings drawer (Relay Station / Base URL / Model / API Key)
        let cfg = session.transceiver.currentConfiguration()
        syncQuickModelSegment(with: cfg)

        for mode in BackendMode.allCases {
            backendPopup.addItem(withTitle: mode.displayName)
        }
        if let idx = BackendMode.allCases.firstIndex(of: cfg.backend) {
            backendPopup.selectItem(at: idx)
        }
        backendPopup.target = self
        backendPopup.action = #selector(onBackendChanged)

        baseURLField.placeholderString = "中转站地址，如 https://www.dmxapi.cn（官方直连可留空）"
        baseURLField.stringValue = cfg.baseURL
        baseURLField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)

        modelCombo.addItems(withObjectValues: GeminiConfiguration.presetModels)
        modelCombo.stringValue = cfg.model
        modelCombo.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        modelCombo.completes = true

        apiKeyField.placeholderString = "粘贴中转站或 Gemini API Key（隐藏输入，点击保存即可）"
        apiKeyField.stringValue = cfg.apiKey
        apiKeyField.font = .systemFont(ofSize: 12)

        let saveBtn = NSButton(title: "保存配置", target: self, action: #selector(onSaveSettings))
        saveBtn.bezelStyle = .rounded
        saveBtn.controlSize = .small
        saveBtn.setContentHuggingPriority(.required, for: .horizontal)

        let backendRow = makeFormRow(label: "协议通道:", control: backendPopup)

        baseURLRow.orientation = .horizontal
        baseURLRow.spacing = 8
        baseURLRow.addArrangedSubview(makeFixedLabel("Base URL:"))
        baseURLRow.addArrangedSubview(baseURLField)

        apiKeyRow.orientation = .horizontal
        apiKeyRow.spacing = 8
        apiKeyRow.addArrangedSubview(makeFixedLabel("API Key:"))
        apiKeyRow.addArrangedSubview(apiKeyField)

        let modelRow = NSStackView(views: [makeFixedLabel("文本模型:"), modelCombo, saveBtn])
        modelRow.orientation = .horizontal
        modelRow.spacing = 8

        liveModelCombo.addItems(withObjectValues: GeminiConfiguration.presetLiveModels)
        liveModelCombo.stringValue = cfg.geminiLiveModel
        liveModelCombo.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        liveModelCombo.completes = true

        liveApiKeyField.placeholderString = "Google 官方 GEMINI_API_KEY (用于 🎙️ Live WebSocket)"
        liveApiKeyField.stringValue = cfg.geminiLiveApiKey
        liveApiKeyField.font = .systemFont(ofSize: 12)

        let liveModelRow = NSStackView(views: [makeFixedLabel("Live 模型:"), liveModelCombo])
        liveModelRow.orientation = .horizontal
        liveModelRow.spacing = 8
        liveModelRow.translatesAutoresizingMaskIntoConstraints = false

        let liveKeyRow = NSStackView(views: [makeFixedLabel("Live Key:"), liveApiKeyField])
        liveKeyRow.orientation = .horizontal
        liveKeyRow.spacing = 8
        liveKeyRow.translatesAutoresizingMaskIntoConstraints = false

        settingsContainer.orientation = .vertical
        settingsContainer.alignment = .leading
        settingsContainer.spacing = 6
        settingsContainer.addArrangedSubview(backendRow)
        settingsContainer.addArrangedSubview(baseURLRow)
        settingsContainer.addArrangedSubview(apiKeyRow)
        settingsContainer.addArrangedSubview(modelRow)
        settingsContainer.addArrangedSubview(liveModelRow)
        settingsContainer.addArrangedSubview(liveKeyRow)
        settingsContainer.isHidden = !(cfg.apiKey.isEmpty && cfg.geminiLiveApiKey.isEmpty)

        backendRow.translatesAutoresizingMaskIntoConstraints = false
        baseURLRow.translatesAutoresizingMaskIntoConstraints = false
        apiKeyRow.translatesAutoresizingMaskIntoConstraints = false
        modelRow.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView(views: [
            topRow,
            secondRow,
            answerCardContainer,
            permissionRow,
            logLabel,
            settingsContainer
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 9
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        rootEffectView.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: rootEffectView.topAnchor, constant: 14),
            mainStack.bottomAnchor.constraint(equalTo: rootEffectView.bottomAnchor, constant: -14),
            mainStack.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor, constant: 16),
            mainStack.trailingAnchor.constraint(equalTo: rootEffectView.trailingAnchor, constant: -16),
            topRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            secondRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            answerCardContainer.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            permissionRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            logLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            settingsContainer.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            backendRow.widthAnchor.constraint(equalTo: settingsContainer.widthAnchor),
            baseURLRow.widthAnchor.constraint(equalTo: settingsContainer.widthAnchor),
            apiKeyRow.widthAnchor.constraint(equalTo: settingsContainer.widthAnchor),
            modelRow.widthAnchor.constraint(equalTo: settingsContainer.widthAnchor),
            liveModelRow.widthAnchor.constraint(equalTo: settingsContainer.widthAnchor),
            liveKeyRow.widthAnchor.constraint(equalTo: settingsContainer.widthAnchor)
        ])

        refreshPermissionBanner()
        resizePanelToFit()
    }

    private func buildAnswerCard() {
        answerCardContainer.wantsLayer = true
        answerCardContainer.layer?.cornerRadius = 10
        answerCardContainer.layer?.masksToBounds = true
        answerCardContainer.layer?.borderWidth = 1
        answerCardContainer.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        answerCardContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.16).cgColor
        answerCardContainer.translatesAutoresizingMaskIntoConstraints = false
        answerCardContainer.isHidden = true

        answerTitleLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        answerTitleLabel.textColor = .secondaryLabelColor

        copyAnswerButton.title = "📋 复制"
        copyAnswerButton.bezelStyle = .inline
        copyAnswerButton.controlSize = .small
        copyAnswerButton.font = .systemFont(ofSize: 11)
        copyAnswerButton.target = self
        copyAnswerButton.action = #selector(onCopyAnswerClicked)

        dismissAnswerButton.title = "收起"
        dismissAnswerButton.bezelStyle = .inline
        dismissAnswerButton.controlSize = .small
        dismissAnswerButton.font = .systemFont(ofSize: 11)
        dismissAnswerButton.target = self
        dismissAnswerButton.action = #selector(onDismissAnswerClicked)

        let headerRow = NSStackView(views: [answerTitleLabel, NSView(), copyAnswerButton, dismissAnswerButton])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        answerScrollView.drawsBackground = false
        answerScrollView.hasVerticalScroller = true
        answerScrollView.hasHorizontalScroller = false
        answerScrollView.autohidesScrollers = true
        answerScrollView.borderType = .noBorder
        answerScrollView.translatesAutoresizingMaskIntoConstraints = false

        answerTextView.isEditable = false
        answerTextView.isSelectable = true
        answerTextView.drawsBackground = false
        answerTextView.isRichText = true
        answerTextView.importsGraphics = false
        answerTextView.textContainerInset = NSSize(width: 0, height: 2)
        answerTextView.textContainer?.lineFragmentPadding = 0
        answerTextView.textContainer?.widthTracksTextView = true
        answerTextView.isVerticallyResizable = true
        answerTextView.isHorizontallyResizable = false
        answerTextView.autoresizingMask = [.width]
        answerTextView.linkTextAttributes = [
            .foregroundColor: NSColor.systemTeal,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]
        answerScrollView.documentView = answerTextView

        let heightConstraint = answerScrollView.heightAnchor.constraint(equalToConstant: 56)
        self.answerScrollHeightConstraint = heightConstraint

        let cardStack = NSStackView(views: [headerRow, answerScrollView])
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 5
        cardStack.translatesAutoresizingMaskIntoConstraints = false

        answerCardContainer.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: answerCardContainer.topAnchor, constant: 8),
            cardStack.bottomAnchor.constraint(equalTo: answerCardContainer.bottomAnchor, constant: -8),
            cardStack.leadingAnchor.constraint(equalTo: answerCardContainer.leadingAnchor, constant: 11),
            cardStack.trailingAnchor.constraint(equalTo: answerCardContainer.trailingAnchor, constant: -11),
            headerRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            answerScrollView.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            heightConstraint
        ])
    }

    private func presentAnswerCard(title: String, accentColor: NSColor, body: String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            answerCardContainer.isHidden = true
            return
        }
        currentAnswerPlainText = trimmed
        answerTitleLabel.stringValue = title
        answerTitleLabel.textColor = accentColor

        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3.5
        para.paragraphSpacing = 4.0

        let attr = NSMutableAttributedString(
            string: trimmed,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: para
            ]
        )

        // Make all http/https URLs directly clickable inside the floating HUD!
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            for match in detector.matches(in: trimmed, options: [], range: nsRange) {
                if let url = match.url {
                    attr.addAttribute(.link, value: url, range: match.range)
                }
            }
        }

        answerTextView.textStorage?.setAttributedString(attr)
        let contentWidth: CGFloat = 606
        answerTextView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: 40)
        answerTextView.textContainer?.containerSize = NSSize(width: contentWidth, height: .greatestFiniteMagnitude)
        if let layoutMgr = answerTextView.layoutManager, let container = answerTextView.textContainer {
            layoutMgr.ensureLayout(for: container)
            let usedHeight = ceil(layoutMgr.usedRect(for: container).height) + 8
            answerScrollHeightConstraint?.constant = min(max(usedHeight, 34), 195)
        } else {
            answerScrollHeightConstraint?.constant = 72
        }

        answerCardContainer.isHidden = false
        updateNewChatVisibility()
    }

    private func defaultPromptPlaceholder() -> String {
        if session.liveSession.isActive {
            return "🎙️ 静默语音监听中：直接说出指令自动执行（说“停止”可急停），也可直接打字"
        }
        if session.conversationHistory.isEmpty {
            return "输入指令操作 Mac，或点右侧「🎙️ 语音发令」免打字开口直接执行"
        }
        return "继续追问（已保留上文 \(session.conversationHistory.count) 轮上下文）· ⌘K 开启新对话"
    }

    private func updateNewChatVisibility() {
        let hasContext = !session.conversationHistory.isEmpty || !answerCardContainer.isHidden
        newChatButton.isHidden = !hasContext
        promptField.placeholderString = defaultPromptPlaceholder()
    }

    private func syncQuickModelSegment(with cfg: GeminiConfiguration) {
        if let idx = Self.quickPresetModels.firstIndex(where: { item in
            item.model.caseInsensitiveCompare(cfg.model) == .orderedSame
                && (item.forceOfficialGemini == (cfg.backend == .geminiAPI))
        }) {
            quickModelSegment.selectedSegment = idx
        } else if let fallbackIdx = Self.quickPresetModels.firstIndex(where: {
            $0.model.caseInsensitiveCompare(cfg.model) == .orderedSame
        }) {
            quickModelSegment.selectedSegment = fallbackIdx
        } else {
            quickModelSegment.selectedSegment = -1
        }
    }

    private func makeFixedLabel(_ text: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = .systemFont(ofSize: 12)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.widthAnchor.constraint(equalToConstant: 70).isActive = true
        return lbl
    }

    private func makeFormRow(label: String, control: NSView) -> NSStackView {
        let row = NSStackView(views: [makeFixedLabel(label), control])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func startPermissionMonitor() {
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissionBanner()
            }
        }
    }

    func refreshPermissionBanner() {
        let perms = PermissionHelper.currentStatus()
        let shouldHide = perms.allGranted
        let visibilityChanged = (permissionRow.isHidden != shouldHide)

        if !shouldHide {
            var missing: [String] = []
            if !perms.accessibilityGranted { missing.append("辅助功能") }
            if !perms.screenRecordingGranted { missing.append("屏幕录制") }
            permissionLabel.stringValue = "⚠️ 待授权: \(missing.joined(separator: " + "))"
        }
        permissionRow.isHidden = shouldHide

        if visibilityChanged {
            if shouldHide {
                session.warmUp()
            }
            resizePanelToFit()
        }
    }

    private func bindSession() {
        session.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] st in
                self?.updateStatusUI(st)
            }
            .store(in: &cancellables)

        session.$conversationHistory
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateNewChatVisibility()
            }
            .store(in: &cancellables)

        session.$latestTelemetry
            .receive(on: RunLoop.main)
            .sink { [weak self] t in
                guard let self else { return }
                if let t {
                    self.telemetryBadge.stringValue = String(
                        format: "TTFT %.0fms · 首动作 %.0fms",
                        t.ttftMs,
                        t.firstActionMs
                    )
                } else {
                    self.telemetryBadge.stringValue = ""
                }
            }
            .store(in: &cancellables)

        session.$actionLog
            .receive(on: RunLoop.main)
            .sink { [weak self] logs in
                guard let self else { return }
                if logs.isEmpty {
                    self.logLabel.stringValue = ""
                    self.logLabel.isHidden = true
                } else {
                    self.logLabel.stringValue = logs.suffix(2).joined(separator: "\n")
                    self.logLabel.isHidden = false
                }
                self.resizePanelToFit()
            }
            .store(in: &cancellables)

        // Bind Gemini Live full-duplex voice state & real-time transcripts
        session.liveSession.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] liveState in
                self?.updateLiveUI(liveState)
            }
            .store(in: &cancellables)

        session.liveSession.$liveUserTranscript
            .receive(on: RunLoop.main)
            .sink { [weak self] text in
                guard let self, self.session.liveSession.isActive else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    // Show live recognized speech right inside the input placeholder / status when not mid-step
                    if !self.isRunningTask {
                        self.statusLabel.stringValue = "🗣️ 识别到: \(trimmed)"
                    }
                }
            }
            .store(in: &cancellables)

        session.liveSession.$micLevel
            .receive(on: RunLoop.main)
            .sink { [weak self] level in
                guard let self, self.session.liveSession.isActive, !self.isRunningTask else { return }
                if case .listening = self.session.liveSession.state {
                    let bars = level > 0.35 ? "▂▅▇" : (level > 0.10 ? "▂▄" : "▁")
                    self.telemetryBadge.stringValue = self.session.liveSession.isMicMuted ? "🔇 已静音" : "🎙️ \(bars) 只听不说"
                }
            }
            .store(in: &cancellables)

        session.liveSession.$hasMicrophoneDevice
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.session.liveSession.isActive else { return }
                self.updateLiveUI(self.session.liveSession.state)
            }
            .store(in: &cancellables)

        session.liveSession.$isMicMuted
            .receive(on: RunLoop.main)
            .sink { [weak self] muted in
                self?.muteMicButton.title = muted ? "🔇" : "🎤"
            }
            .store(in: &cancellables)
    }

    private func updateLiveUI(_ liveState: GeminiLiveState) {
        let cfg = session.transceiver.currentConfiguration()
        switch liveState {
        case .disconnected:
            liveVoiceButton.title = "🎙️ 语音(⌥V)"
            liveVoiceButton.contentTintColor = nil
            muteMicButton.isHidden = true
            if !isRunningTask {
                telemetryBadge.stringValue = ""
            }
            updateStatusUI(session.status)

        case .connecting:
            liveVoiceButton.title = "⏹ 关语音"
            liveVoiceButton.contentTintColor = .systemOrange
            muteMicButton.isHidden = false
            if !isRunningTask {
                statusDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
                statusLabel.stringValue = "正在启动静默语音监听..."
            }

        case .listening:
            liveVoiceButton.title = "⏹ 关语音"
            liveVoiceButton.contentTintColor = .systemRed
            muteMicButton.isHidden = false
            if !isRunningTask {
                statusDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
                statusLabel.stringValue = "🎙️ 语音待命（只听不说）· 直接说指令 → 由 \(cfg.model) 静默执行"
                telemetryBadge.stringValue = "🎙️ ▁ 只听不说"
            }

        case .failed(let message):
            liveVoiceButton.title = "🎙️ 语音(⌥V)"
            liveVoiceButton.contentTintColor = nil
            muteMicButton.isHidden = true
            statusDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            statusLabel.stringValue = "语音启动失败 · 请查看下方提示"
            presentAnswerCard(title: "⚠️ 语音监听提示", accentColor: .systemRed, body: message)
        }
        promptField.placeholderString = defaultPromptPlaceholder()
        resizePanelToFit()
    }

    private func updateStatusUI(_ st: AgentRunStatus) {
        let cfg = session.transceiver.currentConfiguration()
        syncQuickModelSegment(with: cfg)

        switch st {
        case .idle:
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            if session.liveSession.isActive {
                statusLabel.stringValue = "🎙️ 全双工语音待命（只听不说·虚拟鼠标不抢手）· 直接说指令 → \(cfg.model)"
            } else {
                let turnTag = session.conversationHistory.isEmpty ? "" : " · 对话已记 \(session.conversationHistory.count) 轮"
                statusLabel.stringValue = "就绪 · \(cfg.model)\(turnTag) · 虚拟鼠标已启用 · 按 Esc 急停"
            }
            actionButton.title = "执行 ↵"

        case .running(let step, let detail):
            isRunningTask = true
            statusDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            statusLabel.stringValue = "Step \(step) [\(cfg.model)]: \(detail)"
            actionButton.title = "停止"

        case .waitingConfirmation(let q):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemYellow.cgColor
            statusLabel.stringValue = "已暂停，等待你的确认或补充说明"
            actionButton.title = "执行 ↵"
            presentAnswerCard(title: "⏸️ 等待确认", accentColor: .systemYellow, body: q)

        case .interrupted(let reason):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemPurple.cgColor
            statusLabel.stringValue = "已退让暂停: \(reason)"
            actionButton.title = "执行 ↵"

        case .completed(let summary):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemBlue.cgColor
            statusLabel.stringValue = "执行完毕 · \(cfg.model) · 可直接输入下一句继续追问"
            actionButton.title = "执行 ↵"
            presentAnswerCard(title: "💬 回答与执行结果", accentColor: .systemTeal, body: summary)

        case .failed(let msg):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            statusLabel.stringValue = "执行出错 · 请查看下方详情"
            actionButton.title = "执行 ↵"
            presentAnswerCard(title: "⚠️ 错误详情", accentColor: .systemRed, body: msg)
        }

        updateNewChatVisibility()
        resizePanelToFit()
    }

    private func resizePanelToFit() {
        rootEffectView.layoutSubtreeIfNeeded()
        let fitting = rootEffectView.fittingSize
        let targetHeight = max(84, fitting.height)
        var frame = panel.frame
        let deltaY = targetHeight - frame.height
        frame.size.width = 660
        frame.size.height = targetHeight
        frame.origin.y -= deltaY

        // Keep strictly clamped within `pinnedScreen` so it never drifts or jumps to a neighbor monitor
        if let screen = pinnedScreen {
            let vis = screen.visibleFrame
            frame.origin.x = min(max(frame.origin.x, vis.minX + 12), vis.maxX - frame.width - 12)
            frame.origin.y = min(max(frame.origin.y, vis.minY + 12), vis.maxY - frame.height - 12)
        }
        panel.setFrame(frame, display: true)
    }

    @objc private func onQuickModelSelected() {
        let idx = quickModelSegment.selectedSegment
        guard idx >= 0, idx < Self.quickPresetModels.count else { return }
        let preset = Self.quickPresetModels[idx]
        modelCombo.stringValue = preset.model

        var cfg = session.transceiver.currentConfiguration()
        cfg.model = preset.model
        if preset.forceOfficialGemini, !cfg.geminiLiveApiKey.isEmpty {
            cfg.backend = .geminiAPI
            if let bIdx = BackendMode.allCases.firstIndex(of: .geminiAPI) {
                backendPopup.selectItem(at: bIdx)
            }
        } else if !preset.forceOfficialGemini, !baseURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cfg.backend = .openAICompatible
            if let bIdx = BackendMode.allCases.firstIndex(of: .openAICompatible) {
                backendPopup.selectItem(at: bIdx)
            }
        }
        GeminiConfiguration.saveToUserDefaults(
            backend: cfg.backend,
            baseURL: cfg.baseURL,
            apiKey: cfg.apiKey,
            model: cfg.model,
            geminiLiveApiKey: cfg.geminiLiveApiKey,
            geminiLiveModel: cfg.geminiLiveModel
        )
        session.transceiver.updateConfiguration(cfg)
        session.warmUp()
        DiagnosticLog.info("Quick-switched model via HUD pill -> \(preset.model) (backend=\(cfg.backend.rawValue))")
        if !isRunningTask {
            statusLabel.stringValue = "已切换模型 → \(preset.model)"
        }
    }

    @objc private func onToggleLiveVoice() {
        if !settingsContainer.isHidden {
            persistSettings()
            settingsContainer.isHidden = true
        }
        if session.liveSession.isActive {
            session.toggleLiveVoiceSession()
        } else {
            let savedFrame = panel.frame
            panel.makeFirstResponder(nil)
            panel.resignKey()
            lockAndActivateTargetDisplay(preserveExistingLock: !session.conversationHistory.isEmpty)
            panel.setFrame(savedFrame, display: false)
            panel.orderFront(nil)
            session.toggleLiveVoiceSession()
        }
    }

    @objc private func onToggleMicMute() {
        session.liveSession.toggleMute()
    }

    @objc private func onNewConversationClicked() {
        if session.liveSession.isActive {
            session.liveSession.stop()
        }
        session.screenStream.setLockedDisplayID(nil)
        session.resetConversation()
        currentAnswerPlainText = ""
        answerCardContainer.isHidden = true
        promptField.stringValue = ""
        updateNewChatVisibility()
        updateStatusUI(.idle)
        focusPrompt()
    }

    @objc private func onCopyAnswerClicked() {
        guard !currentAnswerPlainText.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(currentAnswerPlainText, forType: .string)
        copyAnswerButton.title = "已复制 ✓"
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self?.copyAnswerButton.title = "📋 复制"
        }
    }

    @objc private func onDismissAnswerClicked() {
        answerCardContainer.isHidden = true
        updateNewChatVisibility()
        resizePanelToFit()
    }

    @objc private func onOpenMissingPermissionSettings() {
        PermissionHelper.promptAndOpenSettingsForMissingPermissions()
    }

    @objc private func onRevealAppInFinder() {
        PermissionHelper.revealCurrentAppInFinder()
    }

    @objc private func onResetAndRepromptPermissions() {
        PermissionHelper.resetTCCAndRelaunch()
    }

    @objc private func onBackendChanged() {
        resizePanelToFit()
    }

    @objc private func onPromptSubmit() {
        submitPrompt()
    }

    @objc private func onPrimaryActionClicked() {
        if isRunningTask {
            session.stop()
        } else {
            submitPrompt()
        }
    }

    @objc private func onToggleSettings() {
        settingsContainer.isHidden.toggle()
        resizePanelToFit()
    }

    @objc private func onHideClicked() {
        panel.orderOut(nil)
        restoreTargetAppFocus()
    }

    @objc private func onSaveSettings() {
        persistSettings()
        settingsContainer.isHidden = true
        updateStatusUI(session.status)
        resizePanelToFit()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if textView.hasMarkedText() {
                return false
            }
            submitPrompt()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if isRunningTask {
                session.stop()
            } else {
                panel.orderOut(nil)
                restoreTargetAppFocus()
            }
            return true
        }
        return false
    }

    private func restoreTargetAppFocus() {
        if let target = previousTargetApp, !target.isTerminated {
            target.activate()
        } else {
            NSApp.hide(nil)
        }
    }

    /// Locks capture & focus to the active target display:
    /// - Preserves an already-locked display across follow-up turns (e.g. Chrome on Display 3 while HUD sits on Display 2).
    /// - Otherwise locks to `previousTargetApp`'s display if visible, falling back to `pinnedScreen`.
    private func lockAndActivateTargetDisplay(preserveExistingLock: Bool) {
        if preserveExistingLock, let locked = session.screenStream.currentLockedDisplayID() {
            ScreenStream.activateTopWindowOnDisplay(locked)
            return
        }
        if let target = previousTargetApp,
           !target.isTerminated,
           let appDisp = ScreenStream.displayID(forPID: target.processIdentifier) {
            session.screenStream.setLockedDisplayID(appDisp)
            target.activate()
            return
        }
        if let screen = pinnedScreen,
           let screenNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let dispID = CGDirectDisplayID(screenNum.uint32Value)
            session.screenStream.setLockedDisplayID(dispID)
            ScreenStream.activateTopWindowOnDisplay(dispID)
        } else if let target = previousTargetApp, !target.isTerminated {
            target.activate()
        }
    }

    private func submitPrompt() {
        let text = promptField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        DiagnosticLog.info("UI submitPrompt triggered with text='\(text)'")
        guard !text.isEmpty else { return }
        if !settingsContainer.isHidden {
            persistSettings()
        }

        // Clear input box immediately so follow-up prompts don't require deleting previous text,
        // and collapse old answer card while the new turn runs.
        let isFollowUp = !session.conversationHistory.isEmpty
        promptField.stringValue = ""
        answerCardContainer.isHidden = true
        resizePanelToFit()

        let savedFrame = panel.frame
        panel.makeFirstResponder(nil)

        // Release key window status from our HUD panel so synthetic typing NEVER lands in our own promptField!
        panel.makeFirstResponder(nil)
        panel.resignKey()

        lockAndActivateTargetDisplay(preserveExistingLock: isFollowUp)

        // Re-assert exact saved screen coordinates so macOS display-focus switch never moves the panel!
        panel.setFrame(savedFrame, display: false)
        panel.orderFront(nil)
        session.startTask(goal: text)
    }

    private func persistSettings() {
        var cfg = session.transceiver.currentConfiguration()
        let selectedIdx = max(0, backendPopup.indexOfSelectedItem)
        cfg.backend = BackendMode.allCases[selectedIdx]
        cfg.baseURL = baseURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.apiKey = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        let model = modelCombo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty { cfg.model = model }

        let liveModel = liveModelCombo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !liveModel.isEmpty { cfg.geminiLiveModel = liveModel }
        let liveKey = liveApiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.geminiLiveApiKey = liveKey

        GeminiConfiguration.saveToUserDefaults(
            backend: cfg.backend,
            baseURL: cfg.baseURL,
            apiKey: cfg.apiKey,
            model: cfg.model,
            geminiLiveApiKey: cfg.geminiLiveApiKey,
            geminiLiveModel: cfg.geminiLiveModel
        )
        session.transceiver.updateConfiguration(cfg)
        syncQuickModelSegment(with: cfg)
        session.warmUp()
    }
}
