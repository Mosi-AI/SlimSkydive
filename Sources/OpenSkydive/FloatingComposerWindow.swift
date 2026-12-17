import AppKit
import Combine
import OpenSkydiveCore

private final class ComposerDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class FloatingComposerPanel: NSPanel {
    var onCommandK: (() -> Void)?

    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 670, height: 140),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .resizable],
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
        self.minSize = NSSize(width: 440, height: 84)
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
final class FloatingComposerController: NSObject, NSTextFieldDelegate, NSWindowDelegate, NSMenuDelegate {
    private static let preferredWidth: CGFloat = 660
    private static let preferredMinimumHeight: CGFloat = 160
    private static let screenMargin: CGFloat = 12
    private static let horizontalInset: CGFloat = 16
    private static let verticalInset: CGFloat = 14
    private static let answerInset: CGFloat = 11

    private static let quickPresetModels: [(label: String, model: String, forceOfficialGemini: Bool, tip: String)] = [
        ("⚡极速", "qwen3-vl-plus", false, "qwen3-vl-plus (~0.8s 首字，专精 0..1000 视觉点击坐标)"),
        ("🚀直连", "gemini-3.5-flash-lite", true, "Google 官方直连 gemini-3.5-flash-lite (~1.2s 首字，免中转延迟)"),
        ("🧠深度", "gpt-6.1-sol", false, "gpt-6.1-sol (适合复杂网页检索、多篇论文对比总结)")
    ]

    let panel: FloatingComposerPanel
    private let session: AgentSession
    private var cancellables: Set<AnyCancellable> = []

    private let chatSidebar: ChatSidebar
    private let chatToggle = NSButton()
    private var chatWidth: NSLayoutConstraint!
    private let rootEffectView = NSVisualEffectView()
    private let composerScrollView = NSScrollView()
    private let composerDocumentView = ComposerDocumentView()
    private let mainStack = NSStackView()
    private var stackWidthConstraint: NSLayoutConstraint?
    private var userResized = false
    private var updatingLayout = false
    private let statusDot = NSView()
    private let promptField = NSTextField()
    private let liveVoiceButton = NSButton()
    private let muteMicButton = NSButton()
    private let newChatButton = NSButton()
    private let actionButton = NSButton()
    private let guideButton = NSButton()
    private let gearButton = NSButton()
    private let closeButton = NSButton()

    private let statusLabel = NSTextField(labelWithString: "")
    private let workspaceButton = NSButton()
    private let quickModelSegment = NSSegmentedControl()
    private let telemetryBadge = NSTextField(labelWithString: "")

    private static let minimumAnswerHeight: CGFloat = 24
    private static let maximumAnswerHeight: CGFloat = 88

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
    private let effortPopup = NSPopUpButton()
    private let backendPopup = NSPopUpButton()
    private let baseURLRow = NSStackView()
    private let baseURLField = NSTextField()
    private let modelCombo = NSComboBox()
    private let apiKeyRow = NSStackView()
    private let apiKeyField = NSSecureTextField()
    private let voiceGate = NSPopUpButton()
    private let voiceBackend = NSPopUpButton()
    private let speechLanguage = NSPopUpButton()
    private let speechChunk = NSPopUpButton()
    private let speechThreads = NSPopUpButton()
    private let speechSilence = NSPopUpButton()
    private let modelProgress = NSProgressIndicator()
    private let modelStatus = NSTextField(labelWithString: "模型未加载")
    private let modelRowStatus = NSStackView()
    private let transcriptCard = PanelTranscriptBubble()
    private let timeline = ActivityTimelineView()
    private let traceDetail = NSTextField(wrappingLabelWithString: "")
    private let pauseTrace = NSButton()
    private let speechOptions = NSStackView()
    private let liveModelRow = NSStackView()
    private let liveKeyRow = NSStackView()
    private let liveModelCombo = NSComboBox()
    private let liveApiKeyField = NSSecureTextField()

    private var isRunningTask = false
    weak var previousTargetApp: NSRunningApplication?
    /// Screen where the user summoned the panel — locked so resizing or activating apps on other screens never teleports the HUD.
    private(set) var pinnedScreen: NSScreen?

    init(session: AgentSession) {
        self.chatSidebar = ChatSidebar(session: session)
        self.session = session
        self.panel = FloatingComposerPanel(contentView: rootEffectView)
        super.init()
        self.panel.onCommandK = { [weak self] in
            self?.onNewConversationClicked()
        }
        buildUI()
        panel.delegate = self
        bindSession()
        startPermissionMonitor()
    }

    func focusPrompt() {
        panel.makeFirstResponder(promptField)
    }

    func positionPanel(on screen: NSScreen?) {
        pinnedScreen = screen
        resizePanelToFit(centerAtTop: true)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        userResized = true
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: sender.frame.width, height: frameSize.height)
    }

    func windowDidResize(_ notification: Notification) {
        guard !updatingLayout else { return }
        resizePanelToFit()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        resizePanelToFit()
    }

    func windowDidMove(_ notification: Notification) {
        guard !updatingLayout else { return }
        pinnedScreen = panel.screen
    }

    func triggerVoiceToggleFromHotKey() {
        if !panel.isVisible {
            panel.orderFront(nil)
            onPanelVisibility?(true)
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
        promptField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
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

        guideButton.setButtonType(.pushOnPushOff)
        guideButton.title = "引导"
        guideButton.bezelStyle = .rounded
        guideButton.controlSize = .small
        guideButton.toolTip = "开启后只在屏幕上标注，点击和输入由你完成"
        guideButton.target = self
        guideButton.action = #selector(onGuideModeChanged)
        guideButton.setContentHuggingPriority(.required, for: .horizontal)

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
            guideButton,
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
        statusLabel.maximumNumberOfLines = 1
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
        telemetryBadge.lineBreakMode = .byTruncatingTail
        telemetryBadge.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        telemetryBadge.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        workspaceButton.title = "工作区 · 单屏 ▾"
        workspaceButton.bezelStyle = .rounded
        workspaceButton.controlSize = .small
        workspaceButton.toolTip = "选择 SlimSkydive 可以读取的显示器"
        workspaceButton.target = self
        workspaceButton.action = #selector(showWorkspaceMenu(_:))
        workspaceButton.setContentHuggingPriority(.required, for: .horizontal)
        workspaceButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let secondRow = NSStackView(views: [statusLabel, spacer, telemetryBadge, quickModelSegment, workspaceButton])
        secondRow.orientation = .horizontal
        secondRow.alignment = .centerY
        secondRow.spacing = 8

        // Multi-line Answer / Summary Card
        buildAnswerCard()

        // Automatic Permission Guide Bar (visible whenever Accessibility or Screen Recording is missing)
        permissionLabel.font = .systemFont(ofSize: 12, weight: .medium)
        permissionLabel.textColor = .systemOrange
        permissionLabel.lineBreakMode = .byTruncatingTail
        permissionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let promptPermBtn = NSButton(title: "去系统设置授权", target: self, action: #selector(onOpenMissingPermissionSettings))
        promptPermBtn.bezelStyle = .rounded
        promptPermBtn.controlSize = .small
        promptPermBtn.setContentHuggingPriority(.required, for: .horizontal)

        let revealAppBtn = NSButton(title: "📂 Finder定位App(直接拖入)", target: self, action: #selector(onRevealAppInFinder))
        revealAppBtn.bezelStyle = .rounded
        revealAppBtn.controlSize = .small
        revealAppBtn.toolTip = "在 Finder 中高亮选中 SlimSkydive.app，可直接拖进系统设置列表"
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
        effortPopup.addItems(withTitles: ReasoningEffort.allCases.map(\.rawValue))
        effortPopup.target = self
        effortPopup.action = #selector(onEffortChanged)
        effortPopup.controlSize = .small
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

        let modelRow = NSStackView(views: [makeFixedLabel("文本模型:"), modelCombo, NSTextField(labelWithString: "推理强度"), effortPopup, saveBtn])
        modelRow.orientation = .horizontal
        modelRow.spacing = 8

        liveModelCombo.addItems(withObjectValues: GeminiConfiguration.presetLiveModels)
        liveModelCombo.stringValue = cfg.geminiLiveModel
        liveModelCombo.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        liveModelCombo.completes = true

        liveApiKeyField.placeholderString = "Google 官方 GEMINI_API_KEY (用于 🎙️ Live WebSocket)"
        liveApiKeyField.stringValue = cfg.geminiLiveApiKey
        liveApiKeyField.font = .systemFont(ofSize: 12)

        for field in [baseURLField, apiKeyField, modelCombo, liveModelCombo, liveApiKeyField] {
            field.usesSingleLineMode = true
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        liveModelRow.addArrangedSubview(makeFixedLabel("Live 模型:"))
        liveModelRow.addArrangedSubview(liveModelCombo)
        liveModelRow.orientation = .horizontal
        liveModelRow.spacing = 8
        liveModelRow.translatesAutoresizingMaskIntoConstraints = false

        liveKeyRow.addArrangedSubview(makeFixedLabel("Live Key:"))
        liveKeyRow.addArrangedSubview(liveApiKeyField)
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

        let rows: [NSView] = [
            topRow,
            secondRow,
            buildVoiceSettingsRow(),
            speechOptions,
            buildModelStatus(),
            transcriptCard,
            answerCardContainer,
            buildTimeline(),
            permissionRow,
            logLabel,
            settingsContainer
        ]
        rows.forEach { mainStack.addArrangedSubview($0) }
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 9
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        composerScrollView.drawsBackground = false
        composerScrollView.hasVerticalScroller = true
        composerScrollView.scrollerStyle = .overlay
        composerScrollView.autohidesScrollers = true
        composerScrollView.translatesAutoresizingMaskIntoConstraints = false
        composerScrollView.documentView = composerDocumentView
        composerDocumentView.addSubview(mainStack)
        rootEffectView.addSubview(composerScrollView)
        rootEffectView.addSubview(chatSidebar)
        chatSidebar.translatesAutoresizingMaskIntoConstraints = false
        chatWidth = chatSidebar.widthAnchor.constraint(equalToConstant: 310)

        let stackWidth = mainStack.widthAnchor.constraint(equalToConstant: Self.preferredWidth - 2 * Self.horizontalInset)
        stackWidthConstraint = stackWidth
        NSLayoutConstraint.activate([
            composerScrollView.topAnchor.constraint(equalTo: rootEffectView.topAnchor),
            composerScrollView.bottomAnchor.constraint(equalTo: rootEffectView.bottomAnchor),
            composerScrollView.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor),
            composerScrollView.trailingAnchor.constraint(equalTo: chatSidebar.leadingAnchor),
            chatSidebar.trailingAnchor.constraint(equalTo: rootEffectView.trailingAnchor),
            chatSidebar.topAnchor.constraint(equalTo: rootEffectView.topAnchor),
            chatSidebar.bottomAnchor.constraint(equalTo: rootEffectView.bottomAnchor),
            chatWidth,
            mainStack.topAnchor.constraint(equalTo: composerDocumentView.topAnchor, constant: Self.verticalInset),
            mainStack.leadingAnchor.constraint(equalTo: composerDocumentView.leadingAnchor, constant: Self.horizontalInset),
            stackWidth,
            topRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
            topRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            secondRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            transcriptCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            timeline.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            traceDetail.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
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

    private func buildModelStatus() -> NSView {
        modelProgress.style = .bar
        modelProgress.isIndeterminate = false
        modelProgress.minValue = 0
        modelProgress.maxValue = 4
        modelProgress.controlSize = .small
        modelProgress.widthAnchor.constraint(equalToConstant: 90).isActive = true
        modelRowStatus.orientation = .horizontal
        modelRowStatus.spacing = 8
        modelRowStatus.addArrangedSubview(modelProgress)
        modelRowStatus.addArrangedSubview(modelStatus)
        return modelRowStatus
    }

    private func buildTimeline() -> NSView {
        let title = NSTextField(labelWithString: "执行时间线")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        let scale = NSTextField(labelWithString: "最近 30 秒 · 每格 250 ms")
        scale.font = .systemFont(ofSize: 11)
        scale.textColor = .secondaryLabelColor
        pauseTrace.title = "暂停"
        pauseTrace.bezelStyle = .rounded
        pauseTrace.controlSize = .small
        pauseTrace.target = self
        pauseTrace.action = #selector(toggleTrace)
        let header = NSStackView(views: [title, scale, pauseTrace])
        header.orientation = .horizontal
        header.spacing = 9
        traceDetail.font = .systemFont(ofSize: 11)
        traceDetail.stringValue = "点击时间格查看同期活动"
        timeline.onInspect = { [weak self] detail in
            self?.pauseTrace.title = "继续"
            self?.traceDetail.stringValue = detail
            self?.resizePanelToFit()
        }
        let group = NSStackView(views: [header, timeline, traceDetail])
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 3
        return group
    }

    @objc private func toggleTrace() {
        timeline.frozen.toggle()
        pauseTrace.title = timeline.frozen ? "继续" : "暂停"
        traceDetail.stringValue = timeline.frozen ? "已暂停 · 点击时间格查看同期活动" : "点击时间格查看同期活动"
        resizePanelToFit()
    }

    private func buildVoiceSettingsRow() -> NSStackView {
        let settings = VoiceInputSettings()
        voiceBackend.addItems(withTitles: ["Gemini Live", "本地 Nemotron"])
        voiceBackend.selectItem(at: settings.local ? 1 : 0)
        speechLanguage.addItems(withTitles: ["中文", "英语", "自动"])
        speechLanguage.selectItem(at: VoiceInputSettings.languages.firstIndex(of: settings.language) ?? 0)
        speechChunk.addItems(withTitles: VoiceInputSettings.chunkSizes.map(String.init))
        speechChunk.selectItem(withTitle: String(settings.chunkMS))
        speechThreads.addItems(withTitles: VoiceInputSettings.threadCounts.map(String.init))
        speechThreads.selectItem(withTitle: String(settings.threads))
        speechSilence.addItems(withTitles: VoiceInputSettings.silenceIntervals.map(String.init))
        speechSilence.selectItem(withTitle: String(settings.silenceMS))
        for control in [voiceBackend, speechLanguage, speechChunk, speechThreads, speechSilence] {
            control.controlSize = .small
            control.target = self
            control.action = #selector(voiceSettingsChanged)
        }
        for (title, control) in [("语言", speechLanguage), ("模型分块(ms)", speechChunk), ("线程", speechThreads), ("句末静音(ms)", speechSilence)] {
            speechOptions.addArrangedSubview(NSTextField(labelWithString: title))
            speechOptions.addArrangedSubview(control)
        }
        speechOptions.orientation = .horizontal
        speechOptions.spacing = 5
        setVoiceRowsVisible(local: settings.local)
        chatToggle.title = "收起对话"
        chatToggle.bezelStyle = .rounded
        chatToggle.controlSize = .small
        chatToggle.target = self
        chatToggle.action = #selector(toggleChatSidebar)
        voiceGate.addItems(withTitles: VoiceGateMode.allCases.map(\.rawValue))
        voiceGate.selectItem(withTitle: session.liveSession.gateMode.rawValue)
        voiceGate.controlSize = .small
        voiceGate.target = self
        voiceGate.action = #selector(voiceGateChanged)
        let row = NSStackView(views: [NSTextField(labelWithString: "语音输入"), voiceBackend,
                                     NSTextField(labelWithString: "指令判定"), voiceGate, chatToggle])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    @objc private func voiceGateChanged() {
        guard let title = voiceGate.titleOfSelectedItem, let mode = VoiceGateMode(rawValue: title) else { return }
        VoiceGateMode.saved = mode
        session.liveSession.gateMode = mode
    }

    @objc private func toggleChatSidebar() {
        chatSidebar.isHidden.toggle()
        chatToggle.title = chatSidebar.isHidden ? "展开对话" : "收起对话"
        resizePanelToFit()
    }

    private func setVoiceRowsVisible(local: Bool) {
        liveModelRow.isHidden = local
        liveKeyRow.isHidden = local
        speechOptions.isHidden = !local
        modelRowStatus.isHidden = !local
    }

    @objc private func voiceSettingsChanged() {
        var settings = VoiceInputSettings()
        settings.local = voiceBackend.indexOfSelectedItem == 1
        settings.language = VoiceInputSettings.languages[speechLanguage.indexOfSelectedItem]
        settings.chunkMS = VoiceInputSettings.chunkSizes[speechChunk.indexOfSelectedItem]
        settings.threads = VoiceInputSettings.threadCounts[speechThreads.indexOfSelectedItem]
        settings.silenceMS = VoiceInputSettings.silenceIntervals[speechSilence.indexOfSelectedItem]
        settings.save()
        setVoiceRowsVisible(local: settings.local)
        session.restartActiveVoiceInput()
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

        let heightConstraint = answerScrollView.heightAnchor.constraint(equalToConstant: Self.minimumAnswerHeight)
        self.answerScrollHeightConstraint = heightConstraint

        let cardStack = NSStackView(views: [headerRow, answerScrollView])
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 3
        cardStack.translatesAutoresizingMaskIntoConstraints = false

        answerCardContainer.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: answerCardContainer.topAnchor, constant: 5),
            cardStack.bottomAnchor.constraint(equalTo: answerCardContainer.bottomAnchor, constant: -5),
            cardStack.leadingAnchor.constraint(equalTo: answerCardContainer.leadingAnchor, constant: Self.answerInset),
            cardStack.trailingAnchor.constraint(equalTo: answerCardContainer.trailingAnchor, constant: -Self.answerInset),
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
        para.lineBreakMode = .byWordWrapping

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
        answerTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        answerCardContainer.isHidden = false
        updateNewChatVisibility()
    }

    private func resizeAnswer(to width: CGFloat) {
        let contentWidth = max(1, width - 2 * Self.answerInset)
        answerTextView.setFrameSize(NSSize(width: contentWidth, height: answerTextView.frame.height))
        if let layoutMgr = answerTextView.layoutManager, let container = answerTextView.textContainer {
            layoutMgr.ensureLayout(for: container)
            let usedHeight = ceil(layoutMgr.usedRect(for: container).height) + 8
            answerScrollHeightConstraint?.constant = min(max(usedHeight, Self.minimumAnswerHeight), Self.maximumAnswerHeight)
        } else {
            answerScrollHeightConstraint?.constant = Self.minimumAnswerHeight
        }

    }

    private func defaultPromptPlaceholder() -> String {
        if session.taskMode == .guide {
            return "输入想学的操作，例如「圈出导出按钮」"
        }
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
        effortPopup.selectItem(withTitle: cfg.reasoningEffort.rawValue)
        effortPopup.isEnabled = cfg.supportsOpenAIReasoning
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

        let voice = session.liveSession
        voice.$loadStage.combineLatest(voice.$loadMessage, voice.$state)
            .receive(on: RunLoop.main)
            .sink { [weak self] stage, message, state in
                guard let self else { return }
                self.modelProgress.doubleValue = Double(stage)
                if case .failed(let reason) = state {
                    self.modelStatus.stringValue = "语音启动失败"
                    self.modelStatus.toolTip = reason
                } else {
                    self.modelStatus.stringValue = "\(stage)/4 · \(message)"
                    self.modelStatus.toolTip = nil
                }
            }
            .store(in: &cancellables)

        voice.$liveUserTranscript.combineLatest(voice.$finalTranscript, voice.$state, voice.$isMicMuted)
            .receive(on: RunLoop.main)
            .sink { [weak self] partial, final, state, muted in
                guard let self else { return }
                self.transcriptCard.update(partial: partial, final: final, state: state, muted: muted)
                self.resizePanelToFit()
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
        workspaceButton.title = session.workspaceDisplayIDs.isEmpty ? "工作区 · 单屏 ▾" : "工作区 · 双屏 ▾"
        guideButton.state = session.taskMode == .guide ? .on : .off

        switch st {
        case .idle:
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            if session.taskMode == .guide {
                statusLabel.stringValue = "引导模式 · 屏幕批注"
            } else if session.liveSession.isActive {
                statusLabel.stringValue = "🎙️ 全双工语音待命（只听不说·虚拟鼠标不抢手）· 直接说指令 → \(cfg.model)"
            } else {
                let turnTag = session.conversationHistory.isEmpty ? "" : " · 对话已记 \(session.conversationHistory.count) 轮"
                statusLabel.stringValue = "就绪 · \(cfg.model)\(turnTag) · 虚拟鼠标已启用 · 按 Esc 急停"
            }
            actionButton.title = session.taskMode == .guide ? "开始 ↵" : "执行 ↵"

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

        case .waitingForGuidanceStep(let instruction):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemTeal.cgColor
            statusLabel.stringValue = "操作完成后点击「下一步」"
            actionButton.title = "下一步 ↵"
            presentAnswerCard(title: "屏幕引导", accentColor: .systemTeal, body: instruction)

        case .interrupted(let reason):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemPurple.cgColor
            statusLabel.stringValue = "已退让暂停: \(reason)"
            actionButton.title = session.taskMode == .guide ? "开始 ↵" : "执行 ↵"

        case .completed(let summary):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemBlue.cgColor
            statusLabel.stringValue = session.taskMode == .guide ? "引导完成" : "执行完毕 · \(cfg.model) · 可直接输入下一句继续追问"
            actionButton.title = session.taskMode == .guide ? "开始 ↵" : "执行 ↵"
            presentAnswerCard(title: "💬 回答与执行结果", accentColor: .systemTeal, body: summary)

        case .failed(let msg):
            isRunningTask = false
            statusDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            statusLabel.stringValue = "执行出错 · 请查看下方详情"
            actionButton.title = session.taskMode == .guide ? "开始 ↵" : "执行 ↵"
            presentAnswerCard(title: "⚠️ 错误详情", accentColor: .systemRed, body: msg)
        }

        updateNewChatVisibility()
        resizePanelToFit()
    }

    private func resizePanelToFit(centerAtTop: Bool = false) {
        resizePanelToFit(in: (pinnedScreen ?? panel.screen ?? NSScreen.main)?.visibleFrame, centerAtTop: centerAtTop)
    }

    private func resizePanelToFit(in visibleFrame: NSRect?, centerAtTop: Bool) {
        guard let stackWidthConstraint, !updatingLayout else { return }
        updatingLayout = true
        defer { updatingLayout = false }
        let available = visibleFrame?.insetBy(dx: Self.screenMargin, dy: Self.screenMargin)
        let space = available?.width ?? 970
        let side = chatSidebar.isHidden ? 0 : min(310, floor(space * 0.32))
        chatWidth.constant = side
        let width = min(Self.preferredWidth + side, space)
        let mainWidth = width - side
        let documentWidth = max(mainWidth, min(Self.preferredWidth, space))
        composerScrollView.hasHorizontalScroller = documentWidth > mainWidth
        let stackWidth = max(1, documentWidth - 2 * Self.horizontalInset)
        stackWidthConstraint.constant = stackWidth
        if !answerCardContainer.isHidden { resizeAnswer(to: stackWidth) }

        var contentHeight = max(84, ceil(mainStack.fittingSize.height) + 2 * Self.verticalInset)
        let preferredHeight = userResized ? panel.frame.height : max(Self.preferredMinimumHeight, contentHeight)
        let height = min(preferredHeight, available?.height ?? preferredHeight)
        // Shrink the preview when needed in a manually resized panel.
        if userResized, !answerCardContainer.isHidden, let answerScrollHeightConstraint {
            let otherContentHeight = contentHeight - answerScrollHeightConstraint.constant
            answerScrollHeightConstraint.constant = min(answerScrollHeightConstraint.constant, max(Self.minimumAnswerHeight, height - otherContentHeight))
            contentHeight = max(84, ceil(mainStack.fittingSize.height) + 2 * Self.verticalInset)
        }
        let oldFrame = panel.frame
        var frame = NSRect(x: oldFrame.midX - width / 2, y: oldFrame.maxY - height, width: width, height: height)
        if let available {
            if centerAtTop {
                frame.origin = NSPoint(x: available.midX - width / 2, y: available.maxY - height - 48)
            }
            frame.origin.x = min(max(frame.minX, available.minX), available.maxX - width)
            frame.origin.y = min(max(frame.minY, available.minY), available.maxY - height)
        }
        composerDocumentView.setFrameSize(NSSize(width: documentWidth, height: contentHeight))
        if !panel.inLiveResize, frame != oldFrame { panel.setFrame(frame, display: true) }
        rootEffectView.layoutSubtreeIfNeeded()
    }

    func makeWorkspaceMenu() -> NSMenu {
        let menu = NSMenu(title: "工作区")
        menu.delegate = self
        menuNeedsUpdate(menu)
        return menu
    }

    @objc private func showWorkspaceMenu(_ sender: NSButton) {
        makeWorkspaceMenu().popUp(positioning: nil, at: .zero, in: sender)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let displayKey = NSDeviceDescriptionKey("NSScreenNumber")
        let displays = NSScreen.screens.compactMap { screen -> (id: CGDirectDisplayID, name: String)? in
            guard let id = (screen.deviceDescription[displayKey] as? NSNumber)?.uint32Value,
                  CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0 else { return nil }
            return (id, screen.localizedName)
        }

        menu.removeAllItems()
        let selected = session.workspaceDisplayIDs
        func addChoice(_ title: String, displays ids: [CGDirectDisplayID]) {
            let item = menu.addItem(withTitle: title, action: #selector(selectWorkspace(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ids
            item.state = ids == selected ? .on : .off
        }

        addChoice("单屏", displays: [])
        for (index, first) in displays.enumerated() {
            for (otherIndex, second) in displays.enumerated() where otherIndex > index {
                addChoice("双屏 · \(index + 1) \(first.name) + \(otherIndex + 1) \(second.name)",
                          displays: [first.id, second.id])
            }
        }

        if displays.count < 2 {
            let hint = menu.addItem(withTitle: "双屏需要两块扩展显示器", action: nil, keyEquivalent: "")
            hint.isEnabled = false
        }
    }

    @objc private func selectWorkspace(_ sender: NSMenuItem) {
        guard let ids = sender.representedObject as? [CGDirectDisplayID] else { return }
        if ids.count == 2 {
            session.selectWorkspace(first: ids[0], second: ids[1])
        } else {
            session.resetConversation()
        }
        currentAnswerPlainText = ""
        answerCardContainer.isHidden = true
        updateStatusUI(session.status)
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
        syncQuickModelSegment(with: cfg)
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
            onPanelVisibility?(true)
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
        session.clearAnnotations()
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

    @objc private func onEffortChanged() {
        guard let title = effortPopup.titleOfSelectedItem, let effort = ReasoningEffort(rawValue: title) else { return }
        var cfg = session.transceiver.currentConfiguration()
        cfg.saveReasoningEffort(effort)
        session.transceiver.updateConfiguration(cfg)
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

    @objc private func onGuideModeChanged() {
        session.setTaskMode(guideButton.state == .on ? .guide : .control)
        answerCardContainer.isHidden = true
        currentAnswerPlainText = ""
        updateStatusUI(session.status)
        focusPrompt()
    }

    @objc private func onToggleSettings() {
        settingsContainer.isHidden.toggle()
        resizePanelToFit()
    }

    @objc private func onHideClicked() {
        hidePanel()
        restoreTargetAppFocus()
    }

    var onPanelVisibility: ((Bool) -> Void)?

    func hidePanel() {
        if session.taskMode == .guide {
            session.stop()
        } else {
            session.clearAnnotations()
        }
        panel.resignKey()
        panel.orderOut(nil)
        onPanelVisibility?(false)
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
            if isRunningTask || session.taskMode == .guide {
                session.stop()
            } else {
                onHideClicked()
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
        if !session.workspaceDisplayIDs.isEmpty { return }
        let shouldActivate = session.taskMode == .control
        if preserveExistingLock, let locked = session.screenStream.currentLockedDisplayID() {
            if shouldActivate { ScreenStream.activateTopWindowOnDisplay(locked) }
            return
        }
        if let target = previousTargetApp,
           !target.isTerminated,
           let appDisp = ScreenStream.displayID(forPID: target.processIdentifier) {
            session.screenStream.setLockedDisplayID(appDisp)
            if shouldActivate { target.activate() }
            return
        }
        if let screen = pinnedScreen,
           let screenNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let dispID = CGDirectDisplayID(screenNum.uint32Value)
            session.screenStream.setLockedDisplayID(dispID)
            if shouldActivate { ScreenStream.activateTopWindowOnDisplay(dispID) }
        } else if shouldActivate, let target = previousTargetApp, !target.isTerminated {
            target.activate()
        }
    }

    private func submitPrompt() {
        let text = promptField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        DiagnosticLog.info("UI submitPrompt triggered with text='\(text)'")
        let continuing: Bool
        if case .waitingForGuidanceStep = session.status {
            continuing = text.isEmpty
        } else {
            continuing = false
        }
        guard !text.isEmpty || continuing else { return }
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
        onPanelVisibility?(true)
        if continuing {
            session.continueGuidance()
        } else {
            session.startTask(goal: text)
        }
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
