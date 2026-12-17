import AppKit
import Foundation

public struct TurnTelemetry: Sendable {
    public let step: Int
    public let frameEncodeMs: Double
    public let frameKilobytes: Double
    public let ttftMs: Double
    public let firstActionMs: Double
    public let turnTotalMs: Double
    public let actionsSummary: String
}

public struct ConversationExchange: Sendable, Equatable {
    public let userPrompt: String
    public let assistantOutcome: String

    public init(userPrompt: String, assistantOutcome: String) {
        self.userPrompt = userPrompt
        self.assistantOutcome = assistantOutcome
    }
}

public enum AgentRunStatus: Sendable, Equatable {
    case idle
    case running(step: Int, detail: String)
    case waitingConfirmation(question: String)
    case waitingForGuidanceStep(instruction: String)
    case interrupted(reason: String)
    case completed(summary: String)
    case failed(message: String)
}

/// Orchestrates the closed-loop Vision -> Streaming Micro-DSL -> In-Process CGEvent pipeline.
@MainActor
public final class AgentSession: ObservableObject {
    @Published public private(set) var status: AgentRunStatus = .idle
    @Published public private(set) var latestTelemetry: TurnTelemetry?
    @Published public private(set) var actionLog: [String] = []
    @Published public private(set) var conversationHistory: [ConversationExchange] = []
    public private(set) var taskMode: AgentTaskMode = .control
    public var onAnnotationEvent: ((ScreenAnnotationEvent) -> Void)?

    public let screenStream: ScreenStream
    public let executor: ActionExecutor
    public let interruptionMonitor: InputInterruptionMonitor
    public let transceiver: GeminiTransceiver
    public lazy var liveSession: GeminiLiveSession = {
        let ls = GeminiLiveSession(pauseInput: { [weak executor] in executor?.setSpeechPaused(true) })
        ls.onLogEvent = { [weak self] msg in
            self?.actionLog.append(msg)
        }
        ls.onVoiceStopRequested = { [weak self] in
            self?.stopRun(reason: "已语音停止")
        }
        ls.onSpeechStarted = { [weak self] in
            self?.executor.setSpeechPaused(true)
            self?.transceiver.prewarmConnection()
        }
        ls.onSpeechFinished = { [weak executor] in executor?.setSpeechPaused(false) }
        ls.onVoiceCommandCommitted = { [weak self] command in
            self?.startTask(goal: command, fromVoice: true)
        }
        return ls
    }()

    private var workspaceNeedsSelection = false
    private var workspace: DisplayWorkspace?
    public var workspaceDisplayIDs: [CGDirectDisplayID] { workspace?.displays.map(\.id) ?? [] }

    public func selectWorkspace(first: CGDirectDisplayID, second: CGDirectDisplayID) {
        resetConversation()
        workspace = DisplayWorkspace(first, second)
        validateWorkspace()
    }

    public func validateWorkspace() {
        do { try workspace?.validate() }
        catch {
            workspaceNeedsSelection = true
            stop()
            status = .interrupted(reason: error.localizedDescription)
        }
    }

    public var maxSteps: Int = 15
    /// Settle pause (ms) after an action batch before grabbing the next frame from ScreenStream.
    public var postBatchSettleMs: UInt64 = 240

    private var activeTask: Task<Void, Never>?
    private var activeRunID: UInt64 = 0
    private var activeGoalText: String = ""
    private var activeRunExecutedSteps: [String] = []
    private var guidanceProgress: (goal: String, displayIndex: Int)?
    private var stepControlTarget: FocusedInputWindow?

    public init(
        screenStream: ScreenStream = ScreenStream(),
        executor: ActionExecutor = ActionExecutor(),
        interruptionMonitor: InputInterruptionMonitor = InputInterruptionMonitor(),
        transceiver: GeminiTransceiver = GeminiTransceiver()
    ) {
        self.screenStream = screenStream
        self.executor = executor
        self.interruptionMonitor = interruptionMonitor
        self.transceiver = transceiver

        self.executor.humanMouseStateProvider = { [weak interruptionMonitor] in
            (
                interruptionMonitor?.latestHumanMouseLocation,
                interruptionMonitor?.isHumanMouseButtonDown ?? false
            )
        }

        self.interruptionMonitor.onInterrupt = { [weak self] reason in
            Task { @MainActor [weak self] in
                self?.handlePhysicalInterruption(reason)
            }
        }
    }

    /// Warms up resident ScreenCaptureKit stream, EventTap interruption monitor, and HTTP/2 connection pool.
    public func warmUp() {
        transceiver.prewarmConnection()
        interruptionMonitor.start()
        Task {
            try? await screenStream.start()
        }
    }

    public func stop() {
        if liveSession.isActive { liveSession.discardPendingUtterance() }
        stopRun(reason: "已手动停止")
    }

    private func stopRun(reason: String) {
        interruptionMonitor.disarm()
        if taskMode == .control { executor.advanceGenerationAndRelease() }
        executor.hideVirtualCursorOverlay()
        clearAnnotations()
        activeRunID &+= 1
        activeTask?.cancel()
        activeTask = nil
        activeGoalText = ""
        activeRunExecutedSteps.removeAll()
        guidanceProgress = nil
        switch status {
        case .running, .waitingForGuidanceStep:
            status = .interrupted(reason: reason)
        default:
            break
        }
    }

    public func setTaskMode(_ mode: AgentTaskMode) {
        guard mode != taskMode else { return }
        stop()
        stepControlTarget = nil
        taskMode = mode
        status = .idle
    }

    public func clearAnnotations() {
        onAnnotationEvent?(.clear)
    }

    public func continueGuidance() {
        guard let guidanceProgress else { return }
        startTask(goal: guidanceProgress.goal)
    }

    private func emitAnnotation(_ event: ScreenAnnotationEvent, runID: UInt64) throws {
        guard !Task.isCancelled, runID == activeRunID else { throw CancellationError() }
        if case .draw(_, let displayID, let mapper) = event {
            guard CGDisplayIsActive(displayID) != 0, CGDisplayBounds(displayID) == mapper.cgDisplayBounds else {
                throw WorkspaceError.layout
            }
        }
        onAnnotationEvent?(event)
    }

    /// Clears multi-turn session history to start a brand-new topic.
    public func resetConversation() {
        stop()
        workspaceNeedsSelection = false
        workspace = nil
        stepControlTarget = nil
        conversationHistory.removeAll()
        actionLog.removeAll()
        latestTelemetry = nil
        status = .idle
    }

    /// Runs a goal to completion, preserving prior turns in `conversationHistory`.
    /// Supports full-duplex Live Steering: if called while an existing task is mid-flight,
    /// snapshots the partial progress into `conversationHistory` before seamlessly steering to the new goal!
    public func startTask(goal: String) {
        startTask(goal: goal, fromVoice: false)
    }

    public func shouldActivateTarget(for goal: String) -> Bool {
        taskMode == .control && stepControlTarget == nil && DirectionalInput.match(goal) == nil &&
            !GeminiLiveSession.isStopCommand(goal)
    }

    private func startTask(goal: String, fromVoice: Bool) {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if GeminiLiveSession.isStopCommand(trimmed) {
            stop()
            return
        }

        if case .running(let curStep, _) = status, !activeGoalText.isEmpty {
            let doneSoFar = activeRunExecutedSteps.isEmpty
                ? "刚启动"
                : activeRunExecutedSteps.suffix(3).joined(separator: " | ")
            let steeringRecord = ConversationExchange(
                userPrompt: activeGoalText,
                assistantOutcome: "[执行至第 \(curStep) 步时用户实时插话转向新指令；已执行: \(doneSoFar)]"
            )
            conversationHistory.append(steeringRecord)
            if conversationHistory.count > 6 {
                conversationHistory.removeFirst(conversationHistory.count - 6)
            }
            DiagnosticLog.info("Full-duplex Live Steering interrupting step \(curStep) ('\(activeGoalText)') -> new goal '\(trimmed)'")
        }

        DiagnosticLog.info("AgentSession.startTask(goal: \(trimmed))")
        let initialDisplay = guidanceProgress?.displayIndex ?? 0
        stopRun(reason: "已切换到新指令")
        if fromVoice, workspace == nil, shouldActivateTarget(for: trimmed) {
            ScreenStream.activateTopWindowOnDisplay(screenStream.effectiveTargetDisplayID())
        }
        activeRunID &+= 1
        let myRunID = activeRunID
        activeGoalText = trimmed
        activeRunExecutedSteps.removeAll()
        actionLog.removeAll()
        latestTelemetry = nil
        status = .running(step: 1, detail: "准备画面与虚拟光标...")

        activeTask = Task { [weak self] in
            guard let self else { return }
            if DirectionalInput.match(trimmed) == nil, LocalReflexRouter.match(goal: trimmed) == nil {
                try? await Task.sleep(for: .milliseconds(70))
            }
            guard !Task.isCancelled, self.activeRunID == myRunID else { return }
            await self.runLoop(goal: trimmed, runID: myRunID, initialDisplay: initialDisplay)
        }
    }

    /// Awaits completion of the current task (convenient for CLI one-shot runs).
    public func runTaskAndWait(goal: String) async -> AgentRunStatus {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        activeRunID &+= 1
        let myRunID = activeRunID
        actionLog.removeAll()
        latestTelemetry = nil
        status = .running(step: 1, detail: "准备画面与热连接...")
        await runLoop(goal: trimmed, runID: myRunID, initialDisplay: 0)
        return status
    }

    // MARK: - Core Streaming Closed Loop

    private func runLoop(goal: String, runID: UInt64, initialDisplay: Int) async {
        if workspaceNeedsSelection {
            status = .interrupted(reason: WorkspaceError.layout.localizedDescription)
            return
        }
        let mode = taskMode
        let perms = PermissionHelper.currentStatus()
        let needsAccessibility = mode == .control && !perms.accessibilityGranted
        if needsAccessibility || !perms.screenRecordingGranted {
            if mode == .guide {
                PermissionHelper.requestScreenRecordingPromptAndSettings()
            } else {
                PermissionHelper.promptAndOpenSettingsForMissingPermissions()
            }
            var missing: [String] = []
            if needsAccessibility { missing.append("辅助功能 (Accessibility)") }
            if !perms.screenRecordingGranted { missing.append("屏幕录制 (Screen Recording)") }
            let msg = "缺少 \(missing.joined(separator: " 与 ")) 权限，已自动打开系统设置授权页（也可点面板上的「在 Finder 定位 App」拖入列表）。"
            status = .failed(message: msg)
            appendLog("⚠️ \(msg)")
            return
        }

        interruptionMonitor.start()

        // Zero-LLM (<5ms) Instant Local Reflex Path for unambiguous single-step gestures ("往下滑", "刷新", "返回", "打开 Chrome")
        let workspace = self.workspace
        if mode == .control, await handleDirectionalInput(goal: goal, runID: runID) { return }
        guard !Task.isCancelled, activeRunID == runID else { return }
        if mode == .control, workspace == nil, let reflex = LocalReflexRouter.match(goal: goal) {
            let reflexStart = ContinuousClock.now
            let targetDisp = screenStream.effectiveTargetDisplayID()
            let dispBounds = CGDisplayBounds(targetDisp)
            let mapper = CoordinateMapper(cgDisplayBounds: dispBounds)
            let expectedGen = executor.advanceGenerationAndRelease()
            let launchOnly: Bool
            if case .openApp = reflex.actions.first { launchOnly = true } else { launchOnly = false }
            if !launchOnly { executor.beginActionBatch(targetDisplayBounds: dispBounds) }
            defer { if !launchOnly { executor.endActionBatch() } }
            do {
                for action in reflex.actions {
                    DiagnosticLog.info("⚡ Instant Local Reflex executing: \(action)")
                    try await executor.execute(action, mapper: mapper, expectedGeneration: expectedGen)
                    if case .openApp = action, let newDisp = ScreenStream.displayIDOfFrontmostAppWindow() {
                        screenStream.setLockedDisplayID(newDisp)
                    }
                }
            } catch {
                guard !Task.isCancelled, activeRunID == runID else { return }
                if (error as? ActionExecutorError) == .speechInterruptedInput {
                    status = .interrupted(reason: error.localizedDescription)
                } else {
                    status = .failed(message: error.localizedDescription)
                }
                return
            }
            guard !Task.isCancelled, activeRunID == runID else { return }
            let elapsedMs = Self.ms(from: reflexStart, to: .now)
            latestTelemetry = TurnTelemetry(
                step: 1,
                frameEncodeMs: 0,
                frameKilobytes: 0,
                ttftMs: elapsedMs,
                firstActionMs: elapsedMs,
                turnTotalMs: elapsedMs,
                actionsSummary: "⚡本地直执: \(reflex.summary)"
            )
            appendLog(String(format: "⚡ 本地执行 [%.1fms]: %@", elapsedMs, reflex.summary))
            let completed = AgentRunStatus.completed(summary: reflex.summary)
            activeGoalText = ""
            recordConversationTurn(goal: goal, terminalStatus: completed)
            status = completed
            executor.hideVirtualCursorOverlay()
            return
        }

        let cfg = transceiver.currentConfiguration()
        var rollingContext = RollingContext(
            userGoal: goal,
            priorExchanges: conversationHistory,
            maxRetainedFrames: cfg.maxRetainedFrames,
            taskMode: mode
        )
        var pendingAXContext: String? = nil
        var previousClickNormalized: (x: Double, y: Double)? = nil
        var lastStepSignature: String = ""
        var lastFrameByteCount: Int = 0
        var repeatedNoOpStreak: Int = 0

        var activeDisplay = initialDisplay
        for step in 1...maxSteps {
            if Task.isCancelled || activeRunID != runID { return }

            let turnStart = ContinuousClock.now
            DiagnosticLog.info("runLoop step \(step) starting snapshotJPEG()")
            status = .running(step: step, detail: "读取常驻屏幕帧...")

            let frame: CapturedFrame
            let overview: CapturedFrame?
            do {
                if let workspace {
                    let pointer = executor.currentVirtualPointer(in: workspace.displays[activeDisplay].bounds)
                    let pair = try await ScreenStream.workspaceFrames(workspace, active: activeDisplay, pointer: pointer)
                    frame = pair.0
                    overview = pair.1
                } else {
                    let targetBounds = CGDisplayBounds(screenStream.effectiveTargetDisplayID())
                    let vp = executor.currentVirtualPointer(in: targetBounds)
                    frame = try await screenStream.snapshotJPEG(virtualCursorPoint: vp)
                    overview = nil
                }
                guard !Task.isCancelled, activeRunID == runID else { return }
            } catch {
                guard !Task.isCancelled, activeRunID == runID else { return }
                clearAnnotations()
                executor.hideVirtualCursorOverlay()
                status = .failed(message: error.localizedDescription)
                appendLog("❌ 截屏失败: \(error.localizedDescription)")
                return
            }

            let front = workspace == nil ? NSWorkspace.shared.frontmostApplication : nil
            let frontApp = workspace == nil ? front?.localizedName : AccessibilityInspector.topmostWindow(in: frame.mapper.cgDisplayBounds)?.appName
            var metaParts = ["Step \(step)", "FrontApp: \(frontApp ?? "Unknown")"]
            if let winSummary = AccessibilityInspector.activeWindowNormalizedBoundsSummary(mapper: frame.mapper) {
                metaParts.append(winSummary)
            }
            metaParts.append("Cursor: \(frame.cursorNormalized.x),\(frame.cursorNormalized.y)")
            var metaText = metaParts.joined(separator: " | ")

            if let workspace { metaText += "\n" + workspace.instructions(active: activeDisplay) }

            if repeatedNoOpStreak >= 1 {
                metaText += "\n⚠️ LOOP WARNING: Your previous action (\(lastStepSignature)) repeated \(repeatedNoOpStreak)x without changing the screen! DO NOT repeat the same coordinates/keys! Use 'hotkey cmd+l' for browser URLs, pick a different '@ X,Y' from [AX Interactive Elements], or output 'done <summary>' if finished."
            }

            // Proactively attach fast (<48ms) macOS Accessibility interactive element centers on every turn
            // so buttons, links, tabs, and inputs hit with 0px error on the very first click!
            let axReport = pendingAXContext ?? AccessibilityInspector.inspectInteractiveElements(
                mapper: frame.mapper,
                focusNormalized: previousClickNormalized,
                maxElements: 38,
                timeBudgetMs: 48.0, requireTargetDisplay: workspace != nil
            )
            pendingAXContext = nil
            metaText += "\n" + axReport
            rollingContext.beginTurn(stepNumber: step, frameMetaText: metaText, jpegData: frame.jpegData, overview: overview?.jpegData)

            let expectedGen = mode == .guide ? executor.generation : executor.advanceGenerationAndRelease()
            // Do NOT arm physical mouse-move interruption while waiting for the model to think!
            // Arm it only at the moment we actually begin injecting cursor/keyboard actions.
            interruptionMonitor.disarm()
            status = .running(step: step, detail: "等待模型响应...")

            let streamStart = ContinuousClock.now
            let parserBox = StreamingStateBox()
            let progress = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self, self.activeRunID == runID,
                          case .running(let activeStep, let detail) = self.status,
                          activeStep == step, detail.hasPrefix("等待模型响应") else { return }
                    let seconds = streamStart.duration(to: .now).components.seconds
                    self.status = .running(step: step, detail: "等待模型响应 · \(seconds) 秒 · ⌘. 停止")
                }
            }
            defer { progress.cancel() }
            defer {
                if parserBox.didArmMonitor {
                    executor.endActionBatch()
                }
            }

            let dispatchActions: @Sendable ([DSLAction]) async throws -> Void = { [weak self, executor, interruptionMonitor, screenStream] actions in
                for action in actions {
                    try Task.checkCancellation()
                    if parserBox.displaySwitch.targetIndex != nil || parserBox.terminalStatus != nil { return }
                    if workspace != nil && parserBox.didOpenAppFence { return }
                    try workspace?.validate()
                    guard mode.allows(action) else { throw GuidanceError.unsupportedAction }
                    if parserBox.didOpenAppFence {
                        // Allow coordinate-free keyboard shortcuts/typing right after `open <App>`; skip only blind mouse coordinates!
                        switch action {
                        case .click(let ox, let oy, _, _) where ox != nil && oy != nil:
                            DiagnosticLog.info("Skipping post-openApp blind click until fresh frame: \(action)")
                            continue
                        case .moveAbsolute, .dragTo, .annotate:
                            DiagnosticLog.info("Skipping post-openApp blind move/drag until fresh frame: \(action)")
                            continue
                        default:
                            break
                        }
                    }
                    parserBox.recordFirstAction(since: turnStart)
                    switch action {
                    case .annotate(let annotation):
                        try await self?.emitAnnotation(.draw(annotation, displayID: frame.displayID, mapper: frame.mapper), runID: runID)
                        parserBox.didAnnotate = true
                    case .clearAnnotations:
                        try await self?.emitAnnotation(.clear, runID: runID)
                        parserBox.didAnnotate = false
                    case .selectDisplay(let number):
                        guard workspace != nil else { throw WorkspaceError.selection }
                        try parserBox.displaySwitch.select(number)
                    case .done(let summary):
                        if parserBox.hasMutatingAction {
                            DiagnosticLog.info("Deferring premature `done` until next verification frame")
                        } else {
                            parserBox.markTerminal(.completed(summary: summary.isEmpty ? "任务已完成" : summary))
                        }
                    case .ask(let question):
                        if mode == .guide {
                            parserBox.markTerminal(.waitingForGuidanceStep(instruction: question.isEmpty ? "完成标注的操作后点击「下一步」。" : question))
                        } else {
                            parserBox.markTerminal(.waitingConfirmation(question: question.isEmpty ? "请确认是否继续操作" : question))
                        }
                    case .inspect(let optX, let optY):
                        let focus: (x: Double, y: Double)? = {
                            if let ix = optX, let iy = optY { return (ix, iy) }
                            return nil
                        }()
                        let report = AccessibilityInspector.inspectInteractiveElements(
                            mapper: frame.mapper,
                            focusNormalized: focus, requireTargetDisplay: workspace != nil
                        )
                        parserBox.setInspectedAXReport(report)
                        DiagnosticLog.info("Executed AX inspect (lines=\(report.components(separatedBy: "\n").count))")
                    default:
                        if parserBox.terminalStatus == nil {
                            try await executor.waitForSpeechPause(expectedGeneration: expectedGen)
                            if !parserBox.didArmMonitor {
                                parserBox.didArmMonitor = true
                                executor.beginActionBatch(targetDisplayBounds: frame.mapper.cgDisplayBounds, raiseWindow: workspace == nil)
                                interruptionMonitor.arm()
                            }
                            parserBox.recordExecutedAction(action, fallbackCursor: frame.cursorNormalized)
                            // Avoid a file open and a UI log entry for every typed character.
                            switch action {
                            case .typeDelta: break
                            default: DiagnosticLog.info("Executing action: \(action)")
                            }
                            try await executor.execute(
                                action,
                                mapper: frame.mapper,
                                expectedGeneration: expectedGen,
                                verifyKeyboardFocus: workspace != nil
                            )
                            if case .openApp = action {
                                parserBox.didOpenAppFence = true
                                if workspace == nil, let newDisp = ScreenStream.displayIDOfFrontmostAppWindow() {
                                    DiagnosticLog.info("openApp activated window on display \(newDisp) -> updating lockedDisplayID")
                                    screenStream.setLockedDisplayID(newDisp)
                                }
                            }
                        }
                    }
                }
            }

            do {
                let onFirstTok: @Sendable () -> Void = { [weak self] in
                    parserBox.recordFirstToken(since: streamStart)
                    Task { @MainActor [weak self] in
                        guard let self, self.activeRunID == runID, case .running = self.status else { return }
                        self.status = .running(step: step, detail: mode == .guide ? "正在定位下一步…" : "正在流式执行动作...")
                    }
                }
                let onChunk: @Sendable (String) async throws -> Void = { chunk in
                    let readyActions = parserBox.feed(chunk)
                    try await dispatchActions(readyActions)
                }

                try await transceiver.streamTurn(
                    context: rollingContext,
                    onFirstToken: onFirstTok,
                    onTextChunk: onChunk
                )

                // Flush any trailing line or multi-line `done` summary
                let trailingActions = parserBox.finish()
                try await dispatchActions(trailingActions)
            } catch is CancellationError {
                if activeRunID == runID { interruptionMonitor.disarm() }
                return
            } catch ActionExecutorError.staleGeneration {
                if activeRunID == runID { interruptionMonitor.disarm() }
                return
            } catch {
                // Ignore URLSession -999 (`URLError.cancelled` / "已取消") when steering or stopping a task!
                let nsErr = error as NSError
                if Task.isCancelled
                    || activeRunID != runID
                    || (error as? URLError)?.code == .cancelled
                    || (nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled) {
                    DiagnosticLog.info("Step \(step) cancelled cleanly for task switch")
                    return
                }
                interruptionMonitor.disarm()
                clearAnnotations()
                if error is WorkspaceError || (error as? ActionExecutorError) == .speechInterruptedInput {
                    executor.hideVirtualCursorOverlay()
                    status = .interrupted(reason: error.localizedDescription)
                    return
                }
                status = .failed(message: error.localizedDescription)
                appendLog("❌ Step \(step) 异常: \(error.localizedDescription)")
                return
            }

            guard !Task.isCancelled, activeRunID == runID else { return }
            interruptionMonitor.disarm()

            let completedLines = parserBox.displaySwitch.appliedLines(
                parserBox.completedLines, stopAfterOpen: workspace != nil && parserBox.didOpenAppFence
            )
            let dslTranscript = completedLines.joined(separator: "\n")
            rollingContext.completeLatestTurn(modelDSL: dslTranscript)

            // Detect stuck repeated-action loops (same DSL + <2% visual JPEG size delta)
            let currentSig = completedLines.joined(separator: ";")
            let byteDeltaRatio = lastFrameByteCount > 0
                ? abs(Double(frame.jpegData.count - lastFrameByteCount)) / Double(lastFrameByteCount)
                : 1.0
            if !currentSig.isEmpty && currentSig == lastStepSignature && byteDeltaRatio < 0.025 {
                repeatedNoOpStreak += 1
                DiagnosticLog.info("Loop detector: repeated action '\(currentSig)' with minimal screen change (streak=\(repeatedNoOpStreak))")
            } else {
                repeatedNoOpStreak = 0
            }
            lastStepSignature = currentSig
            lastFrameByteCount = frame.jpegData.count

            if repeatedNoOpStreak >= 3 {
                clearAnnotations()
                executor.hideVirtualCursorOverlay()
                activeGoalText = ""
                let msg = "检测到连续重复无效点击/按键，已自动中断防卡死（建议尝试语音换个说法或切换 🚀直连 / 🧠深度 模型）。"
                status = .completed(summary: msg)
                return
            }

            // Populate next turn's AX element coordinates if explicitly requested OR if model missed a small link twice near the same spot
            if let explicitReport = parserBox.inspectedAXReport {
                pendingAXContext = explicitReport
            } else if let curClick = parserBox.lastClickedNormalized {
                if let prevClick = previousClickNormalized,
                   hypot(curClick.x - prevClick.x, curClick.y - prevClick.y) <= 75.0 {
                    DiagnosticLog.info("Detected repeated nearby click near (\(Int(curClick.x)),\(Int(curClick.y))) -> auto-attaching AX UI elements")
                    pendingAXContext = AccessibilityInspector.inspectInteractiveElements(
                        mapper: frame.mapper,
                        focusNormalized: curClick,
                        maxElements: 28, requireTargetDisplay: workspace != nil
                    )
                }
                previousClickNormalized = curClick
            } else if parserBox.didNavigateContext {
                previousClickNormalized = nil
            }

            let totalMs = Self.ms(from: turnStart, to: .now)
            let compactActions = completedLines
                .map { $0.count > 64 ? String($0.prefix(61)) + "..." : $0 }
                .joined(separator: " → ")
            let telemetry = TurnTelemetry(
                step: step,
                frameEncodeMs: frame.encodeDurationMs + (overview?.encodeDurationMs ?? 0),
                frameKilobytes: Double(frame.jpegData.count + (overview?.jpegData.count ?? 0)) / 1024.0,
                ttftMs: parserBox.ttftMs ?? totalMs,
                firstActionMs: parserBox.firstActionMs ?? totalMs,
                turnTotalMs: totalMs,
                actionsSummary: compactActions
            )
            latestTelemetry = telemetry
            appendLog(
                String(
                    format: "⚡ Step %d [帧 %.1fms/%.0fKB | TTFT %.0fms | 首动作 %.0fms | 总 %.0fms]: %@",
                    step,
                    telemetry.frameEncodeMs,
                    telemetry.frameKilobytes,
                    telemetry.ttftMs,
                    telemetry.firstActionMs,
                    telemetry.turnTotalMs,
                    telemetry.actionsSummary.isEmpty ? "(无指令)" : telemetry.actionsSummary
                )
            )

            if !compactActions.isEmpty {
                activeRunExecutedSteps.append("Step\(step): \(compactActions)")
            }

            if let next = parserBox.displaySwitch.targetIndex, next != activeDisplay {
                clearAnnotations()
                activeDisplay = next
                previousClickNormalized = nil
                pendingAXContext = nil
                lastStepSignature = ""
                lastFrameByteCount = 0
                repeatedNoOpStreak = 0
            }

            if parserBox.didAnnotate, parserBox.displaySwitch.targetIndex == nil,
               !parserBox.hasMutatingAction, !parserBox.didArmMonitor, parserBox.inspectedAXReport == nil {
                parserBox.markTerminal(mode == .guide
                    ? .waitingForGuidanceStep(instruction: "完成标注的操作后点击「下一步」。")
                    : .completed(summary: "已在屏幕上标出目标。"))
            }

            if let terminal = parserBox.terminalStatus {
                executor.hideVirtualCursorOverlay()
                activeGoalText = ""
                if case .waitingForGuidanceStep = terminal {
                    guidanceProgress = (goal, activeDisplay)
                }
                recordConversationTurn(goal: goal, terminalStatus: terminal)
                status = terminal
                return
            }

            if completedLines.isEmpty {
                executor.hideVirtualCursorOverlay()
                activeGoalText = ""
                status = .failed(message: "未收到可执行的模型指令，请检查模型配置或重新描述任务。")
                return
            }

            status = .running(step: step, detail: "已执行: \(completedLines.last ?? "")")
            if mode == .control, let search = BrowserSearch(goal: goal, lines: completedLines), let pid = front?.processIdentifier {
                let start = ContinuousClock.now
                repeat {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled, activeRunID == runID else { return }
                    guard let title = AccessibilityInspector.focusedBrowserTitle(pid: pid) else { break }
                    if search.matches(title: title) {
                        let result = AgentRunStatus.completed(summary: "已确认搜索结果页：\(search.query)")
                        appendLog("浏览器标题验证通过，耗时 \(Int(Self.ms(from: start, to: .now)))ms")
                        executor.hideVirtualCursorOverlay()
                        activeGoalText = ""
                        recordConversationTurn(goal: goal, terminalStatus: result)
                        status = result
                        return
                    }
                } while start.duration(to: .now) < .milliseconds(800)
                let remaining = Double(postBatchSettleMs) - Self.ms(from: start, to: .now)
                if remaining > 0 { try? await Task.sleep(for: .milliseconds(remaining)) }
            } else {
                try? await Task.sleep(nanoseconds: postBatchSettleMs * 1_000_000)
            }
        }

        guard !Task.isCancelled, activeRunID == runID else { return }
        clearAnnotations()
        executor.hideVirtualCursorOverlay()
        activeGoalText = ""
        let limitStatus = AgentRunStatus.completed(summary: "已达到单轮最大步数限制 (\(maxSteps) 步)，可继续输入或说出指令接着执行。")
        recordConversationTurn(goal: goal, terminalStatus: limitStatus)
        status = limitStatus
    }

    private func handleDirectionalInput(goal: String, runID: UInt64) async -> Bool {
        func finish(_ result: AgentRunStatus) {
            activeGoalText = ""
            recordConversationTurn(goal: goal, terminalStatus: result)
            status = result
        }

        guard let input = DirectionalInput.match(goal) else {
            guard stepControlTarget != nil else { return false }
            finish(.waitingConfirmation(question: "逐步操控中。请说一个方向，或说「退出逐步操控」再执行其他任务。"))
            return true
        }

        if input == .endStepControl || input == .resumeAutomaticPlay {
            stepControlTarget = nil
            if input == .resumeAutomaticPlay { return false }
            finish(.completed(summary: "已退出逐步操控。"))
            return true
        }

        let generation = executor.generation
        do {
            try await executor.waitForSpeechPause(expectedGeneration: generation)
            guard !Task.isCancelled, activeRunID == runID else { return true }
            try workspace?.validate()
            guard let focused = AccessibilityInspector.focusedInputWindow(),
                  workspace == nil || workspaceDisplayIDs.contains(focused.displayID) else {
                finish(.waitingConfirmation(question: "请先聚焦工作区内要操作的窗口，再说一次指令。"))
                return true
            }
            switch input {
            case .startStepControl:
                guard !focused.isEditingText else {
                    finish(.waitingConfirmation(question: "请先把焦点移到游戏或应用的操作区域，再说「听我指挥」。"))
                    return true
                }
                stepControlTarget = focused
                finish(.completed(summary: "已锁定当前窗口。每次说一个方向，我只按一次方向键。"))
            case .contextual(let direction):
                if let target = stepControlTarget {
                    guard target.matches(focused), target.title == focused.title else {
                        finish(.waitingConfirmation(question: "当前焦点已离开逐步操控的窗口。请切回原窗口，或重新说「听我指挥」。"))
                        return true
                    }
                } else if !focused.title.localizedCaseInsensitiveContains("2048") {
                    finish(.waitingConfirmation(question: "你是想按「\(direction.chineseName)」方向键，还是向\(direction.chineseName)滚动页面？"))
                    return true
                }
                try await executor.performSingleDirection(input, target: focused, expectedGeneration: generation)
                guard !Task.isCancelled, activeRunID == runID else { return true }
                finish(.completed(summary: "已按一次\(direction.chineseName)方向键。"))
            case .key(let direction):
                if let target = stepControlTarget, !target.matches(focused) || target.title != focused.title {
                    finish(.waitingConfirmation(question: "请先把焦点切回逐步操控的窗口。"))
                    return true
                }
                try await executor.performSingleDirection(input, target: focused, expectedGeneration: generation)
                guard !Task.isCancelled, activeRunID == runID else { return true }
                finish(.completed(summary: "已按一次\(direction.chineseName)方向键。"))
            case .scroll(let direction):
                try await executor.performSingleDirection(input, target: focused, expectedGeneration: generation)
                guard !Task.isCancelled, activeRunID == runID else { return true }
                finish(.completed(summary: "已向\(direction.chineseName)滚动。"))
            case .endStepControl, .resumeAutomaticPlay:
                break
            }
        } catch {
            guard !Task.isCancelled, activeRunID == runID else { return true }
            finish(.interrupted(reason: error.localizedDescription))
        }
        return true
    }

    private func recordConversationTurn(goal: String, terminalStatus: AgentRunStatus) {
        let outcome: String
        switch terminalStatus {
        case .completed(let summary):
            outcome = summary
        case .waitingConfirmation(let question):
            outcome = "[等待用户确认] \(question)"
        case .waitingForGuidanceStep(let instruction):
            outcome = "[已展示的引导步骤] \(instruction)"
        case .interrupted(let reason):
            outcome = "[被中断] \(reason)"
        case .failed, .idle, .running:
            return
        }
        let compactOutcome = outcome.count > 420 ? String(outcome.prefix(417)) + "..." : outcome
        conversationHistory.append(ConversationExchange(userPrompt: goal, assistantOutcome: compactOutcome))
        if conversationHistory.count > 6 {
            conversationHistory.removeFirst(conversationHistory.count - 6)
        }
    }

    public func toggleLiveVoiceSession() {
        if liveSession.isActive {
            liveSession.stop()
        } else {
            // Stop any one-shot text loop before entering full-duplex Live mode
            stop()
            interruptionMonitor.start()
            let cfg = transceiver.currentConfiguration()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.liveSession.start(
                    apiKey: cfg.geminiLiveApiKey,
                    model: cfg.geminiLiveModel,
                    baseURL: cfg.baseURL
                )
            }
        }
    }

    private func handlePhysicalInterruption(_ reason: InterruptionReason) {
        switch status {
        case .running, .waitingForGuidanceStep:
            stop()
            status = .interrupted(reason: reason.description)
            appendLog("🛑 \(reason.description)")
        default:
            if reason == .emergencyStopShortcut {
                stop()
            } else {
                clearAnnotations()
            }
        }
    }

    private func appendLog(_ entry: String) {
        actionLog.append(entry)
        DiagnosticLog.info(entry)
    }

    nonisolated static func ms(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: end)
        return Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1_000_000_000_000_000.0
    }
}

private enum GuidanceError: LocalizedError {
    case unsupportedAction

    var errorDescription: String? {
        "模型尝试执行桌面操作。引导模式已停止，请重新发起引导。"
    }
}

/// Thread-safe box holding per-turn streaming parser & timing state inside async SSE callbacks.
private final class StreamingStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var parser = StreamingDSLParser()
    private(set) var ttftMs: Double?
    private(set) var firstActionMs: Double?
    private(set) var terminalStatus: AgentRunStatus?
    private(set) var inspectedAXReport: String?
    private(set) var lastClickedNormalized: (x: Double, y: Double)?
    private(set) var didNavigateContext: Bool = false
    var didArmMonitor: Bool = false
    var displaySwitch = DisplaySwitch()
    var didOpenAppFence: Bool = false
    var hasMutatingAction: Bool = false
    var didAnnotate = false

    func setInspectedAXReport(_ report: String) {
        lock.withLock {
            inspectedAXReport = report
        }
    }

    func recordExecutedAction(_ action: DSLAction, fallbackCursor: (x: Int, y: Int)) {
        switch action {
        case .click(let optX, let optY, _, _):
            hasMutatingAction = true
            lastClickedNormalized = (optX ?? Double(fallbackCursor.x), optY ?? Double(fallbackCursor.y))
        case .openApp:
            hasMutatingAction = true
            didNavigateContext = true
        case .pressKey(let k):
            if k == "return" || k == "enter" {
                hasMutatingAction = true
            }
            didNavigateContext = true
        case .hotkey:
            didNavigateContext = true
        case .dragTo, .typeDelta:
            hasMutatingAction = true
        case .scroll:
            didNavigateContext = true
        case .selectDisplay, .moveAbsolute, .moveRelative, .inspect, .annotate, .clearAnnotations, .typeLineFinished, .wait, .done, .ask:
            break
        }
    }

    var completedLines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return parser.completedLines
    }

    func recordFirstToken(since start: ContinuousClock.Instant) {
        lock.lock()
        if ttftMs == nil {
            ttftMs = AgentSession.ms(from: start, to: .now)
        }
        lock.unlock()
    }

    func recordFirstAction(since start: ContinuousClock.Instant) {
        lock.lock()
        if firstActionMs == nil {
            firstActionMs = AgentSession.ms(from: start, to: .now)
        }
        lock.unlock()
    }

    func feed(_ chunk: String) -> [DSLAction] {
        lock.lock()
        defer { lock.unlock() }
        return parser.feed(chunk)
    }

    func finish() -> [DSLAction] {
        lock.lock()
        defer { lock.unlock() }
        return parser.finish()
    }

    func markTerminal(_ st: AgentRunStatus) {
        lock.lock()
        if terminalStatus == nil {
            terminalStatus = st
        }
        lock.unlock()
    }
}
