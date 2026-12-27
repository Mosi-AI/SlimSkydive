import AppKit
import Foundation
import SlimSkydiveCore

struct PendingGuardrail: Sendable {
    let traceID: UUID?
    let turnStartedClock: ContinuousClock.Instant
    let step: AgentStep
    let remainingSteps: [AgentStep]
    let planStatusAfterBatch: PlanStatus
    let reason: String
    let narration: String
    let ticket: ActionGate.Ticket
    let geometry: CaptureGeometry
    let uiContext: UIContextSnapshot?
    let highlightBox: OverlayAnnotation?
}

private struct StreamedStepOutcome: Sendable {
    let step: AgentStep
    let receipt: String
    let actuatedPoint: NormalizedPoint?
    let durationMs: Double
    let preStepTopology: WindowTopologyFingerprint?
}

private enum UtteranceArbitrationMode {
    case undecided
    case preempting
    case appendingInParallel
}

/// Thin `@MainActor` Session & Subsystem Bridge (`v0.8`):
/// - Delegates turn lifecycle, generation fencing, FIFO follow-up queueing, and anti-oscillation loop breaking
///   to the pure value-type `TurnStateMachine` & `GoalLedger` (`SlimSkydiveCore`).
/// - Delegates speculative preflight & intra-utterance co-speech clause pipelining to `DuplexVoiceCoordinator`.
/// - Enforces intra-batch `WindowTopologyFingerprint` modal/window mutation fencing and spatial `SafetyPolicy`.
struct HUDReply: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let text: String
    let isWarning: Bool
}

@MainActor
final class SessionController: ObservableObject {
    // MARK: - Published HUD State

    @Published var draftText = ""
    @Published var statusMessage = "点击「开启实时协作」启动主屏观察与持续语音监听，也可直接在下方输入框打字。"
    @Published private(set) var readingReply: HUDReply?
    @Published var provider: ProviderKind = .deepSeek
    @Published var modelName = ""
    @Published var customBaseURL = ""
    @Published var reasoningEffort: ReasoningEffort = .none
    @Published var executionMode: ExecutionMode = .copilot
    @Published var autoApproveConfirmations = true
    @Published var englishSpeech = false
    @Published var voiceProcessingAEC = false
    @Published var speculativeFullDuplex = false
    @Published var pendingFullDuplexPrompt = false
    @Published private(set) var maxTurnsPerInstruction: Int

    @Published var useScreen = true
    @Published private(set) var isSessionActive = false
    @Published private(set) var isVoiceEnabled = false
    @Published private(set) var isVoiceListening = false
    @Published private(set) var audioLevel: Double?
    @Published private(set) var speechFrozen = false
    @Published private(set) var heardTranscript = ""
    @Published private(set) var lastActionReceipt = ""
    @Published private(set) var isWorking = false
    @Published private(set) var observedFrameCount: UInt64 = 0
    @Published private(set) var frontmostAppName: String = "主屏工作区"
    @Published private(set) var pendingGuardrail: PendingGuardrail?
    @Published private(set) var continuousWatchEnabled = false
    @Published var isHUDTextExpanded = false
    @Published var focusTrigger = 0

    let debugTrace = DebugTraceStore()

    // MARK: - Subsystems & Deterministic State Machine

    private let defaults: UserDefaults
    private let planner: any PlannerService
    private let axInspector = AXInspector()
    private lazy var worldStateCache = WorldStateCache(axInspector: axInspector)
    private let arbiterBox = Latest<InputArbiter>()
    let canopy = CanopyOverlay()
    let gate = ActionGate()

    private lazy var actuator: DesktopActuator = {
        let box = arbiterBox
        return DesktopActuator(
            axInspector: axInspector,
            showPointer: { [weak self] pt, geo, ripple in
                self?.canopy.showPointer(at: pt, geometry: geo, ripple: ripple)
            },
            defocusHUD: { [weak self] in
                self?.onDefocusHUD?()
            },
            notifySyntheticPointer: { pt in
                box.load()?.recordSyntheticPointerMotion(to: pt)
            }
        )
    }()

    private lazy var duplexCoordinator = DuplexVoiceCoordinator(
        planner: planner,
        actuator: actuator,
        worldStateCache: worldStateCache,
        gate: gate,
        debugTrace: debugTrace
    )

    private var stateMachine = TurnStateMachine()

    private var inputArbiter: InputArbiter?
    private var screenStream: PrimaryScreenStream?
    private var screenTask: Task<Void, Never>?
    private var voiceTask: Task<Void, Never>?
    private var audioWatchdogTask: Task<Void, Never>?
    private var turnTask: Task<Void, Never>?
    private var waitFallbackTask: Task<Void, Never>?
    private var readingReplyAutoDismissTask: Task<Void, Never>?
    private var appActivationObserver: Any?

    private var sessionToken = UUID()
    private var voiceToken = UUID()
    private var activeUtteranceID: UUID?
    private var lastAudioTimestamp = ContinuousClock.now
    private var statusBeforeFreeze: String?

    private var timeline = ConversationTimeline()
    private var latestFrame: LiveScreenFrame?
    private var referenceFrame: LiveScreenFrame?
    private var pendingTemporalOutcome: TemporalObservationOutcome?
    private var pendingZoomOutcome: (roi: NormalizedRect, jpeg: Data, report: String)?
    private var forceFreshPerceptionNextTurn = false
    /// Genuine multi-turn `messages[]` memory for the active task thread (Option A: only `N - 1` keeps a compact `672×378` thumbnail).
    private var activeTaskHistory: [AgentHistoryTurn] = []
    private struct PendingCausalDiff {
        let uiContext: UIContextSnapshot?
        let signature: LumaSignature?
        let receipts: [String]
        let isReadOnly: Bool
    }
    private var pendingCausalDiff: PendingCausalDiff?
    private var currentTurnHistoryUserText: String = ""
    private var currentTurnHistoryThumbnail: Data?
    private var currentTurnAssistantRawJSON: String = ""
    private var currentTurnActionToolCalls: [ToolRegistry.RawToolCall] = []
    private var currentTurnToolInteractions: [ToolInteractionHistoryItem] = []
    private var currentTurnHasSemanticDiff: Bool = false
    private var pendingWorkspaceReceipts: [String] = []
    private var currentTurnWasAppendOnlyNative: Bool = false
    private var lastHistoryGoalText: String = ""
    private var stagnationTracker = RuntimeStagnationTracker()
    private var reviewCoordinator = StagedReviewCoordinator()
    private var loopGuardRecoveriesUsed: Int = 0
    private var totalLoopRecoveriesUsed: Int = 0
    private var elevatedEffortTurnsRemaining: Int = 0
    private let guiOnlyMode = CommandLine.arguments.contains("--gui-only")
    private var lastTurnRepairDefects: String?
    private var continuousWatchTask: Task<Void, Never>?
    private var continuousWatchHandledUpToMs: Int = 0
    private var isAutomatedWatchTask: Bool = false
    private var currentBatchObservedDynamicMotion: Bool = false
    /// Monotonic causal watermark in `PrimaryScreenStream.currentElapsedMs()`:
    /// advanced ONLY by real mutating UI actions or completed lateral-motion observations (never by `wait`, `zoom`, or LLM latency),
    /// ensuring `observe` never discards opening reveal frames sitting in the 30s rolling ring buffer.
    private var causalEpisodeFloorMs: Int = 0
    private var pendingSpeechTimings: (speechMs: Double, endpointMs: Double)?
    private var activeTraceID: UUID?
    private var postActionWakeContinuation: CheckedContinuation<Void, Never>?
    private var postActionWakeBaselineSignature: LumaSignature?
    private let awaitingPostActionLumaFlag = Latest<Bool>(false)
    private let activeStreamedStepCanceller = Latest<@Sendable () -> Void>()
    private var preBatchSignature: LumaSignature?
    private var preBatchWatermark: FrameWatermark?
    private var goalInitialFullScreen: Bool?
    private var hasLoggedFirstFrame = false
    private var lastActuatedPoint: NormalizedPoint?
    private var utteranceArbitrationMode: UtteranceArbitrationMode = .undecided

    var onHUDFrameProvider: (() -> CGRect)?
    var onDefocusHUD: (() -> Void)?
    var onSetHUDClickThrough: ((Bool) -> Void)?

    private func setActuationPassthrough(_ active: Bool) {
        inputArbiter?.setActivelyInjecting(active)
        onSetHUDClickThrough?(active)
    }

    private var hasInterruptibleWork: Bool {
        stateMachine.phase.isActivelyWorking
            || stateMachine.phase.isAwaitingVisualChange
            || pendingGuardrail != nil
            || duplexCoordinator.hasActiveCoSpeechOrCommitted
    }

    private func syncPhaseToPublishedUI() {
        let working = stateMachine.phase.isActivelyWorking
        if isWorking != working {
            isWorking = working
        }
    }

    private func makeDuplexEnv() -> DuplexVoiceCoordinator.ExecutionEnv {
        let geo = PrimaryScreen.currentGeometry() ?? PrimaryScreen.fallbackGeometry()
        let hudNorm = (onHUDFrameProvider?()).flatMap { geo.toNormalized($0) }
        return DuplexVoiceCoordinator.ExecutionEnv(
            useScreen: useScreen,
            geometry: geo,
            hudNormRect: hudNorm,
            screenStream: screenStream,
            fallbackFrame: latestFrame,
            lastActuatedPoint: lastActuatedPoint,
            provider: provider,
            modelName: modelName,
            effort: reasoningEffort,
            customBaseURL: customBaseURL,
            executionMode: executionMode,
            timeline: timeline,
            activeTaskThread: stateMachine.ledger.thread
        )
    }

    init(
        planner: any PlannerService = ModelRouter(),
        defaults: UserDefaults = .standard
    ) {
        self.planner = planner
        self.defaults = defaults
        self.maxTurnsPerInstruction = defaults.object(forKey: "maxTurnsPerInstruction") as? Int ?? 20
        let initialProvider = ProviderKind(rawValue: defaults.string(forKey: "provider") ?? "") ?? .deepSeek
        self.provider = initialProvider
        self.reasoningEffort = ReasoningEffort(rawValue: defaults.string(forKey: "reasoningEffort") ?? "") ?? initialProvider.defaultEffort
        self.executionMode = ExecutionMode(rawValue: defaults.string(forKey: "executionMode") ?? "") ?? .copilot
        self.autoApproveConfirmations = (defaults.object(forKey: "autoApproveConfirmations") as? Bool) ?? true
        self.englishSpeech = defaults.bool(forKey: "englishSpeech")
        self.voiceProcessingAEC = defaults.bool(forKey: "voiceProcessingAEC")
        self.speculativeFullDuplex = (defaults.object(forKey: "fullDuplexExperimental") as? Bool) ?? false
        self.modelName = defaults.string(forKey: "model." + self.provider.id) ?? self.provider.suggestedModel
        self.customBaseURL = defaults.string(forKey: "baseURL." + self.provider.id) ?? self.provider.defaultBaseURL

        let inspector = self.axInspector
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            inspector.recordExternalFrontApp(pid: front.processIdentifier)
        }
        self.appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.processIdentifier != getpid()
            else { return }
            let pid = app.processIdentifier
            let name = app.localizedName ?? "主屏应用"
            Task { @MainActor [weak self] in
                guard let self else { return }
                let geo = PrimaryScreen.currentGeometry() ?? PrimaryScreen.fallbackGeometry()
                // Strict Primary-Display Isolation: ignore focus switches onto Secondary-Monitor apps
                // so clicking an IDE/chat window on Monitor 2/3 never hijacks Primary-Display observation or hotkeys!
                guard inspector.appHasOnScreenPrimaryWindow(pid: pid, geometry: geo) else {
                    return
                }
                inspector.recordExternalFrontApp(pid: pid)
                self.frontmostAppName = name
                if self.isSessionActive && self.useScreen {
                    let cache = self.worldStateCache
                    let stream = self.screenStream
                    let fallback = self.latestFrame
                    let hudNorm = (self.onHUDFrameProvider?()).flatMap { geo.toNormalized($0) }
                    let lastPt = self.lastActuatedPoint
                    Task {
                        await cache.bumpMutationEpoch()
                        await cache.scheduleBackgroundRefresh(
                            stream: stream,
                            fallbackFrame: fallback,
                            geometry: geo,
                            hudNormRect: hudNorm,
                            lastPointerPoint: lastPt,
                            debounceMs: 45
                        )
                    }
                }
            }
        }
    }

    func savedModel(for p: ProviderKind) -> String {
        defaults.string(forKey: "model." + p.id) ?? p.suggestedModel
    }

    func savedBaseURL(for p: ProviderKind) -> String {
        defaults.string(forKey: "baseURL." + p.id) ?? p.defaultBaseURL
    }

    func requestSetFullDuplex(_ enabled: Bool) {
        if enabled {
            guard !speculativeFullDuplex else { return }
            pendingFullDuplexPrompt = true
        } else {
            pendingFullDuplexPrompt = false
            applyFullDuplexMode(false)
        }
    }

    func confirmEnableFullDuplex() {
        pendingFullDuplexPrompt = false
        applyFullDuplexMode(true)
    }

    func cancelEnableFullDuplex() {
        pendingFullDuplexPrompt = false
    }

    private func applyFullDuplexMode(_ enabled: Bool) {
        guard speculativeFullDuplex != enabled else { return }
        speculativeFullDuplex = enabled
        defaults.set(enabled, forKey: "fullDuplexExperimental")
        if !enabled {
            duplexCoordinator.resetAll()
        }
        debugTrace.logEvent(
            "VOICE_MODE",
            enabled ? "手动切换至全双工（实验模式）" : "切换至默认非全双工稳态模式"
        )
        statusMessage = enabled
            ? "已切换至全双工（实验模式）：当前句中停顿断句与并听抢跑仍有一些问题待完善，建议按需体验或随时切回非全双工。"
            : "已切换至非全双工模式（默认）：完整说完一句话再执行，执行途中仍支持随时开口打断。"
        if isSessionActive && isVoiceEnabled {
            stopVoicePipeline()
            isVoiceEnabled = true
            startVoicePipeline(token: sessionToken)
        }
    }

    func savePreferences(
        provider p: ProviderKind,
        model: String,
        baseURL: String,
        effort: ReasoningEffort,
        mode: ExecutionMode,
        apiKey: String,
        removeKey: Bool,
        english: Bool,
        voiceProcessingAEC: Bool = false,
        speculativeFullDuplex: Bool = false,
        maxTurns: Int
    ) throws {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = trimmedModel.isEmpty ? p.suggestedModel : trimmedModel
        guard PlannerRequest.isValidModelName(resolvedModel) else {
            throw SlimSkydiveError("模型名称格式不正确。")
        }
        guard maxTurns >= 0 else {
            throw SlimSkydiveError("每条指令最大步数必须为非负整数。")
        }

        stopSession(reason: "设置已更新。")
        if p.requiresAPIKey && (!apiKey.isEmpty || removeKey) {
            try KeychainSecrets.save(removeKey ? "" : apiKey, for: p)
        }

        self.provider = p
        self.modelName = resolvedModel
        self.customBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.reasoningEffort = effort
        self.executionMode = mode
        self.englishSpeech = english
        self.voiceProcessingAEC = voiceProcessingAEC
        self.speculativeFullDuplex = speculativeFullDuplex
        self.pendingFullDuplexPrompt = false
        self.maxTurnsPerInstruction = maxTurns

        defaults.set(p.id, forKey: "provider")
        defaults.set(resolvedModel, forKey: "model." + p.id)
        defaults.set(self.customBaseURL, forKey: "baseURL." + p.id)
        defaults.set(effort.rawValue, forKey: "reasoningEffort")
        defaults.set(mode.rawValue, forKey: "executionMode")
        defaults.set(english, forKey: "englishSpeech")
        defaults.set(voiceProcessingAEC, forKey: "voiceProcessingAEC")
        defaults.set(speculativeFullDuplex, forKey: "fullDuplexExperimental")
        defaults.set(maxTurns, forKey: "maxTurnsPerInstruction")
        let duplexNote = speculativeFullDuplex ? " · 全双工实验模式已开启（注意仍有部分断句/并听问题待完善）" : " · 默认非全双工稳态模式"
        statusMessage = "已保存设置 · 当前使用 \(p.rawValue) (\(resolvedModel))\(duplexNote)"
    }

    // MARK: - Session Lifecycle

    func startSession(withVoice: Bool) {
        guard !isSessionActive else { return }
        if useScreen && !CGPreflightScreenCaptureAccess() {
            statusMessage = "尚未开启「屏幕录制」权限。请在设置中授权，或先关闭画面共享仅用对话。"
            return
        }

        let token = UUID()
        sessionToken = token
        isSessionActive = true
        isVoiceEnabled = withVoice
        isHUDTextExpanded = !withVoice && draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        observedFrameCount = 0
        hasLoggedFirstFrame = false
        goalInitialFullScreen = nil
        pendingFullDuplexPrompt = false
        latestFrame = nil
        referenceFrame = nil
        timeline.clear()
        stateMachine.resetAll()
        syncPhaseToPublishedUI()
        preBatchSignature = nil
        preBatchWatermark = nil
        lastActuatedPoint = nil
        resetActiveTaskMemory()
        causalEpisodeFloorMs = 0
        continuousWatchHandledUpToMs = 0
        duplexCoordinator.resetAll()
        let cache = worldStateCache
        Task { await cache.reset() }
        lastActionReceipt = ""
        heardTranscript = ""
        Stage.record(.sessionStarted)
        debugTrace.logEvent(
            "SESSION",
            "会话启动 (voice=\(withVoice), fullDuplex=\(speculativeFullDuplex), screen=\(useScreen), model=\(modelName))"
        )

        let arbiter = InputArbiter(
            gate: gate,
            onDoubleEscStop: { [weak self] in
                self?.emergencyInterrupt(reason: "检测到双击 Esc，已紧急中止所有操作。")
            },
            onSingleEscClear: { [weak self] in
                guard let self, self.isSessionActive else { return }
                self.canopy.clearAnnotations()
                if self.pendingGuardrail != nil {
                    self.cancelGuardrail()
                }
            },
            onPhysicalTakeover: { [weak self] reason in
                self?.handlePhysicalTakeover(reason: reason)
            }
        )
        if let hudRect = onHUDFrameProvider?() {
            arbiter.updateHUDQuartzFrame(hudRect)
        }
        arbiter.start()
        self.inputArbiter = arbiter
        self.arbiterBox.replace(arbiter)

        Task.detached(priority: .utility) {
            VisionPerception.warmUp()
        }
        let currentProvider = provider
        let currentModel = modelName
        let sysPrompt = PromptBuilder.systemInstruction(mode: executionMode)
        debugTrace.warmupState = "正在预热 \(currentProvider.rawValue)…"
        debugTrace.warmupDurationMs = nil
        Task { [weak self, planner] in
            let t0 = ContinuousClock.now
            await planner.resetConversation()
            await planner.warmup(provider: currentProvider, model: currentModel, systemInstruction: sysPrompt)
            let dt = DebugTraceStore.ms(t0.duration(to: .now))
            await MainActor.run {
                self?.debugTrace.warmupState = "已就绪"
                self?.debugTrace.warmupDurationMs = dt
                self?.debugTrace.logEvent("WARMUP", String(format: "%@ 预热完成 (%.1f ms)", currentProvider.rawValue, dt))
            }
        }

        if useScreen {
            canopy.setBannerState(.activeListening)
            startScreenObservation(token: token)
        }

        if withVoice {
            onDefocusHUD?()
            startVoicePipeline(token: token)
        } else {
            debugTrace.liveVoiceState = "仅文字"
            statusMessage = useScreen
                ? "主屏实时观察已开启。在下方输入框打字并回车，或随时点击「开启语音」。"
                : "文字会话已开启。"
            if !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                submitTextDraft()
            }
        }
    }

    func stopSession(reason: String = "会话已结束，麦克风与主屏观察均已关闭。") {
        if isSessionActive {
            Stage.record(.sessionEnded)
            debugTrace.logEvent("SESSION", "会话关闭：\(reason)")
        }
        sessionToken = UUID()
        isSessionActive = false
        isHUDTextExpanded = false
        pendingFullDuplexPrompt = false
        hasLoggedFirstFrame = false
        goalInitialFullScreen = nil
        cancelActiveTurnAndActions(recordInTimeline: false, clearQueue: true, reason: reason)
        setContinuousWatch(false)
        stopVoicePipeline()
        stopScreenObservation()
        inputArbiter?.stop()
        inputArbiter = nil
        _ = arbiterBox.take()
        onSetHUDClickThrough?(false)
        canopy.hideAll()
        timeline.clear()
        stateMachine.resetAll()
        syncPhaseToPublishedUI()
        heardTranscript = ""
        lastActionReceipt = ""
        dismissReadingReply()
        lastActuatedPoint = nil
        resetActiveTaskMemory()
        causalEpisodeFloorMs = 0
        continuousWatchHandledUpToMs = 0
        duplexCoordinator.resetAll()
        let cache = worldStateCache
        Task { await cache.reset() }
        debugTrace.warmupState = "已断开"
        debugTrace.liveVoiceState = "关闭"
        statusMessage = reason
        Task { [planner] in
            await planner.disconnect()
        }
    }

    func updateHUDQuartzFrame(_ quartzRect: CGRect) {
        inputArbiter?.updateHUDQuartzFrame(quartzRect)
    }

    func toggleVoice() {
        guard isSessionActive else { return }
        if isVoiceEnabled {
            stopVoicePipeline()
            statusMessage = "麦克风已关闭，主屏会话继续。可直接打字下达指令。"
        } else {
            isVoiceEnabled = true
            startVoicePipeline(token: sessionToken)
        }
    }

    // MARK: - Continuous Primary Display Stream

    private func startScreenObservation(token: UUID) {
        let initialGeo = PrimaryScreen.currentGeometry() ?? PrimaryScreen.fallbackGeometry()
        let stream = PrimaryScreenStream(initialGeometry: initialGeo)
        let waitFlag = awaitingPostActionLumaFlag
        stream.setRawLumaObserver { [weak self] rawSig in
            guard waitFlag.load() == true else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isSessionActive, self.sessionToken == token,
                    let waiter = self.postActionWakeContinuation
                else { return }
                let shouldWake = self.postActionWakeBaselineSignature.map {
                    rawSig.diff(from: $0).hasAnyLocalizedFeedback
                } ?? true
                if shouldWake {
                    waitFlag.replace(false)
                    self.postActionWakeBaselineSignature = nil
                    self.postActionWakeContinuation = nil
                    waiter.resume()
                }
            }
        }
        self.screenStream = stream

        screenTask = Task { [weak self] in
            do {
                let frames = try await stream.start()
                for await frame in frames {
                    guard let self, self.isSessionActive, self.sessionToken == token else { break }
                    self.handleIncomingFrame(frame)
                }
                if let self, self.isSessionActive, self.sessionToken == token,
                    let err = stream.failureMessage()
                {
                    self.stopSession(reason: "主屏画面流中断：\(err)")
                }
            } catch {
                if let self, self.isSessionActive, self.sessionToken == token {
                    self.stopSession(reason: error.localizedDescription)
                }
            }
        }
    }

    private func stopScreenObservation() {
        screenTask?.cancel()
        screenTask = nil
        screenStream?.stop()
        screenStream = nil
        latestFrame = nil
        referenceFrame = nil
    }

    // MARK: - Event-Driven Continuous Temporal Watch Mode (`Option 1`: Auto-Highlight + Auto-Click Only on High-Confidence Locked Target)

    func toggleContinuousWatch() {
        setContinuousWatch(!continuousWatchEnabled)
    }

    func setContinuousWatch(_ enabled: Bool) {
        if enabled {
            guard isSessionActive, useScreen else {
                statusMessage = "请先开启「主屏观察」后再启用自动盯屏守望。"
                return
            }
            guard !continuousWatchEnabled else { return }
            continuousWatchEnabled = true
            continuousWatchHandledUpToMs = screenStream?.currentElapsedMs() ?? 0
            debugTrace.logEvent("WATCH", "已开启事件驱动自动盯屏守望（高置信自动点击，低置信仅高亮不盲猜）")
            statusMessage = "自动盯屏守望已开启：检测到动态停稳后自动追踪高亮/点击。"
            startContinuousWatchLoop()
        } else {
            let wasOn = continuousWatchEnabled
            continuousWatchEnabled = false
            continuousWatchTask?.cancel()
            continuousWatchTask = nil
            if wasOn {
                debugTrace.logEvent("WATCH", "已关闭自动盯屏守望")
                if !stateMachine.phase.isActivelyWorking {
                    statusMessage = "已关闭自动盯屏守望。"
                }
            }
        }
    }

    private func startContinuousWatchLoop() {
        continuousWatchTask?.cancel()
        let token = sessionToken
        continuousWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(160))
                guard let self, !Task.isCancelled else { break }
                guard self.isSessionActive, self.sessionToken == token, self.continuousWatchEnabled, let stream = self.screenStream else {
                    break
                }
                // Do not compete with an active foreground turn or confirmation card
                if self.stateMachine.phase.isActivelyWorking || self.pendingGuardrail != nil {
                    continue
                }
                let handledFloor = self.continuousWatchHandledUpToMs
                let nowMs = stream.currentElapsedMs()
                let windowStart = max(handledFloor, nowMs - 14_500)
                let candidates = stream.temporalSamples(sinceElapsedMs: windowStart)
                guard candidates.count >= 24 else { continue }

                let geo = PrimaryScreen.currentGeometry() ?? PrimaryScreen.fallbackGeometry()
                let roi = TemporalMotionGate.canonicalROI(nil)
                let evalResult = await Task.detached(priority: .utility) { () -> (finished: Bool, latestMs: Int, outcome: TemporalObservationOutcome?) in
                    var motionStream: [TemporalMotionGate.MotionSample] = [
                        TemporalMotionGate.MotionSample(elapsedMs: candidates[0].elapsedMs, motionRatio: 0.0)
                    ]
                    var activeCount = 0
                    var lateralCount = 0
                    var lastActiveMs: Int?
                    var lastCutMs = Int.min
                    for i in 1..<candidates.count {
                        let refIdx = max(0, i - 2)
                        let ms = TemporalMotionGate.measureMotion(previous: candidates[refIdx], current: candidates[i], roi: roi)
                        motionStream.append(ms)
                        if ms.isSceneCut {
                            if lateralCount < 14 {
                                lastCutMs = ms.elapsedMs
                                activeCount = 0
                                lateralCount = 0
                                lastActiveMs = nil
                            }
                        } else if ms.elapsedMs > lastCutMs + 60 && ms.isLocalizedMotion() {
                            activeCount += 1
                            if ms.isLateralMotion() {
                                lateralCount += 1
                            }
                            lastActiveMs = ms.elapsedMs
                        }
                    }
                    let endMs = candidates.last?.elapsedMs ?? nowMs
                    guard lateralCount >= 14, activeCount >= 18, let lastAct = lastActiveMs, (endMs - lastAct) >= 950 else {
                        return (false, endMs, nil)
                    }
                    let analysis = TemporalObjectTracker.analyze(
                        frames: candidates,
                        roi: roi,
                        explicitAnchors: [],
                        settledCleanly: true
                    )
                    guard analysis.tracks.count >= 2 else {
                        return (true, endMs, nil)
                    }
                    let filmstrip = TemporalObserver.renderFilmstripJPEG(frames: candidates, analysis: analysis)
                    DebugTraceStore.persistTemporalHistoryIfDebug(
                        analysis: analysis,
                        filmstripJPEG: filmstrip,
                        source: "autowatch"
                    )
                    let winner = analysis.tracks.first(where: \.hadPreMotionRevealActivity)
                    let receipt: String
                    if let w = winner {
                        receipt = "自动盯屏锁定 \(w.id)★ @(\(w.finalCenter.x),\(w.finalCenter.y))"
                    } else {
                        receipt = "自动盯屏完成，但未高置信锁定起始目标"
                    }
                    return (
                        true,
                        endMs,
                        TemporalObservationOutcome(analysis: analysis, filmstripJPEG: filmstrip, receipt: receipt)
                    )
                }.value

                guard !Task.isCancelled, self.isSessionActive, self.sessionToken == token, self.continuousWatchEnabled else {
                    break
                }
                guard evalResult.finished else { continue }
                self.continuousWatchHandledUpToMs = max(self.continuousWatchHandledUpToMs, evalResult.latestMs + 100)

                guard let outcome = evalResult.outcome else { continue }
                let analysis = outcome.analysis
                let winner = analysis.tracks.first(where: \.hadPreMotionRevealActivity)
                let highConfidence = analysis.hasHighConfidenceRevealWinner
                    && (winner != nil)
                    && (winner!.cycleConsistent)
                    && (winner!.confidence >= 0.90)

                if let target = winner {
                    let badge = highConfidence ? "\(target.id)★ 高置信" : "\(target.id)? 低置信交叉"
                    let ann = OverlayAnnotation(
                        kind: .circle,
                        x: target.finalBox.x,
                        y: target.finalBox.y,
                        width: max(36, target.finalBox.width),
                        height: max(36, target.finalBox.height),
                        text: badge
                    )
                    self.canopy.showAnnotations(
                        [ann],
                        geometry: geo,
                        amberHighlight: !highConfidence,
                        autoClearSeconds: 12.0
                    )
                }

                // Option 1: Auto-click ONLY in `.copilot` mode AND ONLY when winner is locked & cycle-consistent!
                if self.executionMode == .copilot, highConfidence, let target = winner,
                    !self.stateMachine.phase.isActivelyWorking, self.pendingGuardrail == nil
                {
                    let label = "自动盯屏已高置信锁定 \(target.id)★ @(\(target.finalCenter.x),\(target.finalCenter.y))，正在自动选择…"
                    self.statusMessage = label
                    self.debugTrace.logEvent("WATCH_HIT", label)
                    // Reset previous-task memory and keep the goal strictly round-agnostic (NEVER bake Round 1's `T3★`
                    // into `ACTIVE TASK THREAD` where it hijacks Round 2's `T1★`!).
                    self.resetActiveTaskMemory()
                    self.isAutomatedWatchTask = true
                    let committed = self.stateMachine.commitGoal(
                        "自动盯屏已完成一轮高置信动态追踪，请严格依据本轮 TEMPORAL OBSERVATION REPORT 的 ★ 锁定结论直接点击该目标的最终停稳位置（切勿沿用上一轮编号或猜其他位置）。",
                        isSpoken: false
                    )
                    self.pendingTemporalOutcome = outcome
                    self.forceFreshPerceptionNextTurn = true
                    self.syncPhaseToPublishedUI()
                    self.scheduleDecisionTurn(generation: committed.generation, trigger: "自动盯屏高置信触发")
                } else {
                    let msg = winner.map {
                        "自动盯屏已高亮 \($0.id) @(\($0.finalCenter.x),\($0.finalCenter.y))（低置信交叉，未自动点击）"
                    } ?? "自动盯屏未高置信锁定起始目标，已跳过点击（防盲猜中间位置）"
                    self.statusMessage = msg
                    self.debugTrace.logEvent("WATCH_SKIP", msg)
                }
            }
        }
    }

    private func handleIncomingFrame(_ frame: LiveScreenFrame) {
        if let liveGeo = PrimaryScreen.currentGeometry() {
            screenStream?.updateGeometry(liveGeo)
        }
        latestFrame = frame
        observedFrameCount = frame.id
        recordFrameTelemetry(frame, encodedBytes: nil)

        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            frontmostAppName = front.localizedName ?? "主屏应用"
        }

        if let waiter = postActionWakeContinuation {
            let shouldWake: Bool
            if let base = postActionWakeBaselineSignature {
                shouldWake = frame.signature.diff(from: base).hasAnyLocalizedFeedback
            } else {
                shouldWake = true
            }
            if shouldWake {
                awaitingPostActionLumaFlag.replace(false)
                postActionWakeBaselineSignature = nil
                postActionWakeContinuation = nil
                waiter.resume()
            }
        }

        if isSessionActive && useScreen && !stateMachine.phase.isActivelyWorking {
            triggerBackgroundWorldRefresh(debounceMs: 55)
        }

        if case .awaitingVisualChange(_, let watermark) = stateMachine.phase, pendingGuardrail == nil {
            let shouldWake = watermark.map {
                $0.hasMaterialChangeOccurred(latestFrameID: frame.id, latestSignature: frame.signature)
            } ?? true
            if shouldWake {
                waitFallbackTask?.cancel()
                waitFallbackTask = nil
                let gen = stateMachine.beginContinuationTurn()
                syncPhaseToPublishedUI()
                scheduleDecisionTurn(generation: gen, trigger: "画面变化唤醒 (waiting)")
            }
        }
    }

    private func recordFrameTelemetry(_ frame: LiveScreenFrame, encodedBytes: Int?) {
        debugTrace.liveFrameID = frame.id
        debugTrace.liveFrameResolution = "\(frame.pixelWidth)×\(frame.pixelHeight)"
        if let encodedBytes {
            debugTrace.liveFrameKB = Double(encodedBytes) / 1024.0
        } else if debugTrace.liveFrameKB == 0 {
            debugTrace.liveFrameKB = Double(frame.pixelWidth * frame.pixelHeight) / 6144.0
        }
        debugTrace.liveFrameEncodeMs = frame.encodeMs
        if let diff = frame.diffMetrics {
            debugTrace.liveLumaMeanDelta = diff.meanDelta
            debugTrace.liveLumaActiveRatio = diff.activeCellRatio
        }
        if !hasLoggedFirstFrame {
            hasLoggedFirstFrame = true
            debugTrace.logEvent(
                "SCREEN",
                String(format: "首帧就绪 (%@, 采集提取 %.1f ms)", debugTrace.liveFrameResolution, frame.encodeMs)
            )
        }
    }

    // MARK: - Continuous Voice Pipeline & Full-Duplex Arbitration

    private func startVoicePipeline(token: UUID) {
        Stage.record(.voiceRequested)
        let vToken = UUID()
        voiceToken = vToken
        debugTrace.liveVoiceState = "初始化麦克风…"
        statusMessage = "正在启动持续语音监听…"
        let localGate = gate
        let useEnglish = englishSpeech
        let useFullDuplex = speculativeFullDuplex
        let useAEC = voiceProcessingAEC
        let vocabBus = worldStateCache.sceneVocabulary

        let replayAudioPath: String? = {
            let args = CommandLine.arguments
            guard let i = args.firstIndex(of: "--replay-audio"), i + 1 < args.count else { return nil }
            return args[i + 1]
        }()

        voiceTask = Task { [weak self] in
            do {
                let sink: VoiceEventSink = { [weak self] event in
                    guard let self, self.isSessionActive, self.sessionToken == token, self.voiceToken == vToken else {
                        return
                    }
                    self.handleVoiceEvent(event)
                }
                if let replayAudioPath {
                    try await VoiceStream.runAudioFile(
                        path: replayAudioPath,
                        delayBeforeSpeechSeconds: 2.2,
                        tailSilenceSeconds: 180.0,
                        english: useEnglish,
                        fullDuplex: useFullDuplex,
                        gate: localGate,
                        sceneVocabulary: vocabBus,
                        onSpeechStart: {
                            let ts = String(format: "%.6f", Date().timeIntervalSince1970)
                            try? ts.write(toFile: "/tmp/slimskydive_replay_onset.txt", atomically: true, encoding: .utf8)
                        },
                        emit: sink
                    )
                } else {
                    try await VoiceStream.runMicrophone(
                        english: useEnglish,
                        fullDuplex: useFullDuplex,
                        voiceProcessingAEC: useAEC,
                        gate: localGate,
                        sceneVocabulary: vocabBus,
                        emit: sink
                    )
                }
            } catch is CancellationError {
                // Normal teardown
            } catch {
                if let self, self.isSessionActive, self.sessionToken == token, self.voiceToken == vToken {
                    self.stopVoicePipeline()
                    self.statusMessage = error.localizedDescription + "（当前可继续使用文字输入）"
                }
            }
        }
    }

    private func stopVoicePipeline() {
        voiceToken = UUID()
        voiceTask?.cancel()
        voiceTask = nil
        audioWatchdogTask?.cancel()
        audioWatchdogTask = nil
        if isVoiceEnabled {
            Stage.record(.audioStopped)
        }
        isVoiceEnabled = false
        isVoiceListening = false
        speechFrozen = false
        audioLevel = nil
        activeUtteranceID = nil
        debugTrace.liveVoiceState = "关闭"
        gate.setFrozen(false)
    }

    private func startAudioWatchdog(vToken: UUID) {
        lastAudioTimestamp = .now
        audioWatchdogTask?.cancel()
        audioWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.isVoiceEnabled, self.voiceToken == vToken else { return }
                if self.lastAudioTimestamp.duration(to: .now) > .seconds(6) {
                    Stage.record(.audioStalled)
                    self.debugTrace.logEvent("VOICE", "连续 6 秒无音频输入，自动关闭语音通道")
                    self.stopVoicePipeline()
                    self.statusMessage = "连续 6 秒未收到麦克风音频流，请检查输入设备（文字会话仍可用）。"
                    return
                }
            }
        }
    }

    func handleVoiceEvent(_ event: VoiceEvent) {
        guard isSessionActive else { return }
        switch event {
        case .engineStarted:
            startAudioWatchdog(vToken: voiceToken)

        case .ready:
            isVoiceListening = true
            debugTrace.liveVoiceState = speculativeFullDuplex ? "持续聆听 (全双工实验)" : "持续聆听 (非全双工)"
            debugTrace.logEvent("VOICE", "本机流式语音识别就绪 (fullDuplex=\(speculativeFullDuplex))")
            statusMessage = speculativeFullDuplex
                ? "全双工实验聆听中 · 注意全双工仍有一些断句与并听问题待完善。"
                : "持续聆听中（非全双工）· 完整说完一句话后自动执行，执行途中也可随时开口打断。"
            if !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                submitTextDraft()
            }

        case .audioLevel(let meter):
            if audioLevel == nil {
                Stage.record(.audioFlow)
            }
            lastAudioTimestamp = .now
            audioLevel = meter

        case .speechFreezeStarted(let id):
            activeUtteranceID = id
            utteranceArbitrationMode = .undecided
            dismissReadingReply()
            duplexCoordinator.resetOnSpeechOnset()
            if !speculativeFullDuplex && hasInterruptibleWork {
                if statusBeforeFreeze == nil {
                    statusBeforeFreeze = statusMessage
                }
                speechFrozen = true
                gate.setFrozen(true)
                debugTrace.liveVoiceState = "检测到发声 (门控暂冻)"
            } else {
                speechFrozen = false
                gate.setFrozen(false)
                if stateMachine.phase.isActivelyWorking {
                    debugTrace.liveVoiceState = speculativeFullDuplex ? "全双工并听 (待仲裁)" : "正在聆听"
                } else {
                    debugTrace.liveVoiceState = "正在聆听 (预热画面中)"
                }
            }
            triggerBackgroundWorldRefresh(debounceMs: 0)

        case .transientNoiseIgnored(let id):
            guard activeUtteranceID == id else { return }
            activeUtteranceID = nil
            utteranceArbitrationMode = .undecided
            speechFrozen = false
            gate.setFrozen(false)
            duplexCoordinator.cancelSpeculativePreflight()
            debugTrace.liveVoiceState = speculativeFullDuplex ? "持续聆听 (全双工实验)" : "持续聆听 (非全双工)"
            debugTrace.logEvent("VOICE", "短促杂音无识别人声，自动忽略并解冻")
            if let prev = statusBeforeFreeze, stateMachine.phase.isActivelyWorking {
                statusMessage = prev
            }
            statusBeforeFreeze = nil

        case .bargeInConfirmed(let id):
            activeUtteranceID = id
            referenceFrame = screenStream?.snapshotIfChangedOrStale(cachedFrame: latestFrame) ?? latestFrame
            if !speculativeFullDuplex {
                speechFrozen = false
                statusBeforeFreeze = nil
                gate.setFrozen(false)
                if stateMachine.phase.isActivelyWorking || stateMachine.phase.isAwaitingVisualChange || pendingGuardrail != nil {
                    if utteranceArbitrationMode != .preempting {
                        utteranceArbitrationMode = .preempting
                        duplexCoordinator.resetAll()
                        cancelActiveTurnAndActions(
                            recordInTimeline: true,
                            clearQueue: true,
                            preserveForSpokenContinuation: true,
                            reason: "检测到用户发声打断当前操作"
                        )
                        debugTrace.liveVoiceState = "语音打断 (等待整句说完)"
                        debugTrace.logEvent("VOICE", "非全双工检测到人声 (ANE VAD)，立即中止在途动作并等待整句说完")
                        triggerBackgroundWorldRefresh(debounceMs: 0)
                        heardTranscript = ""
                        statusMessage = "已暂停当前操作，请继续把话说完…"
                    }
                } else {
                    debugTrace.liveVoiceState = "正在说话 (后台热缓存就绪)"
                    triggerBackgroundWorldRefresh(debounceMs: 0)
                    heardTranscript = ""
                    statusMessage = englishSpeech ? "Listening…" : "正在听你说…"
                }
            } else {
                gate.setFrozen(false)
                speechFrozen = false
                if !stateMachine.phase.isActivelyWorking && !stateMachine.phase.isAwaitingVisualChange {
                    debugTrace.liveVoiceState = "阶段2: 正在说话 (后台热缓存就绪)"
                    triggerBackgroundWorldRefresh(debounceMs: 0)
                    heardTranscript = ""
                    statusMessage = englishSpeech ? "Listening…" : "正在听你说…"
                } else if stateMachine.phase.isAwaitingVisualChange {
                    cancelActiveTurnAndActions(recordInTimeline: false, clearQueue: false, reason: "用户开口更新等待态")
                    utteranceArbitrationMode = .preempting
                    triggerBackgroundWorldRefresh(debounceMs: 0)
                    heardTranscript = ""
                    statusMessage = englishSpeech ? "Listening…" : "正在听你说…"
                }
            }

        case .partialTranscript(let id, let partial):
            guard activeUtteranceID == id else { return }
            if heardTranscript.isEmpty {
                Stage.record(.speechPartial)
                debugTrace.logEvent("VOICE", "收到首段实时字幕：\(partial.prefix(40))")
            }
            heardTranscript = partial

            // 1. Invalidate stale read-only speculative preflight if speech continued expanding
            duplexCoordinator.invalidateSpeculativeIfDiverged(utteranceID: id, partial: partial)

            // 2. Phase-structural Barge-In Arbitration while a turn is actively running (zero keyword tables)
            if stateMachine.phase.isActivelyWorking {
                if !speculativeFullDuplex {
                    if utteranceArbitrationMode != .preempting,
                        !VoiceBoundary.canonicalIntentKey(partial).isEmpty
                    {
                        utteranceArbitrationMode = .preempting
                        speechFrozen = false
                        statusBeforeFreeze = nil
                        gate.setFrozen(false)
                        duplexCoordinator.resetAll()
                        cancelActiveTurnAndActions(
                            recordInTimeline: true,
                            clearQueue: true,
                            preserveForSpokenContinuation: true,
                            reason: "用户开口打断当前操作：\"\(partial.prefix(24))\""
                        )
                        debugTrace.liveVoiceState = "语音打断 (等待整句说完)"
                        triggerBackgroundWorldRefresh(debounceMs: 0)
                        statusMessage = "已暂停当前操作，请继续把话说完…"
                    }
                    return
                }

                let canonCount = VoiceBoundary.canonicalIntentKey(partial).count
                if utteranceArbitrationMode == .undecided {
                    if stateMachine.phase.isFinalizingCompletedBatch && canonCount >= 2 {
                        utteranceArbitrationMode = .appendingInParallel
                        debugTrace.liveVoiceState = "全双工并听 (尾步续接)"
                        debugTrace.logEvent("FULL_DUPLEX", "当前动作已处收尾，全双工并听续接新指令：\"\(partial.prefix(30))\"")
                    } else if canonCount >= 3 {
                        utteranceArbitrationMode = .preempting
                        duplexCoordinator.resetAll()
                        cancelActiveTurnAndActions(
                            recordInTimeline: true,
                            clearQueue: true,
                            preserveForSpokenContinuation: true,
                            reason: "用户开口抢占在途轮次：\"\(partial.prefix(24))\""
                        )
                        debugTrace.liveVoiceState = "全双工抢占 (Barge-In)"
                        triggerBackgroundWorldRefresh(debounceMs: 0)
                        statusMessage = englishSpeech ? "Paused current step, listening…" : "已暂停当前步，正在听你说…"
                    }
                }
                return
            }

            // 3. Intra-Utterance Co-Speech Clause Pipelining (prosodic clause punctuation boundary)
            if speculativeFullDuplex,
                executionMode == .copilot,
                !stateMachine.phase.isActivelyWorking,
                pendingGuardrail == nil,
                !duplexCoordinator.hasActiveCoSpeechOrCommitted,
                !duplexCoordinator.hasCommittedPrefix(for: id),
                let split = VoiceBoundary.extractCompletedCoSpeechClause(partial)
            {
                duplexCoordinator.cancelSpeculativePreflight(reason: "升级为句内分句边说边做")
                duplexCoordinator.startCoSpeechPrefixExecution(
                    utteranceID: id,
                    prefixClause: split.prefixClause,
                    env: makeDuplexEnv(),
                    isStillEligible: { [weak self] in
                        guard let self else { return false }
                        return self.activeUtteranceID == id && !self.stateMachine.phase.isActivelyWorking
                    },
                    setPassthrough: { [weak self] active in
                        self?.setActuationPassthrough(active)
                    },
                    onActuatedPointUpdated: { [weak self] pt in
                        self?.lastActuatedPoint = pt
                    },
                    onCommittedReceipt: { [weak self] receipt in
                        self?.lastActionReceipt = receipt
                        self?.triggerBackgroundWorldRefresh(debounceMs: 70)
                    }
                )
            }

        case .speculativePause(let id, let partial, let quietMs):
            guard speculativeFullDuplex,
                activeUtteranceID == id,
                !stateMachine.phase.isActivelyWorking,
                pendingGuardrail == nil,
                !duplexCoordinator.hasActiveCoSpeechOrCommitted,
                !duplexCoordinator.hasCommittedPrefix(for: id)
            else { return }
            duplexCoordinator.startSpeculativePreflight(
                utteranceID: id,
                partial: partial,
                quietMs: quietMs,
                env: makeDuplexEnv()
            )

        case .finalTranscript(let id, let text, let alternatives, let lowConfidenceSpans, let speechMs, let epToFinalMs):
            guard activeUtteranceID == id else { return }
            let modeAtEnd = utteranceArbitrationMode
            activeUtteranceID = nil
            utteranceArbitrationMode = .undecided
            speechFrozen = false
            statusBeforeFreeze = nil
            gate.setFrozen(false)
            heardTranscript = text
            debugTrace.liveVoiceState = speculativeFullDuplex ? "持续聆听 (全双工实验)" : "持续聆听 (非全双工)"
            debugTrace.lastSpeechDurationMs = speechMs
            debugTrace.lastEndpointToFinalMs = epToFinalMs

            let altSuffix = alternatives.isEmpty ? "" : " | alts=\(alternatives)"
            let confSuffix = lowConfidenceSpans.isEmpty ? "" : " | lowConf=[\(lowConfidenceSpans.map(\.compactBadge).joined(separator: ", "))]"
            debugTrace.logEvent(
                "VOICE",
                String(format: "语句完成 (发声 %.0f ms, 端点收敛 %.0f ms): \"%@\"%@%@", speechMs, epToFinalMs, String(text.prefix(60)), altSuffix, confSuffix)
            )

            guard !VoiceBoundary.canonicalIntentKey(text).isEmpty else {
                duplexCoordinator.cancelSpeculativePreflight()
                debugTrace.logEvent("VOICE", "转写结果仅含空白或标点，忽略")
                return
            }

            let utteranceItem = QueuedUtterance(
                text: text,
                alternatives: alternatives,
                lowConfidenceSpans: lowConfidenceSpans,
                speechDurationMs: speechMs,
                endpointToFinalMs: epToFinalMs
            )
            let disposition = stateMachine.arbitrateFinalUtterance(
                utteranceItem,
                alreadyMarkedAppending: modeAtEnd == .appendingInParallel,
                speculativeFullDuplex: speculativeFullDuplex
            )

            switch disposition {
            case .enqueuedInFIFO(let depth):
                duplexCoordinator.cancelSpeculativePreflight()
                debugTrace.logEvent(
                    "INTENT_QUEUE",
                    "全双工追单已入队 (队列=\(depth))：\"\(text.prefix(48))\""
                )
                statusMessage = "已排队追单「\(text.prefix(18))」，当前步完成后无缝续接…"
                return

            case .preemptAndExecuteImmediately:
                duplexCoordinator.cancelSpeculativePreflight()
                cancelActiveTurnAndActions(
                    recordInTimeline: true,
                    clearQueue: true,
                    preserveForSpokenContinuation: true,
                    reason: "用户新语音指令抢占：\"\(text.prefix(24))\""
                )

            case .executeImmediately:
                break
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.finalizeSpokenInstruction(
                    utteranceID: id,
                    text: text,
                    alternatives: alternatives,
                    lowConfidenceSpans: lowConfidenceSpans,
                    speechMs: speechMs,
                    epToFinalMs: epToFinalMs
                )
            }

        case .failed(let msg):
            speechFrozen = false
            debugTrace.liveVoiceState = "异常"
            debugTrace.logEvent("VOICE_ERR", msg)
            statusMessage = msg
        }
    }

    private func triggerBackgroundWorldRefresh(debounceMs: Int) {
        guard useScreen else { return }
        let geo = PrimaryScreen.currentGeometry() ?? PrimaryScreen.fallbackGeometry()
        let hudNorm = (onHUDFrameProvider?()).flatMap { geo.toNormalized($0) }
        let stream = screenStream
        let fallback = latestFrame
        let lastPt = lastActuatedPoint
        let cache = worldStateCache
        Task {
            await cache.scheduleBackgroundRefresh(
                stream: stream,
                fallbackFrame: fallback,
                geometry: geo,
                hudNormRect: hudNorm,
                lastPointerPoint: lastPt,
                debounceMs: debounceMs
            )
            if let peeked = await cache.peekLatestUIContext(), let snap = peeked.snapshot {
                await MainActor.run { [weak self] in
                    self?.debugTrace.liveAXApp = snap.frontmostApp
                    self?.debugTrace.liveAXElementCount = snap.elements.count
                    self?.debugTrace.liveAXScanMs = peeked.perceptionMs
                }
            }
        }
    }

    private func finalizeSpokenInstruction(
        utteranceID: UUID,
        text: String,
        alternatives: [String],
        lowConfidenceSpans: [VoiceBoundary.LowConfidenceSpan],
        speechMs: Double,
        epToFinalMs: Double
    ) async {
        await duplexCoordinator.awaitOrCancelCoSpeechBeforeFinalize()

        if let committed = duplexCoordinator.claimCommittedPrefix(for: utteranceID) {
            duplexCoordinator.cancelSpeculativePreflight()
            timeline.record("user", text, frameID: latestFrame?.id)
            for receipt in committed.receipts {
                timeline.record("executed", "[边说边做前置完成] \(receipt)", frameID: latestFrame?.id)
            }
            if VoiceBoundary.canonicalIntentKey(text) == VoiceBoundary.canonicalIntentKey(committed.prefixClause) {
                statusMessage = committed.receipts.last ?? "已完成"
                return
            }
            await waitForPostActionFrame(maxWaitMs: 180)
            pendingSpeechTimings = (speechMs, epToFinalMs)
            submitUserInstruction(
                text,
                alternatives: alternatives,
                lowConfidenceSpans: lowConfidenceSpans,
                isSpoken: true,
                adoptedSpeculative: nil,
                triggerOverride: "边说边做后半句续接",
                committedPrefix: committed,
                alreadyRecordedTimelineUser: true
            )
            return
        }

        // Adopt read-only speculative preflight whenever the final transcript has ZERO low-confidence acoustic spans (`>= 0.68` on every word)
        // and matches `canonicalIntentKey`; whenever any low-confidence span exists (`< 0.68`), run fresh multimodal N-best disambiguation!
        let matchedSpeculative: ActiveSpeculativePreflight?
        if lowConfidenceSpans.isEmpty {
            matchedSpeculative = duplexCoordinator.claimMatchingSpeculative(
                utteranceID: utteranceID,
                finalText: text
            )
        } else {
            duplexCoordinator.cancelSpeculativePreflight(reason: "存在低置信度声学词段，交由多模态 N-best 消歧")
            matchedSpeculative = nil
        }
        pendingSpeechTimings = (speechMs, epToFinalMs)
        submitUserInstruction(
            text,
            alternatives: alternatives,
            lowConfidenceSpans: lowConfidenceSpans,
            isSpoken: true,
            adoptedSpeculative: matchedSpeculative
        )
    }

    // MARK: - User Text, Interruptions & Guardrail Controls

    func submitTextDraft() {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isSessionActive {
            startSession(withVoice: false)
            return
        }
        guard !text.isEmpty else { return }
        draftText = ""
        isHUDTextExpanded = false
        onDefocusHUD?()
        guard !VoiceBoundary.canonicalIntentKey(text).isEmpty else { return }
        pendingSpeechTimings = nil
        submitUserInstruction(text, isSpoken: false)
    }

    func emergencyInterrupt(reason: String = "已打断当前操作，随时可以继续说或输入新指令。") {
        guard isSessionActive else { return }
        debugTrace.logEvent("INTERRUPT", reason)
        duplexCoordinator.resetAll()
        setContinuousWatch(false)
        cancelActiveTurnAndActions(recordInTimeline: true, clearQueue: true, closeThread: true, reason: reason)
        canopy.setBannerState(useScreen ? .activeListening : .hidden)
        canopy.clearAnnotations()
        canopy.hidePointer()
        statusMessage = reason
    }

    private func handlePhysicalTakeover(reason: String) {
        guard isSessionActive else { return }
        debugTrace.logEvent("TAKEOVER", reason)
        duplexCoordinator.resetAll()
        cancelActiveTurnAndActions(recordInTimeline: true, clearQueue: true, closeThread: false, reason: reason)
        canopy.setBannerState(useScreen ? .activeListening : .hidden)
        canopy.hidePointer()
        statusMessage = reason + "（你操作完后可直接开口或打字继续）"
    }

    private func cancelActiveTurnAndActions(
        recordInTimeline: Bool,
        clearQueue: Bool,
        closeThread: Bool = false,
        preserveForSpokenContinuation: Bool = false,
        reason: String
    ) {
        let hadPendingGuardrail = (pendingGuardrail != nil)
        let wasActive = stateMachine.abortActiveTurn(
            clearQueue: clearQueue,
            closeThread: closeThread,
            preserveForSpokenContinuation: preserveForSpokenContinuation
        ) || hadPendingGuardrail
        syncPhaseToPublishedUI()
        gate.interrupt()
        activeStreamedStepCanceller.take()?()
        setActuationPassthrough(false)
        let localActuator = actuator
        Task { await localActuator.endTaskASCIIGuard() }
        turnTask?.cancel()
        turnTask = nil
        waitFallbackTask?.cancel()
        waitFallbackTask = nil
        pendingGuardrail = nil
        pendingTemporalOutcome = nil
        pendingZoomOutcome = nil
        pendingWorkspaceReceipts.removeAll()
        awaitingPostActionLumaFlag.replace(false)
        postActionWakeBaselineSignature = nil
        if let waiter = postActionWakeContinuation {
            postActionWakeContinuation = nil
            waiter.resume()
        }
        if let tid = activeTraceID {
            debugTrace.updateTurn(tid) { trace in
                if case .running = trace.outcome {
                    trace.outcome = .interrupted(reason: reason)
                }
            }
            debugTrace.persistSnapshotIfDebug()
            activeTraceID = nil
        }
        if recordInTimeline && wasActive {
            timeline.record("interrupted", reason, frameID: latestFrame?.id)
        }
    }

    private func submitUserInstruction(
        _ text: String,
        alternatives: [String] = [],
        lowConfidenceSpans: [VoiceBoundary.LowConfidenceSpan] = [],
        isSpoken: Bool,
        adoptedSpeculative: ActiveSpeculativePreflight? = nil,
        triggerOverride: String? = nil,
        committedPrefix: CommittedCoSpeechPrefix? = nil,
        alreadyRecordedTimelineUser: Bool = false
    ) {
        dismissReadingReply()
        if !isSpoken {
            duplexCoordinator.cancelSpeculativePreflight()
        }

        let savedRef = isSpoken ? referenceFrame : nil
        let wasWorkingBefore = stateMachine.phase.isActivelyWorking || pendingGuardrail != nil

        let committed = stateMachine.commitGoal(
            text,
            alternatives: alternatives,
            lowConfidenceSpans: lowConfidenceSpans,
            isSpoken: isSpoken,
            committedPrefix: committedPrefix
        )

        // Cleanly tear down any prior running task under the previous generation without wiping our newly committed goal!
        gate.interrupt()
        activeStreamedStepCanceller.take()?()
        setActuationPassthrough(false)
        turnTask?.cancel()
        turnTask = nil
        waitFallbackTask?.cancel()
        waitFallbackTask = nil
        pendingGuardrail = nil
        pendingTemporalOutcome = nil
        pendingZoomOutcome = nil
        pendingWorkspaceReceipts.removeAll()
        awaitingPostActionLumaFlag.replace(false)
        postActionWakeBaselineSignature = nil
        if let waiter = postActionWakeContinuation {
            postActionWakeContinuation = nil
            waiter.resume()
        }
        if let tid = activeTraceID {
            debugTrace.updateTurn(tid) { trace in
                if case .running = trace.outcome {
                    trace.outcome = .interrupted(reason: "被用户新指令覆盖")
                }
            }
            debugTrace.persistSnapshotIfDebug()
            activeTraceID = nil
        }
        if wasWorkingBefore {
            timeline.record("interrupted", "被用户新指令覆盖", frameID: latestFrame?.id)
        }

        referenceFrame = savedRef
        heardTranscript = text
        preBatchSignature = nil
        preBatchWatermark = nil
        if !committed.continuedClarification {
            goalInitialFullScreen = nil
            pendingTemporalOutcome = nil
            pendingWorkspaceReceipts.removeAll()
            resetActiveTaskMemory()
            isAutomatedWatchTask = false
            causalEpisodeFloorMs = 0
            timeline.purgeEphemeralHintsForNewTask()
        }
        if !alreadyRecordedTimelineUser {
            timeline.record("user", text, frameID: latestFrame?.id)
        }
        if committed.continuedClarification {
            debugTrace.logEvent("TASK_THREAD", "延续多轮澄清任务线程 -> \(committed.resolvedGoal.replacingOccurrences(of: "\n", with: " | ").prefix(120))")
        }
        syncPhaseToPublishedUI()

        let baseTrigger: String
        if let triggerOverride {
            baseTrigger = triggerOverride
        } else if committed.continuedClarification {
            baseTrigger = isSpoken ? "语音澄清续接" : "文字澄清续接"
        } else {
            baseTrigger = isSpoken ? "语音指令" : "文字指令"
        }
        let triggerLabel = adoptedSpeculative != nil ? "\(baseTrigger) ⚡️投机命中" : baseTrigger
        scheduleDecisionTurn(
            generation: committed.generation,
            trigger: triggerLabel,
            adoptedSpeculative: adoptedSpeculative
        )
    }

    func approveGuardrail() {
        guard isSessionActive, let pending = pendingGuardrail, !stateMachine.phase.isActivelyWorking else { return }
        pendingGuardrail = nil
        Stage.record(.guardrailApproved)
        debugTrace.logEvent("GUARDRAIL", "用户已确认执行：\(pending.step.summary)")
        canopy.clearAnnotations()
        canopy.setBannerState(.acting)

        let freshTicket = gate.issue()
        let gen = stateMachine.generation
        let approveWatermark = latestFrame.map { FrameWatermark(frameID: $0.id, signature: $0.signature) }
        preBatchSignature = latestFrame?.signature
        preBatchWatermark = approveWatermark
        stateMachine.enterActuating(
            observationID: pending.uiContext?.observationID,
            isCompletedStatus: pending.planStatusAfterBatch == .completed,
            watermark: approveWatermark
        )
        syncPhaseToPublishedUI()
        activeTraceID = pending.traceID
        statusMessage = "已确认，正在执行 · \(pending.step.summary)"

        turnTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.stateMachine.generation == gen {
                    self.setActuationPassthrough(false)
                }
            }
            do {
                let allSteps = [pending.step] + pending.remainingSteps
                var effectiveStatus = pending.planStatusAfterBatch
                var narrationCommitted = false
                let completed = try await self.runStepBatch(
                    allSteps,
                    planStatus: pending.planStatusAfterBatch,
                    narration: pending.narration,
                    hasCommittedNarration: &narrationCommitted,
                    effectiveStatusOut: &effectiveStatus,
                    ticket: freshTicket,
                    geometry: PrimaryScreen.currentGeometry() ?? pending.geometry,
                    uiContext: pending.uiContext,
                    bypassFirstStepConfirm: true,
                    generation: gen,
                    traceID: pending.traceID,
                    turnStartedClock: pending.turnStartedClock
                )
                if completed {
                    let approvedSemantic = allSteps.map { $0.semanticLoopSignature(in: pending.uiContext) }
                    await self.advanceAfterBatch(
                        executedSteps: allSteps,
                        semanticSteps: approvedSemantic,
                        status: effectiveStatus,
                        narration: pending.narration,
                        uiContext: pending.uiContext,
                        observationID: pending.uiContext?.observationID,
                        ticket: freshTicket,
                        generation: gen,
                        traceID: pending.traceID,
                        turnStartedClock: pending.turnStartedClock
                    )
                }
            } catch is CancellationError {
                // Interrupted mid-execution
            } catch {
                self.handleTurnFailure(error, generation: gen, traceID: pending.traceID, turnStartedClock: pending.turnStartedClock)
            }
        }
    }

    func cancelGuardrail() {
        guard let pending = pendingGuardrail else { return }
        let blockedSummary = pending.step.summary
        pendingGuardrail = nil
        Stage.record(.guardrailCancelled)
        debugTrace.logEvent("GUARDRAIL", "用户拒绝执行：\(blockedSummary)")
        if let tid = pending.traceID {
            debugTrace.updateTurn(tid) { trace in
                trace.outcome = .interrupted(reason: "用户取消了敏感操作：\(blockedSummary)")
                trace.totalWallMs = DebugTraceStore.ms(pending.turnStartedClock.duration(to: .now))
            }
            debugTrace.persistSnapshotIfDebug()
        }
        gate.interrupt()
        canopy.clearAnnotations()
        timeline.record("user_declined", "User declined confirmation for: \(blockedSummary)", frameID: latestFrame?.id)
        statusMessage = "已取消「\(blockedSummary)」。你可以告诉我要怎么改。"
        finishTurnAndDrainOrIdle(terminalStatus: nil)
    }

    // MARK: - Core Observation -> Model -> Safety -> Actuation Loop

    private func scheduleDecisionTurn(
        generation: UInt64,
        trigger: String,
        adoptedSpeculative: ActiveSpeculativePreflight? = nil
    ) {
        guard isSessionActive, turnTask == nil, stateMachine.generation == generation else {
            adoptedSpeculative?.task.cancel()
            return
        }
        syncPhaseToPublishedUI()
        canopy.setBannerState(useScreen ? .acting : .hidden)
        statusMessage = adoptedSpeculative != nil
            ? (englishSpeech ? "Speculative preflight ready, executing…" : "命中投机预推理，即将执行…")
            : (englishSpeech ? "Observing screen & thinking…" : "正在观察主屏并思考下一步…")

        let speechTimings = pendingSpeechTimings
        pendingSpeechTimings = nil
        let traceID = debugTrace.beginTurn(
            trigger: trigger,
            userText: stateMachine.ledger.primaryGoal,
            provider: provider,
            model: modelName,
            effort: reasoningEffort,
            speechDurationMs: speechTimings?.speechMs,
            endpointToFinalMs: speechTimings?.endpointMs
        )
        activeTraceID = traceID
        let turnStartClock = ContinuousClock.now

        turnTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.executeSingleDecisionTurn(
                    generation: generation,
                    traceID: traceID,
                    turnStartedClock: turnStartClock,
                    adoptedSpeculative: adoptedSpeculative
                )
            } catch is CancellationError {
                adoptedSpeculative?.task.cancel()
                self.debugTrace.updateTurn(traceID) { trace in
                    if case .running = trace.outcome {
                        trace.outcome = .interrupted(reason: "轮次被取消")
                    }
                    trace.totalWallMs = DebugTraceStore.ms(turnStartClock.duration(to: .now))
                }
            } catch {
                adoptedSpeculative?.task.cancel()
                self.handleTurnFailure(error, generation: generation, traceID: traceID, turnStartedClock: turnStartClock)
            }
        }
    }

    private func executeSingleDecisionTurn(
        generation: UInt64,
        traceID: UUID,
        turnStartedClock: ContinuousClock.Instant,
        adoptedSpeculative: ActiveSpeculativePreflight? = nil
    ) async throws {
        guard maxTurnsPerInstruction == 0 || stateMachine.ledger.turnsUsed < maxTurnsPerInstruction else {
            adoptedSpeculative?.task.cancel()
            throw SlimSkydiveError("已达到单次指令连续执行上限（\(maxTurnsPerInstruction) 步）。可继续说话补充，或在设置中调高上限。")
        }

        let ticket = gate.issue()
        let geometry = PrimaryScreen.currentGeometry() ?? PrimaryScreen.fallbackGeometry()

        var currentFrame: LiveScreenFrame?
        var uiContext: UIContextSnapshot?
        var pipelinedFirstOutcome: StreamedStepOutcome?
        var pipelinedFirstFailedFallback = false
        var turnTrackGuard: TemporalEpistemicGate.TrackSnapshot?
        let plan: AgentTurnPlan

        // FAST PATH: Adopt already-streaming Read-Only Speculative Preflight behind Strict Commit Barrier
        // ONLY when causal `mutationEpoch` and live screen `LumaSignature` remain coherent!
        var verifiedSpeculative: (spec: ActiveSpeculativePreflight, out: SpeculativePreflightOutcome)?
        if let spec = adoptedSpeculative, let specOut = try? await spec.task.value {
            try ensureTurnAlive(ticket: ticket, generation: generation)
            var isCoherent = true
            if useScreen, let specSnap = specOut.snapshot {
                let liveEpoch = await worldStateCache.currentEpoch()
                let liveSig = screenStream?.latestRawSignature() ?? latestFrame?.signature
                if specSnap.mutationEpoch != liveEpoch {
                    isCoherent = false
                } else if let liveSig, liveSig.diff(from: specSnap.frame.signature).isMaterialChange {
                    isCoherent = false
                }
            }
            if isCoherent {
                verifiedSpeculative = (spec, specOut)
            } else {
                debugTrace.logEvent("SPEC_CANCEL", "预推理期间屏幕画面发生实质变化，自动回退实时采样以确保准确性")
            }
        }

        if let verified = verifiedSpeculative {
            let spec = verified.spec
            let specOut = verified.out
            let hiddenOverlapMs = max(0, DebugTraceStore.ms(spec.startedClock.duration(to: turnStartedClock)))
            currentFrame = specOut.snapshot?.frame ?? latestFrame
            uiContext = specOut.snapshot?.uiContext
            stateMachine.enterPlanning(observationID: uiContext?.observationID)
            if let cf = currentFrame {
                latestFrame = cf
                observedFrameCount = cf.id
                recordFrameTelemetry(cf, encodedBytes: specOut.snapshot?.somJPEG.count)
            }
            if let snap = uiContext {
                frontmostAppName = snap.frontmostApp
                debugTrace.liveAXApp = snap.frontmostApp
                debugTrace.liveAXElementCount = snap.elements.count
                debugTrace.liveAXScanMs = specOut.snapshot?.perceptionMs ?? 0
            }
            let somCount = uiContext?.elements.count ?? 0
            let curInfo: String
            if let cf = currentFrame {
                let bytes = specOut.snapshot?.somJPEG.count ?? 0
                curInfo = String(format: "#%llu %d×%d SoM=%d (%.1f KB) [投机隐藏 %.0fms]", cf.id, cf.pixelWidth, cf.pixelHeight, somCount, Double(bytes) / 1024.0, hiddenOverlapMs)
            } else {
                curInfo = "无画面"
            }
            Stage.record(.modelTurnStarted)
            Stage.record(.modelPlanParsed)

            let planSummaryLines = [
                "status: \(specOut.plan.status.rawValue) (⚡️Speculative Hit, 提前重叠 \(Int(hiddenOverlapMs))ms)",
                "narration: \(specOut.plan.narration)",
                "annotations: \(specOut.plan.annotations.count)",
                "steps (\(specOut.plan.steps.count)): " + (specOut.plan.steps.isEmpty ? "无" : specOut.plan.steps.map(\.summary).joined(separator: "  →  ")),
            ].joined(separator: "\n")

            debugTrace.updateTurn(traceID) { trace in
                trace.isIncremental = false
                trace.frameCaptureEncodeMs = specOut.snapshot?.somEncodeMs ?? 0
                trace.axSnapshotMs = specOut.snapshot?.perceptionMs ?? 0
                trace.axElementCount = somCount
                trace.axPrewarmed = true
                trace.promptBuildMs = specOut.promptBuildMs
                trace.systemInstruction = specOut.systemInstruction
                trace.turnPrompt = specOut.turnPrompt
                trace.jsonSchema = specOut.jsonSchema
                trace.currentFrameJPEG = specOut.snapshot?.somJPEG
                trace.currentFrameInfo = curInfo
                trace.rawStreamingOutput = specOut.rawReply
                trace.deltaChunkCount = specOut.chunkCount
                trace.ttftMs = specOut.ttftMs
                trace.streamGenerationMs = specOut.streamGenMs
                trace.modelTotalMs = specOut.modelTotalMs
                trace.parseMs = specOut.parseMs
                trace.parsedPlanText = planSummaryLines
                trace.outcome = .running(stage: specOut.plan.steps.isEmpty ? "投机回复就绪" : "释放屏障立即执行…")
                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
            }
            debugTrace.logEvent(
                "SPEC_HIT",
                String(
                    format: "⚡️命中投机预推理 (提前隐藏 %.0f ms, 端点后仅等 %.1f ms 即获完整动作) -> %@ (%d 步)",
                    hiddenOverlapMs,
                    DebugTraceStore.ms(turnStartedClock.duration(to: .now)),
                    specOut.plan.status.rawValue,
                    specOut.plan.steps.count
                )
            )
            plan = specOut.plan
            currentTurnAssistantRawJSON = specOut.rawReply
            currentTurnHistoryUserText = "目标: \(stateMachine.ledger.primaryGoal)"
            currentTurnHistoryThumbnail = specOut.snapshot.flatMap {
                SoMAnnotator.renderCompactThumbnailJPEG(cgImage: $0.frame.cgImage)
            }
        } else {
            var frameCaptureMs = 0.0
            var axScanMs = 0.0
            var usedCacheHit = false
            var modelFrameJPEG: Data?
            var modelFrameDataURL: String?

            if useScreen {
                let hudNorm = (onHUDFrameProvider?()).flatMap { geometry.toNormalized($0) }
                let forceFresh = forceFreshPerceptionNextTurn
                forceFreshPerceptionNextTurn = false
                let tAcquire0 = ContinuousClock.now
                var prepared = await worldStateCache.acquireSnapshot(
                    stream: screenStream,
                    fallbackFrame: latestFrame,
                    geometry: geometry,
                    hudNormRect: hudNorm,
                    lastPointerPoint: lastActuatedPoint,
                    forceFreshPerception: forceFresh
                )
                if prepared == nil, let stream = screenStream {
                    let waitStart = ContinuousClock.now
                    while prepared == nil, waitStart.duration(to: .now) < .milliseconds(1400) {
                        try Task.checkCancellation()
                        try await Task.sleep(for: .milliseconds(35))
                        prepared = await worldStateCache.acquireSnapshot(
                            stream: stream,
                            fallbackFrame: latestFrame,
                            geometry: geometry,
                            hudNormRect: hudNorm,
                            lastPointerPoint: lastActuatedPoint,
                            forceFreshPerception: forceFresh
                        )
                    }
                }
                let acquireWallMs = DebugTraceStore.ms(tAcquire0.duration(to: .now))
                if let prep = prepared {
                    currentFrame = prep.frame
                    uiContext = prep.uiContext
                    modelFrameJPEG = prep.somJPEG
                    modelFrameDataURL = prep.base64DataURL
                    usedCacheHit = prep.wasCacheHit
                    frameCaptureMs = prep.wasCacheHit ? 0.0 : prep.somEncodeMs
                    axScanMs = prep.wasCacheHit ? acquireWallMs : prep.perceptionMs
                    latestFrame = prep.frame
                    observedFrameCount = prep.frame.id
                    recordFrameTelemetry(prep.frame, encodedBytes: prep.somJPEG.count)
                }
                if let snap = uiContext {
                    if goalInitialFullScreen == nil {
                        goalInitialFullScreen = snap.isFullScreen
                    }
                    frontmostAppName = snap.frontmostApp
                    debugTrace.liveAXApp = snap.frontmostApp
                    debugTrace.liveAXElementCount = snap.elements.count
                    debugTrace.liveAXScanMs = axScanMs
                }
            }

            try ensureTurnAlive(ticket: ticket, generation: generation)

            let imageW = currentFrame?.pixelWidth ?? max(1, Int(geometry.quartzFrame.width))
            let imageH = currentFrame?.pixelHeight ?? max(1, Int(geometry.quartzFrame.height))
            let somCount = uiContext?.elements.count ?? 0

            let tPrompt0 = ContinuousClock.now
            let priorTurnsUsed = stateMachine.ledger.turnsUsed
            let activeCommittedPrefix = stateMachine.ledger.committedPrefix
            let stateful = await planner.hasStatefulContext(for: provider) && priorTurnsUsed > 0
            referenceFrame = nil
            let consumedTemporal = pendingTemporalOutcome
            pendingTemporalOutcome = nil
            let consumedZoom = pendingZoomOutcome
            pendingZoomOutcome = nil
            let attachmentRefJPEG = consumedTemporal?.filmstripJPEG ?? consumedZoom?.jpeg
            let enrichedTemporalReport = consumedTemporal.map {
                TemporalObserver.enrichedPromptReport(analysis: $0.analysis, uiContext: uiContext)
            }
            turnTrackGuard = consumedTemporal.flatMap { obs in
                guard obs.analysis.tracks.count >= 2 else { return nil }
                return TemporalEpistemicGate.TrackSnapshot(analysis: obs.analysis)
            }
            let isUnverifiedTemporalTurn = (turnTrackGuard != nil && turnTrackGuard?.isHighConfidenceWinner == false)
            let isAutoWatchGuardTurn = (turnTrackGuard != nil && isAutomatedWatchTask)
            let entityMatches: [EntityMatch] = {
                guard let meta = stateMachine.ledger.thread.latestUserMetadata else { return [] }
                return EntityGrounder.matchOnScreenEntities(
                    utterance: meta.text,
                    alternatives: meta.alternatives,
                    lowConfidenceSpans: meta.lowConfidenceSpans,
                    in: uiContext
                )
            }()
            let consumedCausalDiff = pendingCausalDiff
            pendingCausalDiff = nil
            var causalOutcomeReport: String?
            if let prev = consumedCausalDiff {
                let receiptLine = prev.receipts.joined(separator: " -> ")
                if prev.isReadOnly {
                    causalOutcomeReport = receiptLine
                } else {
                    let uiDelta = SceneGraphGeometry.computeElementDelta(before: prev.uiContext, after: uiContext)
                    let lumaDiff = (prev.signature != nil && currentFrame?.signature != nil)
                        ? currentFrame!.signature.diff(from: prev.signature!)
                        : nil
                    let lumaText: String
                    if let d = lumaDiff {
                        switch d.regime {
                        case .materialTransition: lumaText = "画面显著变化"
                        case .microHighlightOnly: lumaText = "局部微高亮变化"
                        case .none: lumaText = "画面无像素变化"
                        }
                    } else {
                        lumaText = "画面状态已刷新"
                    }
                    causalOutcomeReport = "\(receiptLine) | \(lumaText) | \(uiDelta.compactSummary)"
                    currentTurnHasSemanticDiff = uiDelta.hasStructuralChange || (lumaDiff?.isMaterialChange == true)
                    if currentTurnHasSemanticDiff {
                        stateMachine.ledger.consecutiveNoEffectRepeats = 0
                        stateMachine.ledger.forbiddenDeadActions.removeAll()
                        stateMachine.ledger.forbiddenDeadSignatures.removeAll()
                        loopGuardRecoveriesUsed = 0
                        timeline.removeSystemHints(containing: "produced NO visual change")
                    }
                }
            } else {
                currentTurnHasSemanticDiff = false
            }

            let useNativeWorkspaceTools = (provider == .deepSeek || provider == .openAICompatible)
            let enableWorkspaceExtensions = useNativeWorkspaceTools && !guiOnlyMode
            let hostHome = FileManager.default.homeDirectoryForCurrentUser.path
            let sysInstruction = PromptBuilder.systemInstruction(
                mode: executionMode,
                extensionRules: enableWorkspaceExtensions
                    ? [
                        "LOCAL WORKSPACE TOOLS: Use `read_file` for bounded line-numbered file inspection, `write_file` when creating new multi-line scripts/source files, `edit_file` for targeted in-place patches (avoid shell `sed` slicing loops or rewriting whole files), and `run_command` to execute local CLI tools (compilers, Python, headless renderers, etc.) and inspect real `exitCode`/`stdout`/`stderr`. Sensitive system/credential paths and catastrophic shell commands are blocked; `run_command` and `edit_file` ask user confirmation in copilot mode. Always pass explicit `status` (`completed` or `acting`) on every direct desktop action tool.",
                        "HOST ENVIRONMENT: Current macOS user home directory is `\(hostHome)` (Desktop is `\(hostHome)/Desktop`). Always use `\(hostHome)` or `~` for user paths; never infer usernames from browser profiles or window titles.",
                        "COMPLETION INTEGRITY: NEVER mark `status='completed'` when clicking `Cancel` or dismissing an unfinished dialog. For tasks that ask to create, build, or run a script/scene/program, `write_file` alone is NOT done—execute it via `run_command` (prefer headless CLI execution and opening the generated output/project over fragile file-picker dialogs), inspect real `exitCode`/`stderr` and the visible rendered/output result, fix any errors, and call `finish` only once the complete user goal is verified."
                    ]
                    : (guiOnlyMode
                        ? [
                            "DIRECT GUI WORKFLOW: Operate directly through the active application's GUI (menus, panels, inspectors, viewport, dialogs, and standard keyboard shortcuts). Do NOT waste turns searching for embedded scripting consoles or writing code unless the user explicitly asks for a script."
                        ]
                        : [])
            )
            let isAppendOnlyContinuation = useNativeWorkspaceTools && !activeTaskHistory.isEmpty
            currentTurnWasAppendOnlyNative = useNativeWorkspaceTools
            let goalChanged = stateMachine.ledger.primaryGoal != lastHistoryGoalText
            let verdictNote: String? = (useNativeWorkspaceTools && reviewCoordinator.currentToolSurface == .verdictOnly)
                ? "Inspection budget complete. Now decide strictly between `finish(summary)` (if all checks & visual quality pass) or `request_repair(defects)` (listing concrete issues to fix)."
                : nil
            let explorationNote: String? = (stagnationTracker.consecutiveCommandsWithoutFileEdit >= 4)
                ? "Several consecutive shell commands completed without modifying any file. Consolidate remaining checks into one command and proceed to implementation."
                : nil
            let promptText: String
            if useNativeWorkspaceTools && reviewCoordinator.phase == .verifying && activeTaskHistory.isEmpty {
                promptText = StagedReviewCoordinator.verificationPrompt(
                    goal: stateMachine.ledger.primaryGoal,
                    priorDefects: reviewCoordinator.lastReviewFeedback,
                    hasVisualAttachment: modelFrameJPEG != nil
                )
            } else if useNativeWorkspaceTools && reviewCoordinator.phase == .repairing && activeTaskHistory.isEmpty,
                let defects = reviewCoordinator.lastReviewFeedback
            {
                promptText = StagedReviewCoordinator.repairPrompt(
                    goal: stateMachine.ledger.primaryGoal,
                    defects: defects,
                    cycle: reviewCoordinator.repairCyclesUsed,
                    maxCycles: reviewCoordinator.maxRepairCycles,
                    hasVisualAttachment: modelFrameJPEG != nil
                )
            } else if isAppendOnlyContinuation {
                let prevHadToolOutputs = activeTaskHistory.last?.toolInteractions.isEmpty == false
                promptText = PromptBuilder.buildDeltaTurnPrompt(
                    turnNumber: activeTaskHistory.count + 1,
                    maxTurns: maxTurnsPerInstruction,
                    goalUpdate: goalChanged ? stateMachine.ledger.primaryGoal : nil,
                    forbiddenDeadActions: stateMachine.ledger.forbiddenDeadActions,
                    progressNote: verdictNote ?? explorationNote,
                    visualOutcomeNote: prevHadToolOutputs ? nil : causalOutcomeReport,
                    entityMatches: entityMatches,
                    zoomReport: consumedZoom?.report,
                    temporalObservationReport: enrichedTemporalReport,
                    uiContext: uiContext,
                    frameID: currentFrame?.id
                )
            } else {
                promptText = try PromptBuilder.buildTurnPrompt(
                    timeline: timeline,
                    activeGoal: stateMachine.ledger.primaryGoal,
                    committedPrefix: activeCommittedPrefix,
                    forbiddenDeadActions: stateMachine.ledger.forbiddenDeadActions,
                    lastActionOutcome: causalOutcomeReport,
                    entityMatches: entityMatches,
                    zoomReport: consumedZoom?.report,
                    temporalObservationReport: enrichedTemporalReport,
                    uiContext: uiContext,
                    frameID: currentFrame?.id,
                    imageWidth: imageW,
                    imageHeight: imageH,
                    hasReferenceFrame: attachmentRefJPEG != nil,
                    incrementalOnly: stateful,
                    hasActiveHistoryTurns: !activeTaskHistory.isEmpty
                )
            }
            let promptBuildMs = DebugTraceStore.ms(tPrompt0.duration(to: .now))

            // In native tool mode, preserve the EXACT immutable `user` prompt (with compact thumbnail)
            // so DeepSeek/OpenAI KV prefix caching hits across consecutive turns without rewriting history.
            let compactThumb = currentFrame.flatMap {
                SoMAnnotator.renderCompactThumbnailJPEG(cgImage: $0.cgImage)
            }
            if useNativeWorkspaceTools {
                currentTurnHistoryUserText = promptText
                currentTurnHistoryThumbnail = compactThumb
            } else {
                var historyUserParts: [String] = []
                if let outcome = causalOutcomeReport { historyUserParts.append("结果: \(outcome)") }
                if let z = consumedZoom {
                    historyUserParts.append("已放大ROI: (\(z.roi.x),\(z.roi.y) \(z.roi.width)×\(z.roi.height))")
                }
                if let obs = consumedTemporal {
                    historyUserParts.append(obs.receipt)
                }
                let compactGoal = String(stateMachine.ledger.primaryGoal.prefix(96)).replacingOccurrences(of: "\n", with: " ")
                historyUserParts.append("目标: \(compactGoal)")
                if let win = uiContext?.windowTitle, !win.isEmpty {
                    historyUserParts.append("窗口: \"\(String(win.prefix(48)))\"")
                }
                currentTurnHistoryUserText = historyUserParts.joined(separator: " | ")
                currentTurnHistoryThumbnail = compactThumb
            }
            lastHistoryGoalText = stateMachine.ledger.primaryGoal

            let useElevatedEffort = elevatedEffortTurnsRemaining > 0
            if elevatedEffortTurnsRemaining > 0 {
                elevatedEffortTurnsRemaining -= 1
            }
            let isFastStructuredContinuation = !useElevatedEffort
                && consumedZoom == nil
                && stateMachine.ledger.consecutiveNoEffectRepeats == 0
                && stateMachine.ledger.consecutiveStepFailures == 0
                && (useNativeWorkspaceTools || consumedTemporal != nil || currentTurnHasSemanticDiff)
            let effectiveEffort = PlannerRequest.effectiveEffortForTurn(
                configured: reasoningEffort,
                historyTurnCount: activeTaskHistory.count,
                isFastStructuredContinuation: isFastStructuredContinuation
            )
            debugTrace.updateTurn(traceID) { trace in
                trace.effort = effectiveEffort.rawValue
            }
            let turnToolSurface: ToolSurface = useNativeWorkspaceTools
                ? (guiOnlyMode ? .guiOnly : reviewCoordinator.currentToolSurface)
                : .full
            let query = PlannerRequest(
                provider: provider,
                model: modelName,
                effort: effectiveEffort,
                baseURL: customBaseURL,
                systemInstruction: sysInstruction,
                historyTurns: activeTaskHistory,
                turnPrompt: promptText,
                referenceFrameJPEG: attachmentRefJPEG,
                currentFrameJPEG: modelFrameJPEG,
                currentFrameDataURL: modelFrameDataURL,
                isIncrementalTurn: stateful,
                toolSurface: turnToolSurface
            )

            let curInfo: String
            if let cf = currentFrame {
                let bytes = modelFrameJPEG?.count ?? 0
                let cacheTag = usedCacheHit ? " [Cache 0ms]" : ""
                curInfo = String(format: "#%llu %d×%d SoM=%d (%.1f KB)%@", cf.id, cf.pixelWidth, cf.pixelHeight, somCount, Double(bytes) / 1024.0, cacheTag)
            } else {
                curInfo = "无画面"
            }
            let refInfo: String? = consumedTemporal.map {
                String(
                    format: "3×3 时序故事板 (%d帧 @30fps, %dms, %.1f KB)",
                    $0.analysis.totalFrames,
                    $0.analysis.durationMs,
                    Double($0.filmstripJPEG?.count ?? 0) / 1024.0
                )
            } ?? consumedZoom.map {
                String(
                    format: "高清 ROI 放大图 (%d,%d %d×%d, %.1f KB)",
                    $0.roi.x, $0.roi.y, $0.roi.width, $0.roi.height,
                    Double($0.jpeg.count) / 1024.0
                )
            }

            let capturedHistoryCount = activeTaskHistory.count
            let capturedHistoryThumb = activeTaskHistory.last?.imageJPEG != nil
            let capturedOutcomeSnapshot = causalOutcomeReport
            let capturedDeadSnapshot = stateMachine.ledger.forbiddenDeadActions
            debugTrace.updateTurn(traceID) { trace in
                trace.isIncremental = stateful
                trace.historyTurnCount = capturedHistoryCount
                trace.historyHasThumbnail = capturedHistoryThumb
                trace.lastActionOutcomeSnapshot = capturedOutcomeSnapshot
                trace.forbiddenDeadSnapshot = capturedDeadSnapshot
                trace.protocolMode = useNativeWorkspaceTools ? "Native Tools" : "JSON"
                trace.toolSchemaCount = useNativeWorkspaceTools
                    ? ToolRegistry.openAIToolsJSONObjects(toolSurface: turnToolSurface).count
                    : 0
                trace.frameCaptureEncodeMs = frameCaptureMs
                trace.axSnapshotMs = axScanMs
                trace.axElementCount = somCount
                trace.axPrewarmed = usedCacheHit
                trace.promptBuildMs = promptBuildMs
                trace.systemInstruction = sysInstruction
                trace.turnPrompt = promptText
                trace.jsonSchema = query.jsonSchema
                trace.currentFrameJPEG = modelFrameJPEG
                trace.currentFrameInfo = curInfo
                trace.referenceFrameJPEG = attachmentRefJPEG
                trace.referenceFrameInfo = refInfo
                trace.outcome = .running(stage: "等待模型首字 (TTFT)…")
            }
            debugTrace.logEvent(
                "MODEL_REQ",
                String(
                    format: "发送请求 -> %@ (effort=%@) | 图=%@ | 记忆=%d轮(含缩略图:%@) | 感知=%d项 (%.1fms) | prompt=%d字",
                    modelName,
                    effectiveEffort.rawValue,
                    curInfo,
                    activeTaskHistory.count,
                    activeTaskHistory.last?.imageJPEG != nil ? "是" : "否",
                    somCount,
                    axScanMs,
                    promptText.count
                )
            )

            Stage.record(.modelTurnStarted)
            stateMachine.enterPlanning(observationID: uiContext?.observationID)

            let tModel0 = ContinuousClock.now
            let firstTokenInstant = Latest<ContinuousClock.Instant>()
            let chunkCounter = Latest<Int>(0)
            let firstStepPipelined = Latest<Bool>(false)
            let streamedStepCandidateBox = Latest<AgentStep>()
            let streamedStepTaskBox = Latest<Task<StreamedStepOutcome?, any Error>>()
            let streamedCancellerBox = activeStreamedStepCanceller
            let curMode = executionMode
            let localActuator = actuator
            let localInspector = axInspector
            let localCache = worldStateCache
            let localGate = gate
            let snapContext = uiContext
            let desiredFS = goalInitialFullScreen.map { !$0 }
            let smSnapshot = stateMachine
            let forbiddenSnapshot = stateMachine.ledger.forbiddenDeadActions
            let forbiddenSigSnapshot = stateMachine.ledger.forbiddenDeadSignatures
            let allowsSSEPipeline = !useNativeWorkspaceTools
            let streamWatermarkSource = currentFrame ?? latestFrame
            let streamWatermark = streamWatermarkSource.map { FrameWatermark(frameID: $0.id, signature: $0.signature) }

            let plannedTurn: PlannedTurnResult
            do {
                plannedTurn = try await planner.planTurn(query, onPartialText: { [weak self] partialJSON in
                    let now = ContinuousClock.now
                    var recordedFirst: Double?
                    if firstTokenInstant.load() == nil {
                        firstTokenInstant.replace(now)
                        recordedFirst = DebugTraceStore.ms(tModel0.duration(to: now))
                    }
                    let nextCount = (chunkCounter.load() ?? 0) + 1
                    chunkCounter.replace(nextCount)
                    let preview = Self.extractStreamingNarrationPreview(from: partialJSON)

                    var newlyPipelinedStep: AgentStep?
                    if allowsSSEPipeline,
                        curMode == .copilot,
                        !isUnverifiedTemporalTurn,
                        !isAutoWatchGuardTurn,
                        firstStepPipelined.load() != true,
                        localGate.isValid(ticket),
                        let firstStep = AgentTurnPlan.extractFirstStreamingStep(from: partialJSON),
                        !Self.isPassiveInspectionStep(firstStep),
                        !firstStep.isWorkspaceTool,
                        SafetyPolicy.evaluate(step: firstStep, context: snapContext, mode: .copilot) == .allow
                    {
                        let firstSig = firstStep.semanticLoopSignature(in: snapContext)
                        let isNavOnly = Self.isRepeatableNavigationBatch([firstStep])
                        let repeatedPrefix = !isNavOnly && (
                            smSnapshot.ledger.recentExecutedBatches.suffix(5).filter { $0.first == firstStep }.count >= 2
                                || smSnapshot.ledger.recentSemanticBatches.suffix(6).filter { $0.first == firstSig }.count >= 2
                        )
                        let loopBlocked = forbiddenSnapshot.contains(firstStep.summary)
                            || forbiddenSigSnapshot.contains(firstSig)
                            || repeatedPrefix
                            || smSnapshot.evaluateLoopGuard(
                                steps: [firstStep],
                                semanticSignatures: [firstSig],
                                isRepeatableNavigationOnly: isNavOnly
                            ).shouldTrip
                        if !loopBlocked {
                            firstStepPipelined.replace(true)
                            streamedStepCandidateBox.replace(firstStep)
                            newlyPipelinedStep = firstStep
                            let stepTask = Task<StreamedStepOutcome?, any Error> { [weak self] in
                                let dyn = await localActuator.dynamicSafetyRecheck(
                                    for: firstStep,
                                    geometry: geometry,
                                    uiContext: snapContext,
                                    mode: .copilot
                                )
                                guard dyn == .allow, localGate.isValid(ticket), !Task.isCancelled else {
                                    return nil
                                }
                                let preTopo = localInspector.currentWindowTopology(geometry: geometry)
                                await MainActor.run {
                                    guard let self, self.stateMachine.generation == generation else { return }
                                    self.preBatchSignature = streamWatermarkSource?.signature
                                    self.preBatchWatermark = streamWatermark
                                    self.setActuationPassthrough(true)
                                    self.statusMessage = "正在执行 · \(firstStep.summary)"
                                }
                                let tStep0 = ContinuousClock.now
                                do {
                                    let execRes = try await localActuator.execute(
                                        firstStep,
                                        ticket: ticket,
                                        gate: localGate,
                                        geometry: geometry,
                                        uiContext: snapContext,
                                        desiredFullScreen: desiredFS
                                    )
                                    let stepMs = DebugTraceStore.ms(tStep0.duration(to: .now))
                                    switch firstStep {
                                    case .wait, .move:
                                        break
                                    default:
                                        await MainActor.run { [weak self] in
                                            if let self, let stream = self.screenStream {
                                                self.causalEpisodeFloorMs = max(self.causalEpisodeFloorMs, stream.currentElapsedMs())
                                            }
                                        }
                                        await localCache.bumpMutationEpoch()
                                    }
                                    await MainActor.run {
                                        if self?.stateMachine.generation == generation {
                                            self?.setActuationPassthrough(false)
                                        }
                                    }
                                    return StreamedStepOutcome(
                                        step: firstStep,
                                        receipt: execRes.receipt,
                                        actuatedPoint: execRes.actuatedPoint,
                                        durationMs: stepMs,
                                        preStepTopology: preTopo
                                    )
                                } catch {
                                    await MainActor.run {
                                        if self?.stateMachine.generation == generation {
                                            self?.setActuationPassthrough(false)
                                        }
                                    }
                                    throw error
                                }
                            }
                            streamedStepTaskBox.replace(stepTask)
                            streamedCancellerBox.replace {
                                stepTask.cancel()
                            }
                        }
                    }
                    let pipelinedSummary = newlyPipelinedStep?.summary

                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if let ttft = recordedFirst {
                            self.debugTrace.logEvent("MODEL_TTFT", String(format: "收到首个流式 Token (TTFT = %.1f ms)", ttft))
                        }
                        if let pipelinedSummary {
                            self.debugTrace.logEvent("SSE_PIPELINE", "SSE 首步闭合即刻并行执行 -> \(pipelinedSummary)")
                        }
                        self.debugTrace.updateTurn(traceID) { trace in
                            if let ttft = recordedFirst {
                                trace.ttftMs = ttft
                                trace.outcome = .running(stage: "模型流式输出中…")
                            }
                            trace.rawStreamingOutput = partialJSON
                            trace.deltaChunkCount = nextCount
                            trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                        }
                        if let preview, self.stateMachine.generation == generation, self.stateMachine.phase.isActivelyWorking {
                            self.statusMessage = preview
                        }
                    }
                }, canRetrySafely: { [gate] in !Task.isCancelled && gate.isValid(ticket) })
            } catch {
                _ = streamedCancellerBox.take()
                streamedStepTaskBox.load()?.cancel()
                throw error
            }

            let tModelDone = ContinuousClock.now
            let modelTotalMs = DebugTraceStore.ms(tModel0.duration(to: tModelDone))
            let ttftVal = firstTokenInstant.load().map { DebugTraceStore.ms(tModel0.duration(to: $0)) } ?? modelTotalMs
            let streamGenMs = max(0, modelTotalMs - ttftVal)

            try ensureTurnAlive(ticket: ticket, generation: generation)

            let rawReply = plannedTurn.rawReply
            let parsed = plannedTurn.plan
            let parseMs = 0.0
            let toolCallTraces = plannedTurn.toolCalls.map {
                ToolCallTrace(id: $0.id, name: $0.name, argumentsJSON: $0.argumentsJSON)
            }
            if plannedTurn.retry == .format {
                debugTrace.logEvent("PARSE_RETRY", "触发重试 (\(plannedTurn.protocolMode)): \(plannedTurn.retryReason ?? "format")")
            }
            Stage.record(.modelPlanParsed)

            let planSummaryLines = [
                "protocol: \(plannedTurn.protocolMode)" + (plannedTurn.finishReason.map { " | finish=\($0)" } ?? ""),
                "status: \(parsed.status.rawValue)",
                "narration: \(parsed.narration)",
                "annotations: \(parsed.annotations.count)",
                "steps (\(parsed.steps.count)): " + (parsed.steps.isEmpty ? "无" : parsed.steps.map(\.summary).joined(separator: "  →  ")),
            ].joined(separator: "\n")

            debugTrace.updateTurn(traceID) { trace in
                trace.protocolMode = plannedTurn.protocolMode
                trace.toolSchemaCount = plannedTurn.toolSchemaCount
                trace.finishReason = plannedTurn.finishReason
                trace.usage = plannedTurn.usage
                trace.toolCalls = toolCallTraces
                trace.reasoningOutput = plannedTurn.reasoningContent
                if plannedTurn.retry != nil {
                    trace.retryCount += 1
                    trace.retryReason = plannedTurn.retryReason
                    trace.firstAttemptRawOutput = plannedTurn.firstAttemptRaw
                }
                trace.rawStreamingOutput = rawReply
                trace.ttftMs = ttftVal
                trace.streamGenerationMs = streamGenMs
                trace.modelTotalMs = modelTotalMs
                trace.parseMs = parseMs
                trace.parsedPlanText = planSummaryLines
                trace.outcome = .running(stage: parsed.steps.isEmpty ? "模型回复完成" : "执行动作队列…")
                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
            }
            let usageNote = plannedTurn.usage.map { u in
                let hit = u.cacheHitRatio.map { String(format: " hit=%.0f%%", $0 * 100) } ?? ""
                return " | tokens=\(u.promptTokens)/\(u.completionTokens)\(hit)"
            } ?? ""
            debugTrace.logEvent(
                "MODEL_DONE",
                String(format: "推理完成 [%@] (总计 %.1f ms = TTFT %.1f ms + 流 %.1f ms) -> %@ (%d 步)%@", plannedTurn.protocolMode, modelTotalMs, ttftVal, streamGenMs, parsed.status.rawValue, parsed.steps.count, usageNote)
            )
            plan = parsed
            currentTurnAssistantRawJSON = rawReply
            currentTurnActionToolCalls = plannedTurn.toolCalls.filter {
                !["finish", "ask_user", "annotate", "request_repair"].contains($0.name)
            }
            lastTurnRepairDefects = parsed.repairDefects
            currentTurnToolInteractions.removeAll()

            if let stepTask = streamedStepTaskBox.load() {
                defer { _ = streamedCancellerBox.take() }
                if parsed.steps.first == streamedStepCandidateBox.load() {
                    do {
                        pipelinedFirstOutcome = try await stepTask.value
                    } catch let stepErr as SlimSkydiveError where stateMachine.ledger.consecutiveStepFailures < 1 {
                        try ensureTurnAlive(ticket: ticket, generation: generation)
                        stateMachine.ledger.consecutiveStepFailures += 1
                        let failedSummary = parsed.steps.first?.summary ?? "首步"
                        let errReceipt = "\(failedSummary) 未成功：\(stepErr.message)"
                        timeline.record("step_error", errReceipt, frameID: latestFrame?.id)
                        debugTrace.updateTurn(traceID) { trace in
                            trace.stepTraces.append(
                                StepTrace(
                                    index: trace.stepTraces.count + 1,
                                    summary: failedSummary,
                                    safetyDecision: "自动放行",
                                    durationMs: 0,
                                    result: "失败回退 -> \(stepErr.message)"
                                )
                            )
                        }
                        debugTrace.logEvent("STEP_FALLBACK", errReceipt)
                        pipelinedFirstFailedFallback = true
                    }
                } else {
                    stepTask.cancel()
                }
            }
        }

        try ensureTurnAlive(ticket: ticket, generation: generation)
        // Hard Epistemic Safety Gate (Layer 4): NEVER rely on prose prompts alone to stop blind guessing
        // when `observe` tracked >= 2 objects without a high-confidence, cycle-consistent reveal lock!
        if TemporalEpistemicGate.shouldBlockBlindClick(
            steps: plan.steps,
            snapshot: turnTrackGuard,
            uiContext: uiContext,
            isAutomatedWatchTurn: isAutomatedWatchTask
        ), let guardState = turnTrackGuard {
            if useScreen {
                let warnBox = OverlayAnnotation(
                    kind: .box,
                    x: guardState.roi.x,
                    y: guardState.roi.y,
                    width: guardState.roi.width,
                    height: guardState.roi.height,
                    text: guardState.isHighConfidenceWinner
                        ? (englishSpeech ? "Blocked off-target click" : "拦截非★目标误点")
                        : (englishSpeech ? "Low-confidence track · Blocked guess" : "低置信追踪 · 已拦截盲猜")
                )
                canopy.showAnnotations([warnBox], geometry: geometry, amberHighlight: true, autoClearSeconds: 10.0)
            }
            let blockMsg: String = {
                if englishSpeech {
                    return guardState.isHighConfidenceWinner
                        ? "Blocked an automated click away from the locked target to avoid a wrong pick."
                        : "Low-confidence tracking on this round (fast crossing or unclear reveal); paused instead of guessing blindly."
                }
                return guardState.isHighConfidenceWinner
                    ? "检测到自动盯屏轮次试图点击非 ★ 锁定目标，已安全拦截以避免误选。"
                    : "本轮追踪置信度偏低（高速交叉或起始露球不清晰），已拦截盲猜点击以避免误选扣分，请手动选择或继续下一轮。"
            }()
            timeline.record("assistant", blockMsg, frameID: currentFrame?.id)
            debugTrace.logEvent(
                "EPISTEMIC_GATE",
                guardState.isHighConfidenceWinner
                    ? "拦截非★目标误点：\(plan.steps.map(\.summary).joined(separator: " -> "))"
                    : "拦截低置信盲猜点击：\(plan.steps.map(\.summary).joined(separator: " -> "))"
            )
            debugTrace.updateTurn(traceID) { trace in
                trace.outcome = .completed(status: "低置信度硬门禁拦截盲猜")
                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
            }
            debugTrace.persistSnapshotIfDebug()
            statusMessage = blockMsg
            showReadingReply(label: englishSpeech ? "Notice" : "提醒", text: blockMsg, isWarning: true)
            finishTurnAndDrainOrIdle(terminalStatus: .needsUser, assistantNarration: blockMsg)
            return
        }

        let wantsContinuousRearm: Bool = {
            if let explicit = plan.watch { return explicit }
            return continuousWatchEnabled
        }()
        let autoRearmROI = useScreen
            ? TemporalEpistemicGate.shouldAutoRearmAfterClick(
                steps: plan.steps,
                status: plan.status,
                continuousWatchRequested: wantsContinuousRearm,
                snapshot: turnTrackGuard,
                uiContext: uiContext
            )
            : nil

        let isAutoStepFallback = !plan.steps.isEmpty && plan.narration == plan.steps.first?.summary
        let hudStatusText = isAutoStepFallback
            ? (plan.steps.first?.humanDisplaySummary(in: uiContext) ?? plan.narration)
            : plan.narration
        statusMessage = hudStatusText
        if plan.status == .completed || plan.status == .needsUser {
            let replyLabel = plan.status == .needsUser
                ? (englishSpeech ? "Needs Input" : "需要你确认")
                : (englishSpeech ? "Assistant" : "助手")
            showReadingReply(
                label: replyLabel,
                text: hudStatusText,
                isWarning: plan.status == .needsUser,
                autoDismissSeconds: plan.status == .needsUser ? 12.0 : 5.5
            )
        } else {
            dismissReadingReply()
        }
        if let watchToggle = plan.watch {
            setContinuousWatch(watchToggle)
        }
        var hasCommittedAssistantNarration = false

        if useScreen && !plan.annotations.isEmpty {
            let persistDuration: Double? = (executionMode == .guideOnly || plan.status != .acting) ? 18.0 : 6.0
            canopy.showAnnotations(
                plan.annotations,
                geometry: geometry,
                autoClearSeconds: persistDuration
            )
        } else if !plan.steps.isEmpty {
            canopy.clearAnnotations()
        }

        if pipelinedFirstFailedFallback {
            if !plan.narration.isEmpty {
                timeline.record("assistant", plan.narration, frameID: currentFrame?.id)
                hasCommittedAssistantNarration = true
            }
            let fallbackSig = plan.steps.prefix(1).map { $0.semanticLoopSignature(in: uiContext) }
            await advanceAfterBatch(
                executedSteps: Array(plan.steps.prefix(1)),
                semanticSteps: fallbackSig,
                status: .acting,
                narration: plan.narration,
                uiContext: uiContext,
                observationID: uiContext?.observationID,
                ticket: ticket,
                generation: generation,
                traceID: traceID,
                turnStartedClock: turnStartedClock
            )
            return
        }

        // Deterministic Loop / Oscillation / Closed-Loop Duplicate Breaker via `TurnStateMachine`
        // ALWAYS runs unconditionally (even if SSE streaming already pipelined `steps[0]`) so repeated batches never bypass熔断!
        let isRepeatableNavigationOnly = Self.isRepeatableNavigationBatch(plan.steps)
        let currentSemanticSig = plan.steps.map { $0.semanticLoopSignature(in: uiContext) }
        let loopEval = stateMachine.evaluateLoopGuard(
            steps: plan.steps,
            semanticSignatures: currentSemanticSig,
            isRepeatableNavigationOnly: isRepeatableNavigationOnly
        )
        if loopEval.shouldTrip {
            let blockedSummary = plan.steps.map(\.summary).joined(separator: " -> ")
            if loopGuardRecoveriesUsed < 2 && totalLoopRecoveriesUsed < 8 && !plan.steps.isEmpty && !Task.isCancelled {
                loopGuardRecoveriesUsed += 1
                totalLoopRecoveriesUsed += 1
                let recoveryMsg = "BLOCKED (loop guard \(loopGuardRecoveriesUsed)/2): \(blockedSummary) was NOT executed because it repeated a prior or ineffective step. Inspect the current screenshot and labels/tooltips carefully: if targeting a small/unlabelled icon or toolbar strip, call `zoom` on that region first to read exact global 0..1000 coordinates; otherwise pick a clearly different control, coordinate, or shortcut."
                if !currentTurnActionToolCalls.isEmpty {
                    currentTurnToolInteractions = currentTurnActionToolCalls.map { tc in
                        ToolInteractionHistoryItem(
                            id: tc.id,
                            name: tc.name,
                            argumentsJSON: tc.argumentsJSON,
                            result: recoveryMsg
                        )
                    }
                }
                timeline.record("system_hint", recoveryMsg, frameID: currentFrame?.id)
                lastActionReceipt = recoveryMsg
                pendingCausalDiff = PendingCausalDiff(
                    uiContext: uiContext,
                    signature: nil,
                    receipts: [recoveryMsg],
                    isReadOnly: true
                )
                elevatedEffortTurnsRemaining = max(elevatedEffortTurnsRemaining, 3)
                debugTrace.logEvent("LOOP_RECOVER", "拦截重复动作并回传模型自纠 (\(loopGuardRecoveriesUsed)/2)：\(blockedSummary)")
                await advanceAfterBatch(
                    executedSteps: [],
                    semanticSteps: [],
                    status: .acting,
                    narration: plan.narration,
                    uiContext: uiContext,
                    observationID: uiContext?.observationID,
                    ticket: ticket,
                    generation: generation,
                    traceID: traceID,
                    turnStartedClock: turnStartedClock
                )
                return
            }
            let stopMsg = loopEval.isClosedLoopDuplicate
                ? "上一步操作未引起界面响应，已避免重复无效动作并等待你下一步指示。"
                : "检测到连续重复或往复震荡操作但未推进任务，已自动停下等待你补充说明。"
            debugTrace.updateTurn(traceID) { trace in
                trace.outcome = .completed(status: "防震荡循环熔断暂停")
                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
            }
            let pipeNote = pipelinedFirstOutcome != nil ? " [已拦截后续步]" : ""
            debugTrace.logEvent("LOOP_GUARD", "检测到重复/震荡或无效复核动作，自动熔断\(pipeNote)：\(plan.steps.map(\.summary).joined(separator: " -> "))")
            debugTrace.persistSnapshotIfDebug()
            statusMessage = stopMsg
            showReadingReply(label: "已暂停", text: stopMsg, isWarning: true)
            finishTurnAndDrainOrIdle(terminalStatus: nil)
            return
        }

        // Execute Micro-Batch Steps (skipping `steps[0]` if SSE Streaming Step Pipeline already executed it in parallel!)
        let watermarkSource = currentFrame ?? latestFrame
        let batchWatermark = watermarkSource.map { FrameWatermark(frameID: $0.id, signature: $0.signature) }
        if pipelinedFirstOutcome == nil {
            preBatchSignature = watermarkSource?.signature
            preBatchWatermark = batchWatermark
        }
        stateMachine.enterActuating(
            observationID: uiContext?.observationID,
            isCompletedStatus: plan.status == .completed,
            watermark: preBatchWatermark ?? batchWatermark
        )
        syncPhaseToPublishedUI()

        var remainingSteps = plan.steps
        var seedTopology: WindowTopologyFingerprint?
        var seedClickedRef: String?
        var seedTriggeredUI = false

        if remainingSteps.isEmpty, !plan.narration.isEmpty {
            timeline.record("assistant", plan.narration, frameID: currentFrame?.id)
            hasCommittedAssistantNarration = true
        }

        if let doneFirst = pipelinedFirstOutcome {
            try ensureTurnAlive(ticket: ticket, generation: generation)
            if !hasCommittedAssistantNarration, !plan.narration.isEmpty {
                timeline.record("assistant", plan.narration, frameID: currentFrame?.id)
                hasCommittedAssistantNarration = true
            }
            remainingSteps = Array(plan.steps.dropFirst())
            seedTopology = doneFirst.preStepTopology
            if case .click(let clickedRef, _, _, let btn, let cnt, _) = doneFirst.step, btn == .left, cnt == 1 {
                seedClickedRef = clickedRef.map(UIElementSnapshot.normalizeRef)
            }
            switch doneFirst.step {
            case .click, .hotkey, .invokeMenu:
                seedTriggeredUI = true
            default:
                seedTriggeredUI = false
            }
            if let pt = doneFirst.actuatedPoint {
                lastActuatedPoint = pt
            } else if case .openApp = doneFirst.step {
                lastActuatedPoint = nil
            } else if case .openURL = doneFirst.step {
                lastActuatedPoint = nil
            }
            stateMachine.ledger.consecutiveStepFailures = 0
            lastActionReceipt = doneFirst.receipt
            let firstSemanticReceipt = doneFirst.step.resolvedSemanticSummary(in: uiContext) + " 已执行"
            timeline.record("executed", firstSemanticReceipt, frameID: latestFrame?.id)
            debugTrace.updateTurn(traceID) { trace in
                trace.actuationTotalMs += doneFirst.durationMs
                trace.stepTraces.append(
                    StepTrace(
                        index: trace.stepTraces.count + 1,
                        summary: "\(doneFirst.step.summary) [SSE流式并行]",
                        safetyDecision: "自动放行",
                        durationMs: doneFirst.durationMs,
                        result: doneFirst.receipt
                    )
                )
                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
            }
            debugTrace.logEvent(
                "ACTUATOR",
                String(format: "%@ [SSE流式并行] 完成 (%.1f ms)", doneFirst.step.summary, doneFirst.durationMs)
            )
        }

        var effectiveStatus = plan.status
        let finishedAllSteps = try await runStepBatch(
            remainingSteps,
            planStatus: plan.status,
            narration: plan.narration,
            hasCommittedNarration: &hasCommittedAssistantNarration,
            effectiveStatusOut: &effectiveStatus,
            ticket: ticket,
            geometry: geometry,
            uiContext: uiContext,
            bypassFirstStepConfirm: false,
            priorTopology: seedTopology,
            priorClickedRef: seedClickedRef,
            priorTriggeredUI: seedTriggeredUI,
            generation: generation,
            traceID: traceID,
            turnStartedClock: turnStartedClock
        )

        if finishedAllSteps {
            await advanceAfterBatch(
                executedSteps: plan.steps,
                semanticSteps: currentSemanticSig,
                status: effectiveStatus,
                narration: plan.narration,
                uiContext: uiContext,
                observationID: uiContext?.observationID,
                autoRearmROI: autoRearmROI,
                ticket: ticket,
                generation: generation,
                traceID: traceID,
                turnStartedClock: turnStartedClock
            )
        }
    }

    private func runStepBatch(
        _ steps: [AgentStep],
        planStatus: PlanStatus,
        narration: String,
        hasCommittedNarration: inout Bool,
        effectiveStatusOut: inout PlanStatus,
        ticket: ActionGate.Ticket,
        geometry: CaptureGeometry,
        uiContext: UIContextSnapshot?,
        bypassFirstStepConfirm: Bool,
        priorTopology: WindowTopologyFingerprint? = nil,
        priorClickedRef: String? = nil,
        priorTriggeredUI: Bool = false,
        generation: UInt64,
        traceID: UUID?,
        turnStartedClock: ContinuousClock.Instant
    ) async throws -> Bool {
        guard !steps.isEmpty else { return true }
        let baseToolCallIndex = currentTurnToolInteractions.count
        referenceFrame = nil
        currentBatchObservedDynamicMotion = false
        pendingWorkspaceReceipts.removeAll()
        var previouslyClickedRefInBatch = priorClickedRef
        var previousStepTriggeredUI = priorTriggeredUI
        let initialTopology = priorTopology ?? ((steps.count > 1 && useScreen)
            ? axInspector.currentWindowTopology(geometry: geometry)
            : nil)

        for (index, step) in steps.enumerated() {
            try ensureTurnAlive(ticket: ticket, generation: generation)

            // Intra-Batch Window / Modal Mutation Fence:
            // If a preceding step (including an SSE-pipelined `steps[0]`) popped up a new modal sheet/dialog or switched windows,
            // automatically truncate any remaining steps that still target stale pre-modal `#ref`s or coordinates!
            if (index > 0 || priorTopology != nil),
                Self.stepDependsOnPriorViewport(step),
                let initTopo = initialTopology,
                let liveTopo = axInspector.currentWindowTopology(geometry: geometry),
                (liveTopo.pid != initTopo.pid || liveTopo.modalCount > initTopo.modalCount)
            {
                debugTrace.logEvent(
                    "BATCH_FENCE",
                    "检测到步间弹出新模态框或切换窗口 (modals \(initTopo.modalCount)→\(liveTopo.modalCount))，自动截断剩余旧步骤进入重观察"
                )
                effectiveStatusOut = .acting
                return true
            }

            var safetyLabel = "已确认放行"
            var safetyReason: String?
            if !(bypassFirstStepConfirm && index == 0) {
                var safety = SafetyPolicy.evaluate(
                    step: step,
                    context: uiContext,
                    mode: executionMode,
                    priorFocusedRef: previouslyClickedRefInBatch
                )
                if safety == .allow {
                    safety = await actuator.dynamicSafetyRecheck(
                        for: step,
                        geometry: geometry,
                        uiContext: uiContext,
                        mode: executionMode,
                        priorFocusedRef: previouslyClickedRefInBatch
                    )
                }

                switch safety {
                case .allow:
                    safetyLabel = "自动放行"

                case .deny(let reason):
                    safetyReason = reason
                    timeline.record("blocked", "\(step.summary) blocked: \(reason)", frameID: latestFrame?.id)
                    if let tid = traceID {
                        debugTrace.updateTurn(tid) { trace in
                            trace.stepTraces.append(
                                StepTrace(index: trace.stepTraces.count + 1, summary: step.summary, safetyDecision: "拒绝", safetyReason: reason, durationMs: 0, result: reason, isWorkspaceTool: step.isWorkspaceTool)
                            )
                            trace.outcome = .completed(status: "安全策略拒绝")
                            trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                        }
                        debugTrace.persistSnapshotIfDebug()
                    }
                    debugTrace.logEvent("SAFETY_DENY", "\(step.summary) -> \(reason)")
                    statusMessage = reason
                    finishTurnAndDrainOrIdle(terminalStatus: nil)
                    return false

                case .confirm(let reason):
                    if autoApproveConfirmations && executionMode == .copilot {
                        safetyLabel = "自动放行（默认免确认）"
                        safetyReason = reason
                        debugTrace.logEvent("AUTO_APPROVE", "默认免确认直接执行：\(step.summary) (\(reason))")
                        break
                    }
                    safetyReason = reason
                    Stage.record(.guardrailTriggered)
                    let highlight = Self.annotationForStep(step, context: uiContext)
                    if let highlight, useScreen {
                        canopy.showAnnotations(
                            [highlight],
                            geometry: geometry,
                            amberHighlight: true,
                            autoClearSeconds: nil
                        )
                    }
                    canopy.setBannerState(.awaitingConfirmation)
                    let tail = Array(steps.dropFirst(index + 1))
                    stateMachine.enterAwaitingConfirmation(stepSummary: step.summary)
                    syncPhaseToPublishedUI()
                    pendingGuardrail = PendingGuardrail(
                        traceID: traceID,
                        turnStartedClock: turnStartedClock,
                        step: step,
                        remainingSteps: tail,
                        planStatusAfterBatch: planStatus,
                        reason: reason,
                        narration: narration,
                        ticket: ticket,
                        geometry: geometry,
                        uiContext: uiContext,
                        highlightBox: highlight
                    )
                    if let tid = traceID {
                        debugTrace.updateTurn(tid) { trace in
                            trace.outcome = .awaitingConfirmation(reason: reason)
                            trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                        }
                    }
                    debugTrace.logEvent("GUARDRAIL", "暂停等待确认：\(step.summary) (\(reason))")
                    turnTask = nil
                    statusMessage = "安全拦截：\(reason) → 即将执行「\(step.summary)」"
                    return false
                }
            }

            let tStep0 = ContinuousClock.now
            let receiptText: String
            if case .zoom(let roi) = step {
                statusMessage = "正在放大目标区域以进行精定位…"
                if let snapFrame = screenStream?.snapshotLatest(forceFreshEncode: true) ?? latestFrame,
                    let zoomedJPEG = SoMAnnotator.renderZoomedROIJPEG(
                        cgImage: snapFrame.cgImage,
                        roi: roi,
                        lastPointerPoint: lastActuatedPoint
                    )
                {
                    let zoomReport = """
                    === ZOOMED HIGH-RES ROI VIEW (Zoom-and-Click) ===
                    放大区域（全局 0..1000 坐标）: x=[\(roi.x)..\(roi.x + roi.width)], y=[\(roi.y)..\(roi.y + roi.height)]。
                    第 1 张参考图即为该区域的高清放大图，图中青色网格线与标签已直接标注 **全局 0..1000 坐标**。请直接从放大图读取目标中心对应的全局 `(x, y)` 并执行精确 `click`！
                    """
                    pendingZoomOutcome = (roi: roi, jpeg: zoomedJPEG, report: zoomReport)
                    receiptText = "已截取高清放大视图 (\(roi.x),\(roi.y) \(roi.width)×\(roi.height))"
                } else {
                    receiptText = "未能截取高清放大视图"
                }
                previouslyClickedRefInBatch = nil
                previousStepTriggeredUI = false
                forceFreshPerceptionNextTurn = true
                await worldStateCache.bumpMutationEpoch()
                stateMachine.ledger.consecutiveStepFailures = 0
                effectiveStatusOut = .acting
            } else if case .observe(let roi, let anchors, let minObserveMs, let settleMs, let maxWaitMs) = step {
                statusMessage = englishSpeech
                    ? "Tracking live motion at 30fps (speak anytime to stop)…"
                    : "正在持续盯屏观测动态变化（随时可语音打断）…"
                let floorMs = causalEpisodeFloorMs > 0 ? causalEpisodeFloorMs : nil
                debugTrace.logEvent(
                    "TEMPORAL_OBS",
                    "进入 30fps 持续盯屏观测 (min=\(minObserveMs)ms, settle=\(settleMs)ms, max=\(maxWaitMs)ms, floor=\(floorMs.map { "\($0)ms" } ?? "auto"))"
                )
                let obsOutcome = try await TemporalObserver.observe(
                    stream: screenStream,
                    roi: roi ?? uiContext?.windowBox,
                    windowContainerROI: uiContext?.windowBox,
                    anchors: anchors,
                    minObserveMs: minObserveMs,
                    settleMs: settleMs,
                    maxWaitMs: maxWaitMs,
                    previousStepTriggeredUI: previousStepTriggeredUI,
                    causalFloorMs: floorMs,
                    exitOnLateSceneCut: false,
                    allowRetrospectiveLookback: true,
                    ticket: ticket,
                    gate: gate
                )
                if obsOutcome.exitBySceneCut {
                    pendingTemporalOutcome = nil
                    forceFreshPerceptionNextTurn = true
                    causalEpisodeFloorMs = max(causalEpisodeFloorMs, obsOutcome.latestSampleElapsedMs)
                    currentBatchObservedDynamicMotion = true
                } else {
                    pendingTemporalOutcome = obsOutcome
                    if obsOutcome.analysis.hasSustainedLateralMotion {
                        causalEpisodeFloorMs = max(causalEpisodeFloorMs, obsOutcome.latestSampleElapsedMs)
                    }
                    if obsOutcome.analysis.hasSustainedLateralMotion || obsOutcome.analysis.tracks.count >= 2 {
                        currentBatchObservedDynamicMotion = true
                    }
                }
                if let nowMs = screenStream?.currentElapsedMs() {
                    continuousWatchHandledUpToMs = max(continuousWatchHandledUpToMs, nowMs + 150)
                }
                receiptText = obsOutcome.receipt
                previouslyClickedRefInBatch = nil
                previousStepTriggeredUI = false
                await worldStateCache.bumpMutationEpoch()
                stateMachine.ledger.consecutiveStepFailures = 0
                // Always wake the immediate post-observation reasoning turn to inspect the 3×3 filmstrip + 30fps tracks!
                effectiveStatusOut = .acting
            } else if case .readFile(let path, let startLine, let endLine) = step {
                statusMessage = "正在读取文件 · \(URL(fileURLWithPath: path).lastPathComponent)"
                do {
                    receiptText = try LocalWorkspaceTools.readFile(path: path, startLine: startLine, endLine: endLine)
                    stateMachine.ledger.consecutiveStepFailures = 0
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    stateMachine.ledger.consecutiveStepFailures += 1
                    if stateMachine.ledger.consecutiveStepFailures >= 3 { throw error }
                    let errMsg = (error as? SlimSkydiveError)?.message ?? error.localizedDescription
                    receiptText = "ERROR: \(errMsg)"
                }
                pendingWorkspaceReceipts.append(receiptText)
                previouslyClickedRefInBatch = nil
                previousStepTriggeredUI = false
                effectiveStatusOut = .acting
            } else if case .writeFile(let path, let content, let overwrite) = step {
                statusMessage = "正在写入文件 · \(URL(fileURLWithPath: path).lastPathComponent)"
                do {
                    receiptText = try LocalWorkspaceTools.writeFile(path: path, content: content, overwrite: overwrite)
                    stagnationTracker.recordFileMutation()
                    stateMachine.ledger.consecutiveStepFailures = 0
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    stateMachine.ledger.consecutiveStepFailures += 1
                    if stateMachine.ledger.consecutiveStepFailures >= 3 { throw error }
                    let errMsg = (error as? SlimSkydiveError)?.message ?? error.localizedDescription
                    receiptText = "ERROR: \(errMsg)"
                }
                pendingWorkspaceReceipts.append(receiptText)
                previouslyClickedRefInBatch = nil
                previousStepTriggeredUI = false
                effectiveStatusOut = .acting
            } else if case .editFile(let path, let target, let replacement) = step {
                statusMessage = "正在编辑文件 · \(URL(fileURLWithPath: path).lastPathComponent)"
                do {
                    receiptText = try LocalWorkspaceTools.editFile(path: path, target: target, replacement: replacement)
                    stagnationTracker.recordFileMutation()
                    stateMachine.ledger.consecutiveStepFailures = 0
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    stateMachine.ledger.consecutiveStepFailures += 1
                    if stateMachine.ledger.consecutiveStepFailures >= 3 { throw error }
                    let errMsg = (error as? SlimSkydiveError)?.message ?? error.localizedDescription
                    receiptText = "ERROR: \(errMsg)"
                }
                pendingWorkspaceReceipts.append(receiptText)
                previouslyClickedRefInBatch = nil
                previousStepTriggeredUI = false
                effectiveStatusOut = .acting
            } else if case .runCommand(let command, let cwd, let timeoutMs) = step {
                statusMessage = "正在执行命令 · \(command.prefix(40))"
                do {
                    let rawReceipt = try await LocalWorkspaceTools.runCommand(command, cwd: cwd, timeoutMs: timeoutMs)
                    receiptText = rawReceipt + (stagnationTracker.recordRunCommand(receipt: rawReceipt) ?? "")
                    stateMachine.ledger.consecutiveStepFailures = 0
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    stateMachine.ledger.consecutiveStepFailures += 1
                    if stateMachine.ledger.consecutiveStepFailures >= 3 { throw error }
                    let errMsg = (error as? SlimSkydiveError)?.message ?? error.localizedDescription
                    receiptText = "ERROR: \(errMsg)"
                }
                pendingWorkspaceReceipts.append(receiptText)
                previouslyClickedRefInBatch = nil
                previousStepTriggeredUI = false
                // Always return control to the model to inspect real exitCode/stdout/stderr.
                effectiveStatusOut = .acting
            } else {
                statusMessage = englishSpeech ? "Acting · \(step.summary)" : "正在执行 · \(step.summary)"
                setActuationPassthrough(true)
                do {
                    let desiredFS = goalInitialFullScreen.map { !$0 }
                    let followedByType: Bool = {
                        guard index + 1 < steps.count else { return false }
                        if case .type = steps[index + 1] { return true }
                        return false
                    }()
                    let execResult = try await actuator.execute(
                        step,
                        ticket: ticket,
                        gate: gate,
                        geometry: geometry,
                        uiContext: uiContext,
                        desiredFullScreen: desiredFS,
                        previouslyClickedRefInBatch: previouslyClickedRefInBatch,
                        previousStepTriggeredUI: previousStepTriggeredUI,
                        followedByTypeInBatch: followedByType
                    )
                    receiptText = execResult.receipt
                    if case .click(let clickedRef, _, _, let btn, let cnt, _) = step, btn == .left, cnt == 1 {
                        previouslyClickedRefInBatch = clickedRef.map(UIElementSnapshot.normalizeRef)
                    } else {
                        previouslyClickedRefInBatch = nil
                    }
                    switch step {
                    case .click, .hotkey, .invokeMenu:
                        previousStepTriggeredUI = true
                    default:
                        previousStepTriggeredUI = false
                    }
                    if let pt = execResult.actuatedPoint {
                        lastActuatedPoint = pt
                    } else if case .openApp = step {
                        lastActuatedPoint = nil
                    } else if case .openURL = step {
                        lastActuatedPoint = nil
                    }
                    switch step {
                    case .wait:
                        // Always force a fresh AX + Vision OCR scan after explicit `wait` so slow SPA hydration never freezes on stale cache!
                        forceFreshPerceptionNextTurn = true
                        await worldStateCache.bumpMutationEpoch()
                    case .move, .zoom, .observe:
                        break
                    default:
                        if let stream = screenStream {
                            causalEpisodeFloorMs = max(causalEpisodeFloorMs, stream.currentElapsedMs())
                        }
                        await worldStateCache.bumpMutationEpoch()
                    }
                    stateMachine.ledger.consecutiveStepFailures = 0
                } catch let stepErr as SlimSkydiveError where stateMachine.ledger.consecutiveStepFailures < 1 {
                    setActuationPassthrough(false)
                    stateMachine.ledger.consecutiveStepFailures += 1
                    let stepMs = DebugTraceStore.ms(tStep0.duration(to: .now))
                    let errReceipt = "\(step.summary) 未成功：\(stepErr.message)"
                    if !hasCommittedNarration, !narration.isEmpty {
                        timeline.record("assistant", narration, frameID: latestFrame?.id)
                        hasCommittedNarration = true
                    }
                    timeline.record("step_error", errReceipt, frameID: latestFrame?.id)
                    if let tid = traceID {
                        debugTrace.updateTurn(tid) { trace in
                            trace.actuationTotalMs += stepMs
                            trace.stepTraces.append(
                                StepTrace(
                                    index: trace.stepTraces.count + 1,
                                    summary: step.summary,
                                    safetyDecision: safetyLabel,
                                    durationMs: stepMs,
                                    result: "失败回退 -> \(stepErr.message)"
                                )
                            )
                        }
                    }
                    debugTrace.logEvent("STEP_FALLBACK", errReceipt)
                    effectiveStatusOut = .acting
                    return true
                } catch {
                    setActuationPassthrough(false)
                    throw error
                }
                setActuationPassthrough(false)
            }
            try ensureTurnAlive(ticket: ticket, generation: generation)
            let stepMs = DebugTraceStore.ms(tStep0.duration(to: .now))

            lastActionReceipt = receiptText
            let pairedCallIndex = baseToolCallIndex + index
            if pairedCallIndex < currentTurnActionToolCalls.count {
                let tc = currentTurnActionToolCalls[pairedCallIndex]
                currentTurnToolInteractions.append(
                    ToolInteractionHistoryItem(
                        id: tc.id,
                        name: tc.name,
                        argumentsJSON: tc.argumentsJSON,
                        result: receiptText
                    )
                )
            }
            if !hasCommittedNarration, !narration.isEmpty {
                timeline.record("assistant", narration, frameID: latestFrame?.id)
                hasCommittedNarration = true
            }
            let immutableReceipt: String
            switch step {
            case .click, .move, .scroll, .type:
                immutableReceipt = step.resolvedSemanticSummary(in: uiContext) + " 已执行"
            default:
                immutableReceipt = receiptText
            }
            timeline.record("executed", immutableReceipt, frameID: latestFrame?.id)

            if let tid = traceID {
                let parsedCmd: (exitCode: Int?, stdout: String?, stderr: String?) = {
                    if case .runCommand = step { return StepTrace.parseCommandResult(receiptText) }
                    return (nil, nil, nil)
                }()
                debugTrace.updateTurn(tid) { trace in
                    trace.actuationTotalMs += stepMs
                    trace.stepTraces.append(
                        StepTrace(
                            index: trace.stepTraces.count + 1,
                            summary: step.summary,
                            safetyDecision: safetyLabel,
                            safetyReason: safetyReason,
                            durationMs: stepMs,
                            result: receiptText,
                            exitCode: parsedCmd.exitCode,
                            stdoutText: parsedCmd.stdout,
                            stderrText: parsedCmd.stderr,
                            isWorkspaceTool: step.isWorkspaceTool
                        )
                    )
                    trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                }
            }
            if receiptText.hasPrefix("ERROR: ") {
                debugTrace.logEvent("TOOL_ERROR", String(format: "%@ 失败回传模型 (%.1f ms): %@", step.summary, stepMs, receiptText))
            } else {
                debugTrace.logEvent("ACTUATOR", String(format: "%@ 完成 (%.1f ms)", step.summary, stepMs))
            }
        }

        return true
    }

    /// Unified exit funnel delegating directly to `TurnStateMachine.popQueuedFollowUpOrBecomeIdle(...)`.
    /// Guarantees that NO queued follow-up utterance is ever orphaned when transitioning out of a turn,
    /// while closing `TaskThread` on `.completed` and preserving open clarification state on `.needsUser`.
    private func finishTurnAndDrainOrIdle(
        terminalStatus: PlanStatus?,
        assistantNarration: String = "",
        executedSteps: [AgentStep] = [],
        semanticSteps: [String] = []
    ) {
        turnTask = nil
        activeTraceID = nil
        if terminalStatus == .completed {
            let completedGoal = stateMachine.ledger.primaryGoal.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanReply = assistantNarration.trimmingCharacters(in: .whitespacesAndNewlines)
            if !completedGoal.isEmpty && !cleanReply.isEmpty {
                timeline.recordCompletedExchange(userGoal: completedGoal, assistantReply: cleanReply)
            }
        }
        if let nextQueued = stateMachine.popQueuedFollowUpOrBecomeIdle(
            terminalStatus: terminalStatus,
            assistantNarration: assistantNarration,
            executedSteps: executedSteps,
            semanticSignatures: semanticSteps
        ) {
            syncPhaseToPublishedUI()
            pendingSpeechTimings = (nextQueued.speechDurationMs, nextQueued.endpointToFinalMs)
            submitUserInstruction(
                nextQueued.text,
                alternatives: nextQueued.alternatives,
                lowConfidenceSpans: nextQueued.lowConfidenceSpans,
                isSpoken: true,
                adoptedSpeculative: nil,
                triggerOverride: "全双工追单队列续接"
            )
            return
        }
        syncPhaseToPublishedUI()
        canopy.setBannerState(useScreen ? .activeListening : .hidden)
        canopy.hidePointer()
        let localActuator = actuator
        Task { await localActuator.endTaskASCIIGuard() }
        triggerBackgroundWorldRefresh(debounceMs: 40)
    }

    private func tryDrainIfQueueNonEmpty(
        executedSteps: [AgentStep],
        semanticSteps: [String],
        generation: UInt64,
        traceID: UUID?,
        turnStartedClock: ContinuousClock.Instant,
        waitPostFrameMs: Int
    ) async -> Bool {
        guard stateMachine.generation == generation,
            isSessionActive,
            !stateMachine.ledger.queuedFollowUps.isEmpty
        else { return false }

        if waitPostFrameMs > 0 && !executedSteps.isEmpty {
            await waitForPostActionFrame(baselineSignature: preBatchSignature, maxWaitMs: waitPostFrameMs)
        }
        guard stateMachine.generation == generation,
            isSessionActive,
            !stateMachine.ledger.queuedFollowUps.isEmpty
        else { return false }

        if let tid = traceID {
            debugTrace.updateTurn(tid) { trace in
                trace.outcome = .completed(status: "已完成 → 全双工续接追单")
                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
            }
            debugTrace.persistSnapshotIfDebug()
        }
        finishTurnAndDrainOrIdle(
            terminalStatus: .completed,
            executedSteps: executedSteps,
            semanticSteps: semanticSteps
        )
        return true
    }

    private func advanceAfterBatch(
        executedSteps: [AgentStep],
        semanticSteps: [String],
        status: PlanStatus,
        narration: String,
        uiContext: UIContextSnapshot?,
        observationID: UInt64?,
        autoRearmROI: NormalizedRect? = nil,
        ticket: ActionGate.Ticket,
        generation: UInt64,
        traceID: UUID?,
        turnStartedClock: ContinuousClock.Instant
    ) async {
        guard stateMachine.generation == generation, isSessionActive else { return }

        if await tryDrainIfQueueNonEmpty(
            executedSteps: executedSteps,
            semanticSteps: semanticSteps,
            generation: generation,
            traceID: traceID,
            turnStartedClock: turnStartedClock,
            waitPostFrameMs: 120
        ) {
            return
        }

        switch status {
        case .acting:
            if currentTurnWasAppendOnlyNative, let defects = lastTurnRepairDefects {
                lastTurnRepairDefects = nil
                if reviewCoordinator.beginRepairCycle(defects: defects) {
                    activeTaskHistory.removeAll()
                    stagnationTracker.reset()
                    stateMachine.resetLoopHistoryForNewObservedCycle()
                    debugTrace.logEvent("REVIEW_REPAIR", "独立核验退回修复 (Cycle \(reviewCoordinator.repairCyclesUsed)/\(reviewCoordinator.maxRepairCycles)): \(defects.prefix(160))")
                    if let tid = traceID {
                        debugTrace.updateTurn(tid) { trace in
                            trace.outcome = .completed(status: "verifying → repair(\(reviewCoordinator.repairCyclesUsed))")
                            trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                        }
                        debugTrace.persistSnapshotIfDebug()
                    }
                    guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
                    turnTask = nil
                    activeTraceID = nil
                    let nextGen = stateMachine.beginContinuationTurn()
                    syncPhaseToPublishedUI()
                    scheduleDecisionTurn(generation: nextGen, trigger: "独立核验退回修复")
                    return
                } else {
                    if let tid = traceID {
                        debugTrace.updateTurn(tid) { trace in
                            trace.outcome = .completed(status: "repair_budget_exhausted")
                            trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                        }
                        debugTrace.persistSnapshotIfDebug()
                    }
                    finishTurnAndDrainOrIdle(
                        terminalStatus: .needsUser,
                        assistantNarration: "已完成 \(reviewCoordinator.maxRepairCycles) 轮自动修复，仍存在待处理问题：\n\(defects)",
                        executedSteps: executedSteps,
                        semanticSteps: semanticSteps
                    )
                    return
                }
            }
            let isReadOnlyBatch = !executedSteps.isEmpty && executedSteps.allSatisfy(\.isReadOnlyObservationTool)
            let isWorkspaceOnlyBatch = !executedSteps.isEmpty && executedSteps.allSatisfy(\.isWorkspaceTool)
            let capturedWorkspaceReceipts = pendingWorkspaceReceipts
            pendingWorkspaceReceipts.removeAll()
            let semanticReceipts = executedSteps.map { $0.resolvedSemanticSummary(in: uiContext) }
            let waitMs: Double
            let diffMetrics: LumaSignature.DiffMetrics?
            let changed: Bool?

            let observedMotionThisBatch = currentBatchObservedDynamicMotion
            currentBatchObservedDynamicMotion = false
            var autoRearmObservedMotion = false
            if let rearmROI = autoRearmROI, !isReadOnlyBatch, let stream = screenStream {
                // Zero-Latency Post-Click Watch Re-Arming (Option A):
                // Immediately arm the local 30fps observer 0ms after clicking a high-confidence tracked target,
                // completely eliminating the 3-5s cloud LLM turn + `wait` blind gap between consecutive rounds!
                let postClickFloorMs = max(0, stream.currentElapsedMs() - 60)
                causalEpisodeFloorMs = max(causalEpisodeFloorMs, postClickFloorMs)
                statusMessage = englishSpeech
                    ? "Target selected, auto-tracking next round at 30fps…"
                    : "已选择目标，零延迟自动守望下一轮（随时可语音打断）…"
                debugTrace.logEvent(
                    "AUTO_REARM",
                    "高置信目标点击完成，0ms 自动续挂下一轮 30fps 盯屏观测 (floor=\(postClickFloorMs)ms)"
                )
                let tObs0 = ContinuousClock.now
                let obsOutcome: TemporalObservationOutcome
                do {
                    obsOutcome = try await TemporalObserver.observe(
                        stream: stream,
                        roi: rearmROI,
                        windowContainerROI: uiContext?.windowBox,
                        anchors: [],
                        minObserveMs: 3600,
                        settleMs: 1050,
                        maxWaitMs: 18_000,
                        previousStepTriggeredUI: true,
                        causalFloorMs: postClickFloorMs,
                        exitOnLateSceneCut: true,
                        allowRetrospectiveLookback: true,
                        ticket: ticket,
                        gate: gate
                    )
                } catch is CancellationError {
                    return
                } catch {
                    debugTrace.logEvent("AUTO_REARM_ERR", error.localizedDescription)
                    turnTask = nil
                    activeTraceID = nil
                    let nextGen = stateMachine.beginContinuationTurn()
                    syncPhaseToPublishedUI()
                    scheduleDecisionTurn(generation: nextGen, trigger: "自动续步 (auto-rearm fallback)")
                    return
                }
                guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
                let obsMs = DebugTraceStore.ms(tObs0.duration(to: .now))
                if obsOutcome.exitBySceneCut {
                    pendingTemporalOutcome = nil
                    forceFreshPerceptionNextTurn = true
                    causalEpisodeFloorMs = max(causalEpisodeFloorMs, obsOutcome.latestSampleElapsedMs)
                } else {
                    pendingTemporalOutcome = obsOutcome
                    if obsOutcome.analysis.hasSustainedLateralMotion {
                        causalEpisodeFloorMs = max(causalEpisodeFloorMs, obsOutcome.latestSampleElapsedMs)
                    }
                }
                continuousWatchHandledUpToMs = max(continuousWatchHandledUpToMs, obsOutcome.latestSampleElapsedMs + 150)
                await worldStateCache.bumpMutationEpoch()
                stateMachine.ledger.consecutiveStepFailures = 0
                if let tid = traceID {
                    debugTrace.updateTurn(tid) { trace in
                        trace.actuationTotalMs += obsMs
                        trace.stepTraces.append(
                            StepTrace(
                                index: trace.stepTraces.count + 1,
                                summary: "零延迟自动续挂 30fps 观测 [AUTO_REARM]",
                                safetyDecision: "自动放行",
                                durationMs: obsMs,
                                result: obsOutcome.receipt
                            )
                        )
                    }
                }
                debugTrace.logEvent("AUTO_REARM_DONE", String(format: "%@ (%.1f ms)", obsOutcome.receipt, obsMs))
                // Clear previous round's `activeTaskHistory` when rolling into a brand-new tracked round so
                // Round N's `T1/T2/T3` labels & receipts never contaminate Round N+1's decision!
                if !obsOutcome.exitBySceneCut {
                    activeTaskHistory.removeAll()
                    currentTurnAssistantRawJSON = ""
                    currentTurnHistoryThumbnail = nil
                }
                if obsOutcome.exitBySceneCut || obsOutcome.analysis.hasSustainedLateralMotion || obsOutcome.analysis.tracks.count >= 2 {
                    autoRearmObservedMotion = true
                }
                waitMs = 0.0
                diffMetrics = nil
                changed = true
                pendingCausalDiff = PendingCausalDiff(
                    uiContext: uiContext,
                    signature: preBatchSignature,
                    receipts: semanticReceipts.map { $0 + " 已执行" } + [obsOutcome.receipt],
                    isReadOnly: true
                )
            } else if observedMotionThisBatch {
                // Static endpoint diffing (`preBatchSignature` vs `postFrame.signature`) MUST NOT penalize a `[click, observe]` batch
                // that just witnessed a genuine multi-frame dynamic cycle (e.g. `174228`/`174243` where 3 cups returned to identical slot coords)!
                waitMs = 0.0
                diffMetrics = nil
                changed = true
                pendingCausalDiff = PendingCausalDiff(
                    uiContext: uiContext,
                    signature: preBatchSignature,
                    receipts: semanticReceipts.map { $0 + " 已执行" },
                    isReadOnly: true
                )
            } else if isReadOnlyBatch || isWorkspaceOnlyBatch {
                // Read-only perception tools (`zoom`, `observe`, `wait`) and local workspace tools (`write_file`, `run_command`)
                // MUST NEVER be pixel-diffed as screen mutations or stamped `[未引起界面响应]`.
                waitMs = 0.0
                diffMetrics = nil
                changed = nil
                let outcomeReceipts = (isWorkspaceOnlyBatch && !capturedWorkspaceReceipts.isEmpty)
                    ? capturedWorkspaceReceipts
                    : semanticReceipts.map { $0 + " 完成" }
                if !executedSteps.isEmpty {
                    pendingCausalDiff = PendingCausalDiff(
                        uiContext: uiContext,
                        signature: preBatchSignature,
                        receipts: outcomeReceipts,
                        isReadOnly: true
                    )
                }
            } else {
                let tWait0 = ContinuousClock.now
                await waitForPostActionFrame(
                    baselineSignature: preBatchSignature,
                    maxWaitMs: 550,
                    settleAfterChangeMs: 140
                )
                guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
                waitMs = DebugTraceStore.ms(tWait0.duration(to: .now))
                if await tryDrainIfQueueNonEmpty(
                    executedSteps: executedSteps,
                    semanticSteps: semanticSteps,
                    generation: generation,
                    traceID: traceID,
                    turnStartedClock: turnStartedClock,
                    waitPostFrameMs: 0
                ) {
                    return
                }

                let newFrame = screenStream?.snapshotIfChangedOrStale(cachedFrame: latestFrame) ?? latestFrame
                if let nf = newFrame {
                    latestFrame = nf
                    observedFrameCount = nf.id
                }
                diffMetrics = (preBatchSignature != nil && newFrame?.signature != nil && !executedSteps.isEmpty)
                    ? newFrame!.signature.diff(from: preBatchSignature!)
                    : nil
                changed = diffMetrics?.isMaterialChange

                // Pre-launch single-flight background perception immediately upon waking so the continuation turn hits in-flight cache!
                if useScreen {
                    triggerBackgroundWorldRefresh(debounceMs: 0)
                }

                pendingCausalDiff = PendingCausalDiff(
                    uiContext: uiContext,
                    signature: preBatchSignature,
                    receipts: semanticReceipts.map { $0 + " 已执行" },
                    isReadOnly: false
                )
            }

            let priorMatch: Bool
            if observedMotionThisBatch || autoRearmObservedMotion {
                stateMachine.resetLoopHistoryForNewObservedCycle()
                priorMatch = false
            } else {
                priorMatch = stateMachine.recordExecutedBatch(
                    steps: executedSteps,
                    semanticSignatures: semanticSteps,
                    hadMaterialVisualChange: changed,
                    deadSummaries: semanticReceipts
                )
            }
            if !isReadOnlyBatch && !isWorkspaceOnlyBatch, let diffMetrics, diffMetrics.regime == .none {
                timeline.markLatestExecutedStepsAsNoResponse(count: executedSteps.count)
            }
            if !isReadOnlyBatch && !isWorkspaceOnlyBatch && changed == false && stateMachine.ledger.consecutiveNoEffectRepeats >= 1 {
                timeline.record(
                    "system_hint",
                    "Observation: Previous action (\(semanticReceipts.joined(separator: ", "))) produced NO visual change on the Primary Display.",
                    frameID: latestFrame?.id
                )
            }
            if !isReadOnlyBatch && !isWorkspaceOnlyBatch && changed == false && priorMatch && !Self.isRepeatableNavigationBatch(executedSteps) {
                timeline.record(
                    "system_hint",
                    "Observation: You already executed (\(semanticReceipts.joined(separator: ", "))) recently during this instruction.",
                    frameID: latestFrame?.id
                )
            }

            appendTurnToActiveHistory()

            if currentTurnWasAppendOnlyNative {
                let hasAnyWorkspaceStep = executedSteps.contains(where: \.isWorkspaceTool)
                let hasFileMutation = executedSteps.contains {
                    if case .writeFile = $0 { return true }
                    if case .editFile = $0 { return true }
                    return false
                }
                reviewCoordinator.recordTurnCompleted(hasWorkspaceStep: hasAnyWorkspaceStep, hasFileMutation: hasFileMutation)
                if reviewCoordinator.verifyBudgetExhausted {
                    if let tid = traceID {
                        debugTrace.updateTurn(tid) { trace in
                            trace.outcome = .completed(status: "verify_budget_exhausted")
                            trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                        }
                        debugTrace.persistSnapshotIfDebug()
                    }
                    finishTurnAndDrainOrIdle(
                        terminalStatus: .needsUser,
                        assistantNarration: "独立核验阶段已达轮次上限，请检查当前结果并告知是否需要继续调整。",
                        executedSteps: executedSteps,
                        semanticSteps: semanticSteps
                    )
                    return
                }
                if let verifyReason = reviewCoordinator.transitionToVerifyReason(
                    stagnation: stagnationTracker,
                    modelRequestedFinish: false
                ) {
                    reviewCoordinator.enterVerification()
                    activeTaskHistory.removeAll()
                    stagnationTracker.reset()
                    stateMachine.resetLoopHistoryForNewObservedCycle()
                    debugTrace.logEvent("REVIEW_VERIFY", "切换至独立核验阶段 (\(verifyReason))")
                }
            }

            if let tid = traceID {
                debugTrace.updateTurn(tid) { trace in
                    trace.postActionWaitMs = waitMs
                    trace.outcome = .completed(status: "acting → 续接下一轮")
                    trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                }
                debugTrace.persistSnapshotIfDebug()
            }
            guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
            turnTask = nil
            activeTraceID = nil
            let nextGen = stateMachine.beginContinuationTurn()
            syncPhaseToPublishedUI()
            scheduleDecisionTurn(generation: nextGen, trigger: "自动续步 (acting)")

        case .waiting:
            if await tryDrainIfQueueNonEmpty(
                executedSteps: executedSteps,
                semanticSteps: semanticSteps,
                generation: generation,
                traceID: traceID,
                turnStartedClock: turnStartedClock,
                waitPostFrameMs: 0
            ) {
                return
            }

            // Monotonic `FrameWatermark` check: if a material visual transition ALREADY occurred while `runStepBatch`
            // (e.g. `open_url` + `wait(800ms)`) was mid-flight, wake immediately instead of sleeping for 5 seconds!
            if let latestSnap = screenStream?.snapshotIfChangedOrStale(cachedFrame: latestFrame) {
                latestFrame = latestSnap
            }
            if let wm = preBatchWatermark,
                wm.hasMaterialChangeOccurred(latestFrameID: latestFrame?.id, latestSignature: latestFrame?.signature)
            {
                appendTurnToActiveHistory()
                if let tid = traceID {
                    debugTrace.updateTurn(tid) { trace in
                        trace.outcome = .completed(status: "waiting 期间画面已就绪 → 立即续步")
                        trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                    }
                    debugTrace.persistSnapshotIfDebug()
                }
                debugTrace.logEvent(
                    "WAITING_WAKE",
                    "批次执行期间主屏已发生实质变化 (watermark #\(wm.frameID) → #\(latestFrame?.id ?? 0))，零等待立即续步"
                )
                guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
                turnTask = nil
                activeTraceID = nil
                let nextGen = stateMachine.beginContinuationTurn()
                syncPhaseToPublishedUI()
                scheduleDecisionTurn(generation: nextGen, trigger: "等待期间画面已就绪 (waiting→wake)")
                return
            }

            let isWaitOnlyBatch = !executedSteps.isEmpty && executedSteps.allSatisfy {
                if case .wait = $0 { return true }
                return false
            }
            if isWaitOnlyBatch {
                stateMachine.ledger.consecutiveWaitTurns += 1
                forceFreshPerceptionNextTurn = true
                await worldStateCache.bumpMutationEpoch()
                if stateMachine.ledger.consecutiveWaitTurns >= 2 {
                    timeline.record(
                        "system_hint",
                        "Observation: You have waited \(stateMachine.ledger.consecutiveWaitTurns) consecutive turns with the same viewport. Fresh AX + Vision OCR has now been forced—inspect all newly visible #IDs/OCR labels immediately; if the target is still absent, use `zoom`, `scroll`, or `status=\"needs_user\"` instead of waiting again.",
                        frameID: latestFrame?.id
                    )
                }
            } else {
                stateMachine.ledger.consecutiveWaitTurns = 0
            }

            appendTurnToActiveHistory()
            if let tid = traceID {
                debugTrace.updateTurn(tid) { trace in
                    trace.outcome = .completed(status: "waiting (等待主屏变化)")
                    trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                }
                debugTrace.persistSnapshotIfDebug()
            }
            turnTask = nil
            activeTraceID = nil
            stateMachine.enterAwaitingVisualChange(watermark: preBatchWatermark)
            syncPhaseToPublishedUI()
            canopy.setBannerState(useScreen ? .activeListening : .hidden)
            canopy.hidePointer()
            waitFallbackTask?.cancel()
            waitFallbackTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.isSessionActive,
                    self.stateMachine.generation == generation,
                    self.stateMachine.phase.isAwaitingVisualChange
                else { return }
                self.forceFreshPerceptionNextTurn = true
                let gen = self.stateMachine.beginContinuationTurn()
                self.syncPhaseToPublishedUI()
                self.scheduleDecisionTurn(generation: gen, trigger: "等待超时复查 (waiting→强制重扫)")
            }

        case .completed:
            let canVerifyTurnLimit = (maxTurnsPerInstruction == 0 || stateMachine.ledger.turnsUsed < maxTurnsPerInstruction)
            if currentTurnWasAppendOnlyNative,
                canVerifyTurnLimit,
                let verifyReason = reviewCoordinator.transitionToVerifyReason(
                    stagnation: stagnationTracker,
                    modelRequestedFinish: true
                )
            {
                reviewCoordinator.enterVerification()
                activeTaskHistory.removeAll()
                stagnationTracker.reset()
                stateMachine.resetLoopHistoryForNewObservedCycle()
                debugTrace.logEvent("REVIEW_VERIFY", "完成前切换至独立核验阶段 (\(verifyReason))")
                if let tid = traceID {
                    debugTrace.updateTurn(tid) { trace in
                        trace.outcome = .completed(status: "acting → independent verify")
                        trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                    }
                    debugTrace.persistSnapshotIfDebug()
                }
                guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
                turnTask = nil
                activeTraceID = nil
                let nextGen = stateMachine.beginContinuationTurn()
                syncPhaseToPublishedUI()
                scheduleDecisionTurn(generation: nextGen, trigger: "独立核验 (finish→verify)")
                return
            }
            if useScreen,
                stateMachine.ledger.completedNoOpVerifyCount < 1,
                canVerifyTurnLimit,
                Self.shouldVerifyCompletedOutcome(steps: executedSteps)
            {
                stateMachine.enterVerifyingOutcome(observationID: observationID)
                syncPhaseToPublishedUI()
                let tWait0 = ContinuousClock.now
                await waitForPostActionFrame(baselineSignature: preBatchSignature, maxWaitMs: 280)
                guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
                let waitMs = DebugTraceStore.ms(tWait0.duration(to: .now))
                if await tryDrainIfQueueNonEmpty(
                    executedSteps: executedSteps,
                    semanticSteps: semanticSteps,
                    generation: generation,
                    traceID: traceID,
                    turnStartedClock: turnStartedClock,
                    waitPostFrameMs: 0
                ) {
                    return
                }

                let postFrame = screenStream?.snapshotLatest(forceFreshEncode: true) ?? latestFrame
                if let pf = postFrame {
                    latestFrame = pf
                    observedFrameCount = pf.id
                }
                let liveGeo = PrimaryScreen.currentGeometry() ?? PrimaryScreen.fallbackGeometry()
                let preFS = uiContext?.isFullScreen
                let liveFS = axInspector.currentPrimaryWindowFullScreen(geometry: liveGeo)
                let fullScreenStateChanged = (preFS != nil && liveFS != nil && preFS != liveFS)

                if fullScreenStateChanged {
                    // macOS Full-Screen Space slide animation takes ~750ms; since WindowServer `AXFullScreen` already flipped,
                    // let the Space transition settle instead of firing a spurious dead-action retry that would bounce it back!
                    try? await Task.sleep(for: .milliseconds(450))
                    await worldStateCache.bumpMutationEpoch()
                    debugTrace.logEvent(
                        "CLOSED_LOOP",
                        "窗口原生全屏状态已完成切换 (\(preFS!) → \(liveFS!))，跳过无响应复核"
                    )
                } else if let preSig = preBatchSignature, let postSig = postFrame?.signature {
                    let regime = postSig.diff(from: preSig).regime
                    let needsMicroStateCheck = (regime == .microHighlightOnly)
                        && Self.requiresStructuralTransitionVerification(steps: executedSteps, uiContext: uiContext)

                    if regime == .none || needsMicroStateCheck {
                        let semanticReceipts = executedSteps.map { $0.resolvedSemanticSummary(in: uiContext) }
                        stateMachine.recordClosedLoopVerification(
                            steps: executedSteps,
                            semanticSignatures: semanticSteps,
                            regime: regime,
                            deadSummaries: semanticReceipts
                        )
                        let stepList = semanticReceipts.joined(separator: ", ")
                        let hintText: String
                        let statusTag: String
                        let triggerTag: String
                        if regime == .none {
                            timeline.markLatestExecutedStepsAsNoResponse(count: executedSteps.count)
                            hintText = "Observation: Previous action (\(stepList)) produced ZERO pixel change on the Primary Display—the UI did NOT respond (check the magenta ⊕ reticle on the screenshot)."
                            statusTag = "completed 无画面响应 → 闭环复核"
                            triggerTag = "闭环无响应复核 (completed→verify)"
                        } else {
                            hintText = "Observation: Previous single-click (\(stepList)) only produced a minor row/item selection highlight (<1.8% screen area) without a structural UI transition."
                            statusTag = "completed 仅微高亮 → 状态核验"
                            triggerTag = "微高亮状态核验 (completed→verify)"
                        }
                        pendingCausalDiff = PendingCausalDiff(
                            uiContext: uiContext,
                            signature: preSig,
                            receipts: semanticReceipts.map { $0 + (regime == .none ? " [未引起界面响应]" : " [仅局部微高亮]") },
                            isReadOnly: false
                        )
                        appendTurnToActiveHistory()
                        timeline.record("system_hint", hintText, frameID: postFrame?.id)
                        if let tid = traceID {
                            debugTrace.updateTurn(tid) { trace in
                                trace.postActionWaitMs = waitMs
                                trace.outcome = .completed(status: statusTag)
                                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                            }
                            debugTrace.persistSnapshotIfDebug()
                        }
                        debugTrace.logEvent(
                            "CLOSED_LOOP",
                            "\(statusTag) (\(Int(waitMs))ms)：\(stepList)"
                        )
                        guard stateMachine.generation == generation, isSessionActive, gate.isValid(ticket) else { return }
                        turnTask = nil
                        activeTraceID = nil
                        let nextGen = stateMachine.beginContinuationTurn()
                        syncPhaseToPublishedUI()
                        scheduleDecisionTurn(generation: nextGen, trigger: triggerTag)
                        return
                    } else if let tid = traceID {
                        debugTrace.updateTurn(tid) { trace in
                            trace.postActionWaitMs = waitMs
                        }
                    }
                }
            }

            if let tid = traceID {
                debugTrace.updateTurn(tid) { trace in
                    trace.outcome = .completed(status: status.rawValue)
                    trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                }
                debugTrace.persistSnapshotIfDebug()
            }
            finishTurnAndDrainOrIdle(
                terminalStatus: .completed,
                assistantNarration: narration,
                executedSteps: executedSteps,
                semanticSteps: semanticSteps
            )

        case .needsUser:
            appendTurnToActiveHistory()
            if let tid = traceID {
                debugTrace.updateTurn(tid) { trace in
                    trace.outcome = .completed(status: status.rawValue)
                    trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
                }
                debugTrace.persistSnapshotIfDebug()
            }
            finishTurnAndDrainOrIdle(
                terminalStatus: .needsUser,
                assistantNarration: narration,
                executedSteps: executedSteps,
                semanticSteps: semanticSteps
            )
        }
    }

    private func resetActiveTaskMemory() {
        activeTaskHistory.removeAll()
        pendingCausalDiff = nil
        pendingWorkspaceReceipts.removeAll()
        currentTurnHistoryUserText = ""
        currentTurnHistoryThumbnail = nil
        currentTurnAssistantRawJSON = ""
        currentTurnActionToolCalls.removeAll()
        currentTurnToolInteractions.removeAll()
        currentTurnHasSemanticDiff = false
        currentTurnWasAppendOnlyNative = false
        lastHistoryGoalText = ""
        stagnationTracker.reset()
        reviewCoordinator.reset()
        loopGuardRecoveriesUsed = 0
        totalLoopRecoveriesUsed = 0
        elevatedEffortTurnsRemaining = 0
        lastTurnRepairDefects = nil
        isAutomatedWatchTask = false
    }

    /// Commits the current completed turn into `activeTaskHistory`.
    /// Native tool-calling turns stay strictly append-only (batch-evicting images only after 3 retained frames
    /// and trimming oldest turns only above a generous 180K-char safety ceiling) so KV prefix caching stays hot
    /// and authored files remain intact in the model's context.
    /// Non-native JSON turns retain Option-A single-thumbnail memory capped at 10 turns.
    private func appendTurnToActiveHistory() {
        let cleanJSON = currentTurnAssistantRawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanJSON.isEmpty else { return }
        if currentTurnWasAppendOnlyNative {
            let maxRetainedImages = 20
            let currentImageCount = activeTaskHistory.reduce(0) { $0 + ($1.imageJPEG == nil ? 0 : 1) }
            if currentTurnHistoryThumbnail != nil && currentImageCount >= maxRetainedImages {
                // Epoch-based eviction: strip older images in one batch while retaining the 8 most recent frames
                // so cross-tab/cross-document visual memory stays intact mid-form and KV prefix stays hot for ~12 turns.
                let keepTail = 8
                let evictEnd = max(0, activeTaskHistory.count - keepTail)
                for idx in 0..<evictEnd {
                    activeTaskHistory[idx] = activeTaskHistory[idx].strippingImage()
                }
            }
        } else {
            for idx in activeTaskHistory.indices {
                activeTaskHistory[idx] = activeTaskHistory[idx].strippingImage()
            }
        }
        let userText = currentTurnHistoryUserText.isEmpty ? "目标: \(stateMachine.ledger.primaryGoal)" : currentTurnHistoryUserText
        activeTaskHistory.append(
            AgentHistoryTurn(
                userText: userText,
                imageJPEG: currentTurnHistoryThumbnail,
                assistantJSON: cleanJSON,
                toolInteractions: currentTurnToolInteractions
            )
        )
        if currentTurnWasAppendOnlyNative {
            let maxChars = 180_000
            func footprint() -> Int {
                activeTaskHistory.reduce(0) { sum, turn in
                    let toolLen = turn.toolInteractions.reduce(0) { $0 + $1.argumentsJSON.count + $1.result.count }
                    return sum + turn.userText.count + turn.assistantJSON.count + toolLen
                }
            }
            // Keep `activeTaskHistory[0]` (Turn 1 containing the original user goal) anchored forever
            // so long multi-step workflows (> 40 turns) never suffer goal amnesia and call `finish()` early.
            while activeTaskHistory.count > 64 || (activeTaskHistory.count > 2 && footprint() > maxChars) {
                activeTaskHistory.remove(at: 1)
            }
        } else if activeTaskHistory.count > 10 {
            activeTaskHistory.removeFirst(activeTaskHistory.count - 10)
        }
        currentTurnAssistantRawJSON = ""
        currentTurnHistoryThumbnail = nil
        currentTurnActionToolCalls.removeAll()
        currentTurnToolInteractions.removeAll()
    }

    private func waitForPostActionFrame(
        baselineSignature: LumaSignature? = nil,
        maxWaitMs: Int,
        settleAfterChangeMs: Int = 0
    ) async {
        let beforeRawSig = baselineSignature ?? screenStream?.latestRawSignature() ?? latestFrame?.signature
        try? await Task.sleep(for: .milliseconds(24))
        var sawEarlyFeedback = false
        if let liveRaw = screenStream?.latestRawSignature() ?? latestFrame?.signature {
            if let base = beforeRawSig {
                if liveRaw.diff(from: base).hasAnyLocalizedFeedback {
                    sawEarlyFeedback = true
                }
            } else {
                sawEarlyFeedback = true
            }
        }
        if !sawEarlyFeedback {
            postActionWakeBaselineSignature = beforeRawSig
            awaitingPostActionLumaFlag.replace(true)
            let timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(max(25, maxWaitMs - 24)))
                if let waiter = self?.postActionWakeContinuation {
                    self?.awaitingPostActionLumaFlag.replace(false)
                    self?.postActionWakeBaselineSignature = nil
                    self?.postActionWakeContinuation = nil
                    waiter.resume()
                }
            }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                self.postActionWakeContinuation = cont
            }
            awaitingPostActionLumaFlag.replace(false)
            postActionWakeBaselineSignature = nil
            timeoutTask.cancel()
        }
        // Allow canvas/web animations to finish transitioning before capturing the post-action frame & UIElementDelta.
        if settleAfterChangeMs > 0 {
            try? await Task.sleep(for: .milliseconds(settleAfterChangeMs))
        }
    }

    private func ensureTurnAlive(ticket: ActionGate.Ticket, generation: UInt64) throws {
        try Task.checkCancellation()
        guard isSessionActive, stateMachine.generation == generation, gate.isValid(ticket) else {
            throw CancellationError()
        }
    }

    private func handleTurnFailure(
        _ error: any Error,
        generation: UInt64,
        traceID: UUID?,
        turnStartedClock: ContinuousClock.Instant
    ) {
        guard stateMachine.generation == generation, isSessionActive else { return }
        Stage.record(.modelTurnFailed)
        setActuationPassthrough(false)
        statusMessage = error.localizedDescription
        showReadingReply(label: "执行中断", text: error.localizedDescription, isWarning: true)
        timeline.record("error", error.localizedDescription, frameID: latestFrame?.id)
        if let tid = traceID {
            debugTrace.updateTurn(tid) { trace in
                trace.outcome = .failed(error: error.localizedDescription)
                trace.totalWallMs = DebugTraceStore.ms(turnStartedClock.duration(to: .now))
            }
            debugTrace.persistSnapshotIfDebug()
        }
        debugTrace.logEvent("ERROR", error.localizedDescription)
        finishTurnAndDrainOrIdle(terminalStatus: nil)
    }

    func dismissReadingReply() {
        readingReplyAutoDismissTask?.cancel()
        readingReplyAutoDismissTask = nil
        readingReply = nil
    }

    private func showReadingReply(
        label: String,
        text: String,
        isWarning: Bool,
        autoDismissSeconds: Double? = 5.5
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let current = readingReply, current.text == trimmed, current.label == label {
            return
        }
        readingReplyAutoDismissTask?.cancel()
        let reply = HUDReply(label: label, text: trimmed, isWarning: isWarning)
        readingReply = reply
        if let delay = autoDismissSeconds, delay > 0 {
            let replyID = reply.id
            readingReplyAutoDismissTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.readingReply?.id == replyID else { return }
                self.readingReply = nil
                self.readingReplyAutoDismissTask = nil
            }
        }
    }

    // MARK: - Helpers

    nonisolated private static func isPassiveInspectionStep(_ step: AgentStep) -> Bool {
        switch step {
        case .observe, .zoom: return true
        default: return false
        }
    }

    nonisolated private static func stepDependsOnPriorViewport(_ step: AgentStep) -> Bool {
        switch step {
        case .click(let ref, let x, let y, _, _, _),
            .move(let ref, let x, let y),
            .scroll(let ref, let x, let y, _, _),
            .type(_, let ref, let x, let y, _, _):
            return ref != nil || (x != nil && y != nil)
        case .drag:
            return true
        case .hotkey, .invokeMenu, .openApp, .openURL, .wait, .zoom, .observe, .readFile, .writeFile, .editFile, .runCommand:
            return false
        }
    }

    nonisolated private static func isRepeatableNavigationBatch(_ steps: [AgentStep]) -> Bool {
        !steps.isEmpty && steps.allSatisfy { step in
            switch step {
            case .scroll, .observe:
                return true
            case .hotkey(let key, let mods):
                return mods.isEmpty && ["pagedown", "pageup"].contains(key.lowercased())
            default:
                return false
            }
        }
    }

    nonisolated private static func shouldVerifyCompletedOutcome(steps: [AgentStep]) -> Bool {
        guard !steps.isEmpty else { return false }
        return steps.contains { step in
            switch step {
            case .click, .drag, .scroll, .type, .invokeMenu, .openApp, .openURL:
                return true
            case .hotkey(let key, let mods):
                // Pure clipboard copy (`⌘C`) is the only standard shortcut with zero expected pixel mutation
                if Set(mods) == [.command] && key.lowercased() == "c" {
                    return false
                }
                return true
            case .move, .wait, .zoom, .observe, .readFile, .writeFile, .editFile, .runCommand:
                return false
            }
        }
    }

    /// Returns `true` when the batch's terminal action is a single left-click on a list/row/tree/text item or raw coordinate,
    /// where a `<1.8%` `.microHighlightOnly` feedback may represent mere row selection rather than the intended state transition.
    nonisolated private static func requiresStructuralTransitionVerification(
        steps: [AgentStep],
        uiContext: UIContextSnapshot?
    ) -> Bool {
        guard let last = steps.last,
            case .click(let ref, _, _, let button, let count, let modifiers) = last,
            button == .left,
            count == 1,
            modifiers.isEmpty
        else {
            return false
        }
        guard let ref else {
            // Raw (x,y) coordinate single-click on a custom/canvas surface
            return true
        }
        guard let role = uiContext?.element(forRef: ref)?.role.lowercased() else {
            return false
        }
        return ["row", "treeitem", "cell", "text", "statictext", "group"].contains(role)
    }

    private static func annotationForStep(
        _ step: AgentStep,
        context: UIContextSnapshot?
    ) -> OverlayAnnotation? {
        switch step {
        case .click(let ref, let x, let y, _, _, _),
            .move(let ref, let x, let y),
            .scroll(let ref, let x, let y, _, _),
            .type(_, let ref, let x, let y, _, _):
            if let ref, let el = context?.element(forRef: ref) {
                return OverlayAnnotation(
                    kind: .box,
                    x: el.box.x,
                    y: el.box.y,
                    width: max(12, el.box.width),
                    height: max(12, el.box.height),
                    text: step.summary
                )
            }
            if let x, let y {
                return OverlayAnnotation(kind: .circle, x: x, y: y, text: step.summary)
            }
            return nil

        default:
            return nil
        }
    }

    nonisolated private static func extractStreamingNarrationPreview(from partialJSON: String) -> String? {
        StreamingJSON.topLevelStringPreview(forKey: "narration", in: partialJSON, maxChars: 160)
    }
}
