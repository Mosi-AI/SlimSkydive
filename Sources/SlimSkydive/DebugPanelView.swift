import AppKit
import SlimSkydiveCore
import SwiftUI

/// Resizable, multi-monitor-friendly live X-ray inspector window.
/// Can be dragged onto a secondary monitor while SlimSkydive observes & operates the Primary Display.
struct DebugPanelView: View {
    @ObservedObject var traceStore: DebugTraceStore

    var body: some View {
        VStack(spacing: 0) {
            liveMetricsHeader
            Divider()

            HSplitView {
                turnSidebar
                    .frame(minWidth: 250, idealWidth: 280, maxWidth: 350)

                detailPane
                    .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
    }

    // MARK: - Top Live Gauges Bar

    private var liveMetricsHeader: some View {
        HStack(spacing: 14) {
            metricBadge(
                title: "模型长连接",
                value: traceStore.warmupState + (traceStore.warmupDurationMs.map { String(format: " (%.0fms)", $0) } ?? ""),
                icon: "bolt.horizontal.circle.fill",
                tint: .teal
            )

            metricBadge(
                title: "主屏流",
                value: traceStore.liveFrameID == 0
                    ? "未采集"
                    : String(
                        format: "#%llu · %@ · %.0fKB · Δ%.1f",
                        traceStore.liveFrameID,
                        traceStore.liveFrameResolution,
                        traceStore.liveFrameKB,
                        traceStore.liveLumaMeanDelta
                    ),
                icon: "display",
                tint: .blue
            )

            metricBadge(
                title: "AX / OCR",
                value: String(
                    format: "%@ · %d项 · %.0fms",
                    traceStore.liveAXApp,
                    traceStore.liveAXElementCount,
                    traceStore.liveAXScanMs
                ),
                icon: "list.bullet.rectangle",
                tint: .purple
            )

            let totals = traceStore.sessionUsageTotals
            if totals.promptTokens > 0 || totals.completionTokens > 0 {
                let hitStr = totals.cacheHitRatio.map { String(format: " · 缓存%.0f%%", $0 * 100) } ?? ""
                metricBadge(
                    title: "累计 Token",
                    value: "入\(formatCompact(totals.promptTokens)) / 出\(formatCompact(totals.completionTokens))\(hitStr)",
                    icon: "cpu",
                    tint: .indigo
                )
            }

            metricBadge(
                title: "语音",
                value: traceStore.liveVoiceState
                    + (traceStore.lastEndpointToFinalMs.map { String(format: " (%.0fms)", $0) } ?? ""),
                icon: "waveform",
                tint: .orange
            )

            Spacer()

            if let copiedBanner = traceStore.copiedBanner {
                Text(copiedBanner)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }

            Button {
                let dump = traceStore.exportDiagnosticMarkdown(for: nil, maxRecentTurns: 40)
                copyToPasteboard(dump, toast: "已复制全部轮次 Markdown")
            } label: {
                Label("导出全部", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                let dump = traceStore.exportDiagnosticMarkdown(for: traceStore.selectedTurn)
                copyToPasteboard(dump, toast: "已复制本轮完整诊断 Markdown")
            } label: {
                Label("复制本轮", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button("清空") {
                traceStore.clearAll()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func metricBadge(title: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Left Turn List Sidebar

    private var turnSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("决策轮次 (\(traceStore.turns.count))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("共 \(traceStore.events.count) 事件")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(10)

            Divider()

            if traceStore.turns.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("尚未发起模型请求\n在面板中说话或输入指令即可实时追踪")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding()
            } else {
                List(traceStore.turns, selection: $traceStore.selectedTurnID) { turn in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text("#\(turn.turnNumber)")
                                .font(.caption.monospacedDigit().weight(.bold))
                            chip(turn.protocolMode == "Native Tools" ? "Tools" : (turn.protocolMode == "JSON Fallback" ? "Fallback" : "JSON"),
                                 tint: turn.protocolMode == "Native Tools" ? .teal : .orange)
                            if turn.retryCount > 0 {
                                chip("重试×\(turn.retryCount)", tint: .red)
                            }
                            Spacer()
                            Text(String(format: "%.0f ms", turn.totalWallMs))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(turn.totalWallMs > 4000 ? .orange : .primary)
                        }

                        if !turn.toolCalls.isEmpty {
                            Text(turn.toolCalls.map(\.shortBadgeText).joined(separator: " · "))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.teal)
                                .lineLimit(1)
                        } else if !turn.userText.isEmpty {
                            Text(turn.userText)
                                .font(.caption)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Circle()
                                .fill(colorForOutcome(turn.outcome))
                                .frame(width: 7, height: 7)
                            Text(turn.outcome.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            if let ratio = turn.usage?.cacheHitRatio {
                                Text(String(format: "Hit%.0f%%", ratio * 100))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(ratio >= 0.4 ? .green : .secondary)
                            }
                            if let ttft = turn.ttftMs {
                                Text(String(format: "%.0fms", ttft))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(turn.id)
                }
            }
        }
    }

    // MARK: - Right Detail Inspector

    private var detailPane: some View {
        VStack(spacing: 0) {
            Picker("", selection: $traceStore.activeTab) {
                ForEach(DebugTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(10)

            Divider()

            if traceStore.activeTab == .eventLog {
                eventLogView
            } else if let turn = traceStore.selectedTurn {
                switch traceStore.activeTab {
                case .waterfall:
                    waterfallView(for: turn)
                case .modelInput:
                    modelInputView(for: turn)
                case .modelOutput:
                    modelOutputView(for: turn)
                case .eventLog:
                    eventLogView
                }
            } else {
                VStack {
                    Spacer()
                    Text("从左侧选择一个轮次查看全链路耗时、工具调用、Stdout/Stderr、输入画面与原始返回。")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
    }

    // MARK: - Tab 1: Latency Waterfall + Context & Step Details

    private func waterfallView(for turn: TurnTrace) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header Summary Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Turn #\(turn.turnNumber) · \(turn.provider) · \(turn.model)")
                            .font(.headline)
                        Spacer()
                        Text(String(format: "端到端：%.1f ms (%.2f s)", turn.totalWallMs, turn.totalWallMs / 1000.0))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                    }
                    HStack(spacing: 6) {
                        chip("effort: \(turn.effort)", tint: turn.effort == "none" ? .gray : .purple)
                        chip(turn.protocolMode, tint: turn.protocolMode == "Native Tools" ? .teal : .orange)
                        chip("记忆 \(turn.historyTurnCount) 轮" + (turn.historyHasThumbnail ? "·含图" : ""), tint: .blue)
                        if turn.toolSchemaCount > 0 {
                            chip("\(turn.toolSchemaCount) 工具", tint: .cyan)
                        }
                        if let fr = turn.finishReason {
                            chip("finish: \(fr)", tint: fr == "length" ? .red : .green)
                        }
                        if turn.retryCount > 0 {
                            chip("重试×\(turn.retryCount) \(turn.retryReason ?? "")", tint: .red)
                        }
                        if let u = turn.usage {
                            let hit = u.cacheHitRatio.map { String(format: " (%.0f%%)", $0 * 100) } ?? ""
                            chip("Tokens 入\(u.promptTokens) 缓存\(u.cacheHitTokens)\(hit) 出\(u.completionTokens)", tint: .indigo)
                        }
                    }
                    Text("用户目标：\(turn.userText.isEmpty ? "(空)" : turn.userText)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("状态：\(turn.outcome.label)  ·  触发：\(turn.trigger)  ·  当前画面：\(turn.currentFrameInfo)")
                        .font(.caption)
                        .foregroundStyle(colorForOutcome(turn.outcome))
                }
                .padding(12)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))

                // Visual Proportional Bar
                proportionalBar(for: turn)

                // Stage-by-Stage Millisecond Table
                VStack(alignment: .leading, spacing: 8) {
                    Text("分阶段耗时明细")
                        .font(.subheadline.weight(.semibold))

                    if let sd = turn.speechDurationMs {
                        stageRow("0. 用户开口说话时长 (Onset → Silence Endpoint)", ms: sd, total: nil, color: .gray, note: "说话过程本身")
                    }
                    if let ep = turn.endpointToFinalMs {
                        stageRow("1. 语音静音端点 → 最终转写收敛", ms: ep, total: turn.totalWallMs + ep, color: .orange, note: "本机流式听写收尾")
                    }
                    stageRow("2. 主屏最新帧抓取与 JPEG 编码", ms: turn.frameCaptureEncodeMs, total: turn.totalWallMs, color: .blue, note: turn.currentFrameInfo)
                    stageRow("3. AX 树 + OCR 感知快照", ms: turn.axSnapshotMs, total: turn.totalWallMs, color: .purple, note: "\(turn.axElementCount) 项" + (turn.axPrewarmed ? " (命中预采样)" : ""))
                    stageRow("4. Prompt 与上下文组装", ms: turn.promptBuildMs, total: turn.totalWallMs, color: .cyan, note: "\(turn.turnPrompt.count) 字符 (增量=\(turn.isIncremental ? "是" : "否"))")
                    stageRow("5. 模型首字等待 TTFT", ms: turn.ttftMs ?? 0, total: turn.totalWallMs, color: .red, note: turn.ttftMs == nil ? "等待中…" : "上传 + 排队 + Reasoning")
                    stageRow("6. 模型流式 Token / Tool 生成", ms: turn.streamGenerationMs ?? 0, total: turn.totalWallMs, color: .pink, note: "\(turn.deltaChunkCount) 分片 · \(turn.rawStreamingOutput.count) 字符")
                    stageRow("7. 协议解析与参数校验", ms: turn.parseMs ?? 0, total: turn.totalWallMs, color: .teal, note: turn.protocolMode)
                    stageRow("8. 本地动作 / 工具执行总计", ms: turn.actuationTotalMs, total: turn.totalWallMs, color: .green, note: "\(turn.stepTraces.count) 步已执行")
                    if turn.postActionWaitMs > 0 {
                        stageRow("9. 动作后主屏新帧确认等待", ms: turn.postActionWaitMs, total: turn.totalWallMs, color: .mint, note: "等待目标应用渲染")
                    }
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))

                // Context Causality Snapshot
                if (turn.lastActionOutcomeSnapshot?.isEmpty == false) || !turn.forbiddenDeadSnapshot.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("本轮决策上下文因果摘要")
                            .font(.subheadline.weight(.semibold))
                        if let outcome = turn.lastActionOutcomeSnapshot, !outcome.isEmpty {
                            Text("上轮结果：\(outcome)")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        if !turn.forbiddenDeadSnapshot.isEmpty {
                            Text("已封锁死动作：\(turn.forbiddenDeadSnapshot.joined(separator: " | "))")
                                .font(.caption.monospaced())
                                .foregroundStyle(.orange)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                }

                // Per-Step Execution Breakdown (Full Output + stdout/stderr!)
                if !turn.stepTraces.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本轮执行动作与工具反馈明细")
                            .font(.subheadline.weight(.semibold))
                        ForEach(turn.stepTraces) { step in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text("Step \(step.index)")
                                        .font(.caption.monospacedDigit().weight(.bold))
                                    Text(step.summary)
                                        .font(.callout.weight(.medium))
                                        .textSelection(.enabled)
                                    chip(step.safetyDecision, tint: step.safetyDecision == "拒绝" ? .red : (step.safetyDecision == "已确认放行" ? .orange : .teal))
                                    if let code = step.exitCode {
                                        chip("exit \(code)", tint: code == 0 ? .green : .red)
                                    }
                                    Spacer()
                                    if let d = step.durationMs {
                                        Text(String(format: "%.1f ms", d))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if let reason = step.safetyReason, !reason.isEmpty {
                                    Text("安全说明：\(reason)")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                if step.stdoutText != nil || step.stderrText != nil {
                                    if let out = step.stdoutText, !out.isEmpty {
                                        codeBlockSection(title: "stdout", content: out, maxHeight: 160)
                                    }
                                    if let err = step.stderrText, !err.isEmpty {
                                        codeBlockSection(title: "stderr", content: err, maxHeight: 180)
                                    }
                                } else {
                                    Text(step.result)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(8)
                            .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(14)
        }
    }

    private func proportionalBar(for turn: TurnTrace) -> some View {
        let perception = max(0.1, turn.frameCaptureEncodeMs + turn.axSnapshotMs + turn.promptBuildMs)
        let ttft = max(0, turn.ttftMs ?? 0)
        let stream = max(0, turn.streamGenerationMs ?? 0)
        let act = max(0, turn.actuationTotalMs + turn.postActionWaitMs)
        let sum = max(1.0, perception + ttft + stream + act)

        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Rectangle().fill(.blue)
                        .frame(width: max(4, geo.size.width * perception / sum))
                    if ttft > 0 {
                        Rectangle().fill(.red.opacity(0.85))
                            .frame(width: max(4, geo.size.width * ttft / sum))
                    }
                    if stream > 0 {
                        Rectangle().fill(.pink.opacity(0.85))
                            .frame(width: max(4, geo.size.width * stream / sum))
                    }
                    if act > 0 {
                        Rectangle().fill(.green.opacity(0.85))
                            .frame(width: max(4, geo.size.width * act / sum))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .frame(height: 16)

            HStack(spacing: 16) {
                legendDot("本地感知/组装", .blue, ms: perception, sum: sum)
                legendDot("模型首字 TTFT", .red, ms: ttft, sum: sum)
                legendDot("流式 Token/Tool", .pink, ms: stream, sum: sum)
                legendDot("本地执行与核验", .green, ms: act, sum: sum)
            }
        }
    }

    private func legendDot(_ label: String, _ color: Color, ms: Double, sum: Double) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(String(format: "%@ %.0fms (%.0f%%)", label, ms, ms / sum * 100))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func stageRow(_ title: String, ms: Double, total: Double?, color: Color, note: String) -> some View {
        HStack {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
                .font(.callout)
            Spacer()
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(String(format: "%7.1f ms", ms))
                .font(.callout.monospacedDigit().weight(.semibold))
                .frame(width: 92, alignment: .trailing)
            if let total, total > 0 {
                Text(String(format: "%4.0f%%", min(100, ms / total * 100)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }

    // MARK: - Tab 2: Exact Model Input (Images + Turn Prompt + System Prompt)

    private func modelInputView(for turn: TurnTrace) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    chip("协议: \(turn.protocolMode)", tint: .teal)
                    chip("工具数: \(turn.toolSchemaCount)", tint: .cyan)
                    chip("历史记忆: \(turn.historyTurnCount) 轮" + (turn.historyHasThumbnail ? " (含上一轮缩略图)" : ""), tint: .blue)
                    if let u = turn.usage {
                        chip("Prompt Tokens: \(u.promptTokens) / Cache Hit: \(u.cacheHitTokens)", tint: .indigo)
                    }
                }

                HStack(alignment: .top, spacing: 16) {
                    if let curData = turn.currentFrameJPEG, let nsImg = NSImage(data: curData) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("发送的当前主屏画面 (\(turn.currentFrameInfo))")
                                .font(.caption.weight(.semibold))
                            Image(nsImage: nsImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxHeight: 220)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.3)))
                        }
                    } else {
                        Text("本轮未附带画面")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let refData = turn.referenceFrameJPEG, let refImg = NSImage(data: refData) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("发送的参考对比帧 (\(turn.referenceFrameInfo ?? ""))")
                                .font(.caption.weight(.semibold))
                            Image(nsImage: refImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxHeight: 220)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.3)))
                        }
                    }
                }

                codeBlockSection(
                    title: "Turn Prompt（共 \(turn.turnPrompt.count) 字符）",
                    content: turn.turnPrompt
                )

                codeBlockSection(
                    title: "System Instruction（共 \(turn.systemInstruction.count) 字符）",
                    content: turn.systemInstruction
                )

                codeBlockSection(
                    title: "Output JSON Schema（共 \(turn.jsonSchema.count) 字符）",
                    content: turn.jsonSchema
                )
            }
            .padding(14)
        }
    }

    // MARK: - Tab 3: Exact Model Output (Tool Calls + Reasoning + Retry Diff + Raw)

    private func modelOutputView(for turn: TurnTrace) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !turn.toolCalls.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("结构化工具调用 (\(turn.toolCalls.count))")
                            .font(.subheadline.weight(.semibold))
                        ForEach(turn.toolCalls) { tc in
                            codeBlockSection(
                                title: "\(tc.name)  ·  id=\(tc.id)",
                                content: tc.prettyArguments,
                                maxHeight: 260
                            )
                        }
                    }
                }

                if !turn.parsedPlanText.isEmpty {
                    codeBlockSection(
                        title: "解析后的动作计划 (Parsed AgentTurnPlan)",
                        content: turn.parsedPlanText
                    )
                }

                if !turn.reasoningOutput.isEmpty {
                    codeBlockSection(
                        title: "模型思考链 (Reasoning Content · \(turn.reasoningOutput.count) 字符)",
                        content: turn.reasoningOutput,
                        maxHeight: 220
                    )
                }

                if let firstRaw = turn.firstAttemptRawOutput, !firstRaw.isEmpty {
                    codeBlockSection(
                        title: "重试前被拒绝的首轮输出 (\(turn.retryReason ?? "format retry"))",
                        content: firstRaw,
                        maxHeight: 180
                    )
                }

                codeBlockSection(
                    title: "原始流式返回 / 历史摘要 (Raw Output · \(turn.deltaChunkCount) chunks · \(turn.rawStreamingOutput.count) 字符)",
                    content: turn.rawStreamingOutput.isEmpty ? "(等待模型输出中…)" : turn.rawStreamingOutput
                )
            }
            .padding(14)
        }
    }

    // MARK: - Tab 4: Chronological Event Log (Filterable + Searchable)

    private var filteredEvents: [DebugEventEntry] {
        let query = traceStore.eventSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return traceStore.events.reversed().filter { ev in
            let matchesCategory: Bool
            switch traceStore.eventCategoryFilter {
            case "ALL": matchesCategory = true
            case "MODEL": matchesCategory = ev.category.hasPrefix("MODEL") || ev.category.hasPrefix("TURN")
            case "RETRY": matchesCategory = ev.category.contains("RETRY") || ev.category.contains("FALLBACK")
            case "GUARD": matchesCategory = ev.category.contains("GUARD") || ev.category.contains("SAFETY") || ev.category.contains("LOOP")
            default: matchesCategory = ev.category.localizedCaseInsensitiveContains(traceStore.eventCategoryFilter)
            }
            guard matchesCategory else { return false }
            if query.isEmpty { return true }
            return ev.category.lowercased().contains(query) || ev.detail.lowercased().contains(query)
        }
    }

    private var eventLogView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("搜索事件分类或内容…", text: $traceStore.eventSearchText)
                    .textFieldStyle(.roundedBorder)
                ForEach(["ALL", "MODEL", "ACTUATOR", "GUARD", "RETRY", "ERROR"], id: \.self) { cat in
                    Button(cat) {
                        traceStore.eventCategoryFilter = cat
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(traceStore.eventCategoryFilter == cat ? .accentColor : .gray.opacity(0.35))
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            List(filteredEvents) { ev in
                HStack(alignment: .top, spacing: 10) {
                    Text(String(format: "+%8.1f ms", ev.relativeMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 95, alignment: .trailing)
                    Text(ev.category)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(colorForCategory(ev.category))
                        .frame(width: 112, alignment: .leading)
                    Text(ev.detail)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func codeBlockSection(title: String, content: String, maxHeight: CGFloat? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("复制") {
                    copyToPasteboard(content, toast: "已复制")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            let textView = Text(content)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            Group {
                if let maxHeight {
                    ScrollView {
                        textView
                    }
                    .frame(maxHeight: maxHeight)
                } else {
                    textView
                }
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.25)))
        }
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
            .lineLimit(1)
    }

    private func formatCompact(_ n: Int) -> String {
        if n >= 1000 {
            return String(format: "%.1fk", Double(n) / 1000.0)
        }
        return "\(n)"
    }

    private func copyToPasteboard(_ text: String, toast: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        traceStore.copiedBanner = toast
        let store = traceStore
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if store.copiedBanner == toast {
                store.copiedBanner = nil
            }
        }
    }

    private func colorForOutcome(_ outcome: TurnOutcome) -> Color {
        switch outcome {
        case .running: return .blue
        case .completed: return .green
        case .awaitingConfirmation: return .orange
        case .interrupted: return .yellow
        case .failed: return .red
        }
    }

    private func colorForCategory(_ category: String) -> Color {
        if category.contains("ERROR") || category.contains("DENY") { return .red }
        if category.contains("LOOP") || category.contains("GUARD") || category.contains("RETRY") { return .orange }
        if category.contains("MODEL") { return .blue }
        if category.contains("ACTUATOR") { return .green }
        return .primary
    }
}
