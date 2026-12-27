import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import SlimSkydiveCore

/// Main-Screen Co-Pilot Actuator (Decision #1 + Decision #2 Scheme A):
/// - Drives pointer, clicks, hovers, drags, smooth pixel scrolling, Unicode typing, hotkeys, and app/URL opening.
/// - Every coordinate is strictly clamped inside `CGMainDisplayID()`.
/// - Every synthetic `CGEvent` carries `SkydiveSyntheticEventTag` so `InputArbiter` never self-triggers.
/// - Opening/activating an app (`openApp`) relocates ONLY that app's active window onto the Primary Display if it opened on a secondary screen.
actor DesktopActuator {
    private let axInspector: AXInspector
    private let showPointerCallback: @MainActor @Sendable (CGPoint, CaptureGeometry, Bool) -> Void
    private let defocusHUDCallback: @MainActor @Sendable () -> Void
    private let notifySyntheticPointer: @Sendable (CGPoint) -> Void
    private var activeClipboardRestoreTask: Task<Void, Never>?
    private var savedTaskInputSourceID: String?

    init(
        axInspector: AXInspector,
        showPointer: @escaping @MainActor @Sendable (CGPoint, CaptureGeometry, Bool) -> Void,
        defocusHUD: @escaping @MainActor @Sendable () -> Void = {},
        notifySyntheticPointer: @escaping @Sendable (CGPoint) -> Void = { _ in }
    ) {
        self.axInspector = axInspector
        self.showPointerCallback = showPointer
        self.defocusHUDCallback = defocusHUD
        self.notifySyntheticPointer = notifySyntheticPointer
    }

    /// Zero-side-effect SSE First-Step `Pointer Pre-Glide` for COMMITTED turns only:
    /// Strictly gated by `ticket` & `gate.isValid(ticket)` so revoked/interrupted turns never move the physical cursor.
    func preGlidePointer(
        for step: AgentStep,
        ticket: ActionGate.Ticket,
        gate: ActionGate,
        geometry: CaptureGeometry,
        uiContext: UIContextSnapshot?
    ) async -> NormalizedPoint? {
        guard AXIsProcessTrusted(), CGMainDisplayID() == geometry.displayID, gate.isValid(ticket) else { return nil }
        let target: CGPoint
        switch step {
        case .click(let ref, let x, let y, _, _, _),
            .move(let ref, let x, let y),
            .scroll(let ref, let x, let y, _, _),
            .type(_, let ref, let x, let y, _, _):
            guard ref != nil || (x != nil && y != nil) else { return nil }
            guard let resolved = try? await resolvePoint(ref: ref, x: x, y: y, geometry: geometry, uiContext: uiContext) else {
                return nil
            }
            target = resolved
        case .drag(let fromX, let fromY, _, _):
            target = geometry.toQuartz(NormalizedPoint(x: fromX, y: fromY))
        default:
            return nil
        }

        let clampedDest = clampToPrimary(target, geometry: geometry)
        let start = currentMouseQuartzLocation(in: geometry)
        let dist = hypot(clampedDest.x - start.x, clampedDest.y - start.y)
        guard dist > 4.0 else { return geometry.toNormalized(clampedDest) }

        let steps = min(6, max(1, Int(dist / 110.0)))
        let src = makeTaggedEventSource()
        let cb = showPointerCallback
        for i in 1...steps {
            if Task.isCancelled || !gate.isValid(ticket) { return nil }
            let t = CGFloat(i) / CGFloat(steps)
            let eased = 1.0 - pow(1.0 - t, 2.0)
            let pt = clampToPrimary(
                CGPoint(
                    x: start.x + (clampedDest.x - start.x) * eased,
                    y: start.y + (clampedDest.y - start.y) * eased
                ),
                geometry: geometry
            )
            if let moveEvent = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
                notifySyntheticPointer(pt)
                stampAndPost(moveEvent)
            }
            if i == steps {
                await MainActor.run { cb(pt, geometry, false) }
            }
            if steps > 1 {
                try? await Task.sleep(for: .milliseconds(6))
            }
        }
        return geometry.toNormalized(clampedDest)
    }

    /// Dynamic pre-flight check for coordinate-based actions (`click` / `type` without `#ref`)
    /// combining live spatial AX hit-testing with `UIContextSnapshot` (including Vision OCR `[text]` labels).
    func dynamicSafetyRecheck(
        for step: AgentStep,
        geometry: CaptureGeometry,
        uiContext: UIContextSnapshot? = nil,
        mode: ExecutionMode,
        priorFocusedRef: String? = nil
    ) async -> SafetyPolicy.Decision {
        if mode == .guideOnly {
            return .deny(reason: "当前为「仅视觉引导」模式，不执行实际键鼠操作。")
        }
        switch step {
        case .click(let ref, let x, let y, _, _, _) where ref == nil && x != nil && y != nil:
            let pt = geometry.toQuartz(NormalizedPoint(x: x!, y: y!))
            if let hit = axInspector.inspectHit(at: pt) {
                if hit.secure {
                    return .confirm(reason: "目标位置是密码安全输入框")
                }
                if !hit.label.isEmpty {
                    let normPt = geometry.toNormalized(pt) ?? NormalizedPoint(x: x!, y: y!)
                    let syntheticEl = UIElementSnapshot(
                        ref: "hit",
                        role: hit.role,
                        label: hit.label,
                        box: NormalizedRect(x: normPt.x, y: normPt.y, width: 20, height: 20),
                        secure: hit.secure,
                        pressable: true
                    )
                    let mergedElements = [syntheticEl] + (uiContext?.elements ?? [])
                    let syntheticCtx = UIContextSnapshot(
                        observationID: uiContext?.observationID ?? 0,
                        frontmostApp: uiContext?.frontmostApp ?? "",
                        pid: uiContext?.pid ?? 0,
                        elements: mergedElements
                    )
                    let checkStep = AgentStep.click(ref: "hit", x: x, y: y, button: .left, count: 1, modifiers: [])
                    return SafetyPolicy.evaluate(step: checkStep, context: syntheticCtx, mode: mode, priorFocusedRef: priorFocusedRef)
                }
            }
        case .type(let text, let ref, let x, let y, let clearFirst, let submit) where ref == nil && x != nil && y != nil:
            let pt = geometry.toQuartz(NormalizedPoint(x: x!, y: y!))
            if let hit = axInspector.inspectHit(at: pt) {
                if hit.secure {
                    return .deny(reason: "目标位置是密码安全输入框，助手不会代填密码。")
                }
                if !hit.label.isEmpty {
                    let normPt = geometry.toNormalized(pt) ?? NormalizedPoint(x: x!, y: y!)
                    let syntheticEl = UIElementSnapshot(
                        ref: "hit",
                        role: hit.role,
                        label: hit.label,
                        box: NormalizedRect(x: normPt.x, y: normPt.y, width: 20, height: 20),
                        secure: hit.secure,
                        editable: true
                    )
                    let mergedElements = [syntheticEl] + (uiContext?.elements ?? [])
                    let syntheticCtx = UIContextSnapshot(
                        observationID: uiContext?.observationID ?? 0,
                        frontmostApp: uiContext?.frontmostApp ?? "",
                        pid: uiContext?.pid ?? 0,
                        elements: mergedElements
                    )
                    let checkStep = AgentStep.type(text: text, ref: "hit", x: x, y: y, clearFirst: clearFirst, submit: submit)
                    return SafetyPolicy.evaluate(step: checkStep, context: syntheticCtx, mode: mode, priorFocusedRef: priorFocusedRef)
                }
            }
        default:
            break
        }
        return .allow
    }

    func execute(
        _ step: AgentStep,
        ticket: ActionGate.Ticket,
        gate: ActionGate,
        geometry: CaptureGeometry,
        uiContext: UIContextSnapshot?,
        desiredFullScreen: Bool? = nil,
        previouslyClickedRefInBatch: String? = nil,
        previousStepTriggeredUI: Bool = false,
        followedByTypeInBatch: Bool = false
    ) async throws -> (receipt: String, actuatedPoint: NormalizedPoint?) {
        guard await gate.awaitReady(ticket) else {
            throw CancellationError()
        }
        guard CGMainDisplayID() == geometry.displayID else {
            throw SlimSkydiveError("主显示器配置已变化，已中止当前操作。")
        }

        switch step {
        case .wait(let ms):
            let slices = max(1, ms / 60)
            for _ in 0..<slices {
                guard await gate.awaitReady(ticket) else { throw CancellationError() }
                try await Task.sleep(for: .milliseconds(60))
            }
            return ("等待 \(ms)ms 完成", nil)

        case .zoom(let r):
            return ("局部高清放大定位 (\(r.x),\(r.y) \(r.width)×\(r.height)) 已就绪", nil)

        case .observe(_, _, let minObs, _, _):
            let slices = max(1, min(minObs, 3000) / 60)
            for _ in 0..<slices {
                guard await gate.awaitReady(ticket) else { throw CancellationError() }
                try await Task.sleep(for: .milliseconds(60))
            }
            return ("持续观测完成", nil)

        case .openApp(let name):
            let res = try await performOpenApp(name: name, ticket: ticket, gate: gate, geometry: geometry)
            return (res, nil)

        case .openURL(let rawURL):
            let res = try await performOpenURL(rawURL: rawURL, ticket: ticket, gate: gate, geometry: geometry)
            return (res, nil)

        case .readFile, .writeFile, .editFile, .runCommand:
            throw SlimSkydiveError("本地工作区工具应由 SessionController 调度执行。")

        case .move(let ref, let x, let y):
            try requireAccessibility()
            let target = try await resolvePoint(
                ref: ref, x: x, y: y,
                geometry: geometry, uiContext: uiContext
            )
            try await smoothGlidePointer(to: target, geometry: geometry, ticket: ticket, gate: gate)
            Stage.record(.stepExecuted)
            return ("已移动指针至 (\(Int(target.x)), \(Int(target.y)))", geometry.toNormalized(target))

        case .click(let ref, let x, let y, let button, let count, let modifiers):
            try requireAccessibility()
            await beginTaskASCIIGuard()
            // Fast-path skip when a `[click(#ref), type(...)]` micro-batch re-clicks an ALREADY focused editable input in the frontmost app!
            if followedByTypeInBatch,
                let ref,
                button == .left,
                count == 1,
                modifiers.isEmpty,
                let el = uiContext?.element(forRef: ref),
                el.editable && !el.secure
            {
                let frontPID = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
                let liveFocus = axInspector.inspectLiveFocus(
                    targetRef: ref,
                    observationID: uiContext?.observationID,
                    geometry: geometry
                )
                if liveFocus.matchesTargetHandle && liveFocus.hasEditableFocus && !liveFocus.isSecureFocus && frontPID == liveFocus.pid {
                    let pt = geometry.toQuartz(el.activationPoint)
                    let cb = showPointerCallback
                    await MainActor.run { cb(pt, geometry, false) }
                    Stage.record(.stepExecuted)
                    return ("\(step.summary) 已聚焦就绪", el.activationPoint)
                }
            }

            // Resolve exact live zero-offset AX control center (or Vision #ID center / 0..1000 fallback coordinate)
            let target = try await resolvePoint(
                ref: ref, x: x, y: y,
                geometry: geometry, uiContext: uiContext
            )
            await activateExternalAppAtPointIfNeeded(target, geometry: geometry)
            try await smoothGlidePointer(to: target, geometry: geometry, ticket: ticket, gate: gate)
            guard gate.admitStep(ticket, condition: !Task.isCancelled) else {
                throw CancellationError()
            }
            let cb = showPointerCallback
            await MainActor.run { cb(target, geometry, true) }

            // For open macOS `NSMenu` / `<select>` popup `menuitem` items:
            // macOS modal `NSMenu` tracking requires live `mouseMoved` hover events + ~70ms settle so the menu
            // updates `highlightedItem` before `leftMouseDown` arrives (and Chromium `<select>` popups ignore
            // `AXPress` while tracking). Nudge pointer across the item, let `NSMenu` highlight it, then click!
            let isMenuItemRef = ref.flatMap { uiContext?.element(forRef: $0)?.role == "menuitem" } ?? false
            let targetNorm = geometry.toNormalized(target)
            let hitsOpenMenuItem = isMenuItemRef || (targetNorm.map { norm in
                uiContext?.elements.contains(where: { el in
                    guard el.role == "menuitem" else { return false }
                    let b = el.box
                    return norm.x >= b.x - 4 && norm.x <= b.x + b.width + 4 && norm.y >= b.y - 4 && norm.y <= b.y + b.height + 4
                }) ?? false
            } ?? false)
            if hitsOpenMenuItem && button == .left && count == 1 && modifiers.isEmpty {
                let src = makeTaggedEventSource()
                for dy: CGFloat in [-4.0, -2.0, 0.0] {
                    let p = clampToPrimary(CGPoint(x: target.x, y: target.y + dy), geometry: geometry)
                    if let mv = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left) {
                        notifySyntheticPointer(p)
                        stampAndPost(mv)
                    }
                    try await Task.sleep(for: .milliseconds(16))
                }
                // Let AppKit's modal NSMenu tracking loop settle hover highlight before mouseDown
                try await Task.sleep(for: .milliseconds(140))
                try postClick(at: target, button: button, count: count, modifiers: modifiers, holdUs: 36_000)
                ObservationHandleStore.invalidateWindowListCache()
                Stage.record(.stepExecuted)
                // Let NSMenu dismiss cleanly before the next AX/screen observation so menuitem refs don't go stale
                try await Task.sleep(for: .milliseconds(95))
                return ("\(step.summary) 已精准选择", geometry.toNormalized(target))
            }

            let isRichAX = (uiContext?.axCoverage ?? .rich) == .rich
            try await settleCustomCanvasHoverIfNeeded(at: target, uiContext: uiContext, geometry: geometry)
            try postClick(at: target, button: button, count: count, modifiers: modifiers, holdUs: isRichAX ? 18_000 : 28_000)
            Stage.record(.stepExecuted)
            try await Task.sleep(for: .milliseconds(isRichAX ? 14 : 28))
            return ("\(step.summary) 已执行", geometry.toNormalized(target))

        case .drag(let fromX, let fromY, let toX, let toY):
            try requireAccessibility()
            let startPt = geometry.toQuartz(NormalizedPoint(x: fromX, y: fromY))
            let endPt = geometry.toQuartz(NormalizedPoint(x: toX, y: toY))
            await activateExternalAppAtPointIfNeeded(startPt, geometry: geometry)
            try await smoothGlidePointer(to: startPt, geometry: geometry, ticket: ticket, gate: gate)
            guard gate.admitStep(ticket, condition: !Task.isCancelled) else {
                throw CancellationError()
            }
            try await performDrag(from: startPt, to: endPt, geometry: geometry, ticket: ticket, gate: gate)
            Stage.record(.stepExecuted)
            return ("已完成拖拽", geometry.toNormalized(endPt))

        case .scroll(let ref, let x, let y, let deltaX, let deltaY):
            try requireAccessibility()
            let target: CGPoint
            if ref != nil || (x != nil && y != nil) {
                target = try await resolvePoint(
                    ref: ref, x: x, y: y,
                    geometry: geometry, uiContext: uiContext
                )
            } else {
                target = CGPoint(x: geometry.quartzWorkArea.midX, y: geometry.quartzWorkArea.midY)
            }
            await activateExternalAppAtPointIfNeeded(target, geometry: geometry)
            try await smoothGlidePointer(to: target, geometry: geometry, ticket: ticket, gate: gate)
            guard gate.admitStep(ticket, condition: !Task.isCancelled) else {
                throw CancellationError()
            }
            try await performSmoothScroll(at: target, deltaX: deltaX, deltaY: deltaY, ticket: ticket, gate: gate)
            Stage.record(.stepExecuted)
            return ("\(step.summary) 已执行", geometry.toNormalized(target))

        case .type(let text, let ref, let x, let y, let clearFirst, let submit):
            try requireAccessibility()
            await beginTaskASCIIGuard()
            var typedTargetNorm: NormalizedPoint?
            let obsID = uiContext?.observationID

            // Event-driven focus settle when the preceding step in the same micro-batch spawned a dynamic inline input
            // (AX-rich apps poll AX focus; non-AX GPU/canvas command palettes settle briefly so keystrokes land cleanly):
            if (ref == nil && x == nil && y == nil) && previousStepTriggeredUI {
                if (uiContext?.axCoverage ?? .rich) == .rich {
                    _ = await axInspector.awaitEditableFocusSettle(geometry: geometry, maxWaitMs: 160)
                } else {
                    try await Task.sleep(for: .milliseconds(75))
                }
            }

            // Single consolidated IPC read for live focus state before deciding whether to click
            var effectiveRef = ref
            var normalizedRef = effectiveRef.map(UIElementSnapshot.normalizeRef)
            var liveFocus = axInspector.inspectLiveFocus(
                targetRef: normalizedRef,
                observationID: obsID,
                geometry: geometry
            )
            // Defense-in-depth for click-activated inputs (`_preventAutoFocus` custom search bars where `invoke_menu` opens a popup
            // without spawning an AppKit field editor): when `type` omits `ref`/`x`/`y`, live keyboard focus is NOT editable,
            // and the active window exposes a unique single-line `{editable}` text input, click that input's live center first!
            if effectiveRef == nil && x == nil && y == nil && !liveFocus.hasEditableFocus && uiContext?.focusedRef == nil {
                let singleLineEditables = (uiContext?.elements ?? []).filter {
                    $0.editable && !$0.secure && $0.enabled && $0.role != "textarea" && $0.box.height <= 85
                }
                if singleLineEditables.count == 1 {
                    effectiveRef = singleLineEditables[0].ref
                    normalizedRef = UIElementSnapshot.normalizeRef(singleLineEditables[0].ref)
                }
            }
            let refSnapshot = normalizedRef.flatMap { uiContext?.element(forRef: $0) }

            let frontPID = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
            let targetAlreadyFocusedInFrontApp = liveFocus.matchesTargetHandle
                && liveFocus.hasEditableFocus
                && !liveFocus.isSecureFocus
                && (frontPID == liveFocus.pid)
            let sameAsJustClickedRef = (normalizedRef != nil && normalizedRef == previouslyClickedRefInBatch)
            let skipNonEditableClickBecauseEditorOpen = (refSnapshot?.editable == false && liveFocus.hasEditableFocus)

            if (effectiveRef != nil || (x != nil && y != nil))
                && !sameAsJustClickedRef
                && !targetAlreadyFocusedInFrontApp
                && !skipNonEditableClickBecauseEditorOpen
            {
                let target = try await resolvePoint(
                    ref: effectiveRef, x: x, y: y,
                    geometry: geometry, uiContext: uiContext
                )
                typedTargetNorm = geometry.toNormalized(target)
                await activateExternalAppAtPointIfNeeded(target, geometry: geometry)
                try await smoothGlidePointer(to: target, geometry: geometry, ticket: ticket, gate: gate)
                guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }
                if let normalizedRef {
                    _ = axInspector.focusEditableElementIfSupported(
                        forRef: normalizedRef,
                        observationID: obsID,
                        geometry: geometry
                    )
                }
                let cb = showPointerCallback
                await MainActor.run { cb(target, geometry, true) }
                let isRichAX = (uiContext?.axCoverage ?? .rich) == .rich
                try await settleCustomCanvasHoverIfNeeded(at: target, uiContext: uiContext, geometry: geometry)
                try postClick(at: target, button: .left, count: 1, modifiers: [], holdUs: isRichAX ? 18_000 : 28_000)
                // Event-driven focus settle (`0–12ms` on responsive UIs instead of a hardcoded 75ms blind sleep!)
                if isRichAX {
                    _ = await axInspector.awaitEditableFocusSettle(geometry: geometry, maxWaitMs: 65)
                } else {
                    try await Task.sleep(for: .milliseconds(45))
                }
                liveFocus = axInspector.inspectLiveFocus(
                    targetRef: normalizedRef,
                    observationID: obsID,
                    geometry: geometry
                )
            } else {
                await ensureExternalTargetAppActiveIfNeeded(geometry: geometry)
            }
            // Re-verify we did not land inside a password field!
            if liveFocus.isSecureFocus {
                throw SlimSkydiveError("目标为密码安全输入框，已停止自动输入，请亲自输入密码。")
            }
            if !liveFocus.hasEditableFocus, let hit = axInspector.inspectHit(at: currentMouseQuartzLocation(in: geometry)), hit.secure {
                throw SlimSkydiveError("目标为密码安全输入框，已停止自动输入，请亲自输入密码。")
            }
            if let nonTextRole = liveFocus.nonEditableFocusedRole {
                throw SlimSkydiveError("当前焦点位于非文本控件 (\(nonTextRole)) 而非可编辑输入框，已拦截输入以防误操作文件或列表，请先激活文本输入框。")
            }
            guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }

            // Safe Single-Line `clearFirst` Guard:
            // Judge multi-line editors by 2D geometry (`height > 85`) or explicit newlines rather than raw HTML tag `textarea`
            // (Google/modern search bars render as single-line `<textarea rows="1">` with `height ≈ 36–56 <= 85`),
            // while still protecting real multi-line code/document editors from accidental `⌘A + Delete`!
            if clearFirst {
                let snapIsMultiLine = ((refSnapshot?.box.height ?? 0) > 85)
                    || (refSnapshot?.value?.contains("\n") == true)
                let liveIsMultiLine = (liveFocus.hasEditableFocus && liveFocus.editableBoxHeightNorm > 85)
                if !snapIsMultiLine && !liveIsMultiLine {
                    try postKey(key: "a", modifiers: [.command])
                    try await Task.sleep(for: .milliseconds(22))
                    try postKey(key: "delete", modifiers: [])
                    try await Task.sleep(for: .milliseconds(20))
                    // Menu-independent single-line clear fallback (`⌘→` + `⇧⌘←` + `Delete` via `NSStandardKeyBindingResponding`):
                    // Clears stale text reliably even in custom apps where `Edit > Select All (⌘A)` is disabled in `NSMenu`.
                    if axInspector.editableElementStillHasNonEmptyText(
                        forRef: normalizedRef,
                        observationID: obsID,
                        geometry: geometry
                    ) {
                        try postKey(key: "right", modifiers: [.command])
                        try await Task.sleep(for: .milliseconds(10))
                        try postKey(key: "left", modifiers: [.command, .shift])
                        try await Task.sleep(for: .milliseconds(14))
                        try postKey(key: "delete", modifiers: [])
                        try await Task.sleep(for: .milliseconds(16))
                    }
                }
            }

            if ref == nil && x == nil {
                try await ensureFrontmostAppOnPrimaryIfNeeded(ticket: ticket, gate: gate, geometry: geometry)
            }
            // 3-Tier Native Text Injection:
            // - Single-line `\t`-delimited field sequences (presentation/document tables & multi-field forms):
            //   inject each cell segment cleanly and emit real hardware `kVK_Tab` between segments so table cells advance deterministically!
            // - Single-line ASCII inside non-AX / GPU / canvas / modal toolkits (Blender, SDL, GLFW, games, remote desktops):
            //   real hardware `virtualKeyCode` keystrokes, because `GHOST_SystemCocoa` / raw event loops ignore `virtualKey: 0` Unicode-only events.
            // - Single-line text inside AX-editable native/web inputs (or non-ASCII Unicode): direct hardware UTF-16 Unicode events (`keyboardSetUnicodeString`),
            //   zero `NSPasteboard` touch, bypasses CJK Pinyin IME pre-edit, and never triggers `⌘V` file-paste!
            // - Multi-line code/blocks, spreadsheet TSV grids (`\n`), or long payloads (> 160 UTF-16 units): serialized transactional clipboard paste.
            if text.contains("\t") && !text.contains("\n") && !text.contains("\r") && text.utf16.count <= 600 {
                let segments = text.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                for (segIdx, seg) in segments.enumerated() {
                    guard await gate.awaitReady(ticket), gate.admitStep(ticket) else { throw CancellationError() }
                    if !seg.isEmpty {
                        let segHardwareASCII = (refSnapshot?.editable != true)
                            && !liveFocus.hasEditableFocus
                            && seg.allSatisfy { Self.asciiKeyStroke(for: $0) != nil }
                        if segHardwareASCII {
                            try await typeASCIIKeystrokesDirectly(seg, ticket: ticket, gate: gate)
                        } else {
                            try await typeUnicodeCharactersDirectly(seg, ticket: ticket, gate: gate)
                        }
                        try await Task.sleep(for: .milliseconds(18))
                    }
                    if segIdx < segments.count - 1 {
                        guard await gate.awaitReady(ticket), gate.admitStep(ticket) else { throw CancellationError() }
                        try postKey(key: "tab", modifiers: [])
                        try await Task.sleep(for: .milliseconds(36))
                    }
                }
            } else if !text.contains("\n") && !text.contains("\r") && text.utf16.count <= 160 {
                let useHardwareKeycodes = (refSnapshot?.editable != true)
                    && !liveFocus.hasEditableFocus
                    && !text.isEmpty
                    && text.allSatisfy { Self.asciiKeyStroke(for: $0) != nil }
                if useHardwareKeycodes {
                    try await typeASCIIKeystrokesDirectly(text, ticket: ticket, gate: gate)
                } else {
                    try await typeUnicodeCharactersDirectly(text, ticket: ticket, gate: gate)
                }
            } else {
                try await pasteTextPreservingClipboard(text, ticket: ticket, gate: gate)
            }

            if submit {
                guard await gate.awaitReady(ticket), gate.admitStep(ticket) else { throw CancellationError() }
                try await Task.sleep(for: .milliseconds(40))
                try postKey(key: "return", modifiers: [])
            }
            Stage.record(.stepExecuted)
            return ("\(step.summary) 已完成", typedTargetNorm)

        case .hotkey(let key, let modifiers):
            let modSet = Set(modifiers)
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if modSet == [.command] && cleanKey == "space" {
                throw SlimSkydiveError("已拦截 ⌘Space（多输入法环境下会切换输入法而非打开搜索），请改用 open_app 直接打开目标应用。")
            }
            try requireAccessibility()
            await ensureExternalTargetAppActiveIfNeeded(geometry: geometry)
            try await ensureFrontmostAppOnPrimaryIfNeeded(ticket: ticket, gate: gate, geometry: geometry)
            guard await gate.awaitReady(ticket), gate.admitStep(ticket, condition: !Task.isCancelled) else {
                throw CancellationError()
            }
            // OS-native directional/idempotent fullscreen transition (`⌃⌘F`): mutates WindowServer `AXFullScreen` attribute
            // toward `desiredFullScreen` so apps using `fn+F` (like Chrome) work deterministically and closed-loop retries never bounce back!
            if modSet == [.control, .command] && cleanKey == "f",
                let fsReceipt = axInspector.setPrimaryWindowFullScreen(desired: desiredFullScreen, geometry: geometry)
            {
                Stage.record(.stepExecuted)
                try await Task.sleep(for: .milliseconds(160))
                return (fsReceipt, nil)
            }
        // Modified OS command shortcuts (`⌘T`, `⌘S`, `⇧⌘P`) dispatch synchronously via Cocoa `performKeyEquivalent:`;
        // plain unmodified keys (`up`/`down`/`space` in 60fps `<canvas>` loops) hold >2 frames and settle appropriately.
        let needsASCIIGuard = (uiContext?.axCoverage != .rich)
        let postHotkeySettleMs = modifiers.isEmpty ? 32 : 12
        if needsASCIIGuard {
            await beginTaskASCIIGuard()
        }
        try postKey(key: key, modifiers: modifiers)
        ObservationHandleStore.invalidateWindowListCache()
        Stage.record(.stepExecuted)
        try await Task.sleep(for: .milliseconds(postHotkeySettleMs))
        return ("\(step.summary) 已触发", nil)

        case .invokeMenu(let path):
            try requireAccessibility()
            await ensureExternalTargetAppActiveIfNeeded(geometry: geometry)
            try await ensureFrontmostAppOnPrimaryIfNeeded(ticket: ticket, gate: gate, geometry: geometry)
            guard await gate.awaitReady(ticket), gate.admitStep(ticket, condition: !Task.isCancelled) else {
                throw CancellationError()
            }
            let receipt = try axInspector.invokeMenuCommand(path: path, geometry: geometry)
            ObservationHandleStore.invalidateWindowListCache()
            Stage.record(.stepExecuted)
            try await Task.sleep(for: .milliseconds(35))
            return (receipt, nil)
        }
    }

    // MARK: - App Launch & Secondary-Monitor Window Relocation (Decision #1)

    private func performOpenApp(
        name: String,
        ticket: ActionGate.Ticket,
        gate: ActionGate,
        geometry: CaptureGeometry
    ) async throws -> String {
        guard let appURL = Self.resolveInstalledApp(named: name) else {
            throw SlimSkydiveError("未在系统中找到本地应用「\(name)」（若这是网站、在线工具或网页小游戏，请改用 open_url 打开对应网址或搜索页）。")
        }
        return try await launch(appURL, opening: nil, ticket: ticket, gate: gate, geometry: geometry)
    }

    private func performOpenURL(
        rawURL: String,
        ticket: ActionGate.Ticket,
        gate: ActionGate,
        geometry: CaptureGeometry
    ) async throws -> String {
        guard let url = URL(string: rawURL), let browser = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            throw SlimSkydiveError("未找到可验证的链接处理应用。")
        }
        return try await launch(browser, opening: url, ticket: ticket, gate: gate, geometry: geometry)
    }

    private func launch(
        _ appURL: URL,
        opening url: URL?,
        ticket: ActionGate.Ticket,
        gate: ActionGate,
        geometry: CaptureGeometry
    ) async throws -> String {
        try requireAccessibility()
        guard await gate.awaitReady(ticket) else { throw CancellationError() }
        let defocus = defocusHUDCallback
        let bundleID = Bundle(url: appURL)?.bundleIdentifier
        try await MainActor.run {
            guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }
            defocus()
            if let bundleID { NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleID) }
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        guard PrimaryScreen.matches(geometry) else { throw PrimaryWindowFailure.displayChanged }
        guard gate.admitStep(ticket, condition: !Task.isCancelled) else { throw CancellationError() }
        var preCreatedNewWindow = false
        if url != nil,
            let existing = NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleURL?.resolvingSymlinksInPath() == appURL.resolvingSymlinksInPath()
            }),
            !axInspector.appHasOnScreenPrimaryWindow(pid: existing.processIdentifier, geometry: geometry)
        {
            let existingWS = PrimaryWorkspace(geometry: geometry, pid: existing.processIdentifier)
            preCreatedNewWindow = try await existingWS.prepareNewWindowIfOffPrimaryFullscreen(ticket: ticket, gate: gate)
        }
        Stage.record(.launchRequested)
        let app: NSRunningApplication
        if let url {
            app = try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config)
        } else {
            app = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        }
        axInspector.recordExternalFrontApp(pid: app.processIdentifier)
        guard await gate.awaitReady(ticket) else { throw CancellationError() }
        let workspace = PrimaryWorkspace(geometry: geometry, pid: app.processIdentifier)
        let outcome = try await workspace.placeAfterLaunch(ticket: ticket, gate: gate)
        guard gate.isValid(ticket), !Task.isCancelled else { throw CancellationError() }
        Stage.record(.stepExecuted)
        let displayName = app.localizedName ?? appURL.deletingPathExtension().lastPathComponent
        let action = url == nil ? "已激活「\(displayName)」" : "链接已交给「\(displayName)」"
        if preCreatedNewWindow || outcome == .createdNewOnPrimary {
            return action + "，已在主屏新建窗口（未打扰副屏全屏窗口）"
        }
        return action + (outcome == .movedToPrimary ? "，已将活动窗口移至主屏" : "，已确认活动窗口在主屏")
    }

    static func resolveInstalledApp(named query: String) -> URL? {
        InstalledAppCatalog.resolve(named: query)
    }

    // MARK: - Target Resolution & Tagged CGEvent Synthesis

    private func requireAccessibility() throws {
        guard AXIsProcessTrusted() else {
            throw SlimSkydiveError("尚未授予「辅助功能」权限，请在设置中开启后再执行桌面操作。")
        }
    }

    private func yieldAndActivate(_ targetApp: NSRunningApplication) async {
        guard targetApp.processIdentifier != getpid() else { return }
        let defocus = defocusHUDCallback
        await MainActor.run {
            defocus()
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                NSApp.yieldActivation(to: targetApp)
            }
            _ = targetApp.activate()
        }
    }

    /// Event-driven OS activation barrier: returns in `0ms` if `targetPID` is already frontmost,
    /// otherwise awaits `NSWorkspace.didActivateApplicationNotification` via native Swift Concurrency `notifications(named:)`
    /// up to `maxWaitMs` (zero blind fixed sleeps, automatic observer teardown on task group exit).
    private func awaitApplicationActivationEvent(targetPID: pid_t, maxWaitMs: Int) async {
        let alreadyFront = await MainActor.run {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID
        }
        if alreadyFront { return }

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await note in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didActivateApplicationNotification) {
                    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                        app.processIdentifier == targetPID
                    {
                        return
                    }
                }
            }
            group.addTask {
                if await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID }) {
                    return
                }
                try? await Task.sleep(for: .milliseconds(maxWaitMs))
            }
            _ = await group.next()
            group.cancelAll()
        }
    }

    private func waitUntilFrontmost(targetPID: pid_t, maxWaitMs: Int) async {
        await awaitApplicationActivationEvent(targetPID: targetPID, maxWaitMs: maxWaitMs)
    }

    /// Ensures the external window on the Primary Display at `quartzPoint` holds active focus.
    /// IMPORTANT: When `targetApp` is ALREADY frontmost (`frontPID == targetApp.processIdentifier`), do NOT call `AXRaise` / `AXMain`
    /// unconditionally—leaving intra-window HTML5 `<canvas>` / WebGL / inline editor focus 100% undisturbed!
    private func activateExternalAppAtPointIfNeeded(_ quartzPoint: CGPoint, geometry: CaptureGeometry) async {
        let defocus = defocusHUDCallback
        let frontPID = await MainActor.run {
            defocus()
            return NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
        if let targetApp = axInspector.resolveExternalApp(at: quartzPoint, geometry: geometry),
            targetApp.processIdentifier != getpid(),
            frontPID != targetApp.processIdentifier
        {
            let focusedViaWindow = axInspector.focusOnScreenPrimaryWindow(
                of: targetApp,
                at: quartzPoint,
                geometry: geometry
            )
            if !focusedViaWindow {
                await yieldAndActivate(targetApp)
            }
            await waitUntilFrontmost(targetPID: targetApp.processIdentifier, maxWaitMs: 65)
            let verifiedFront = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == targetApp.processIdentifier
            }
            if !verifiedFront {
                await yieldAndActivate(targetApp)
                await waitUntilFrontmost(targetPID: targetApp.processIdentifier, maxWaitMs: 65)
            }
        }
    }

    /// Hard Primary-Display-Only invariant for keyboard/menu dispatch:
    /// Never send keystrokes or menu actions to an app whose active window sits strictly off the Primary Display.
    /// Relocates (or spawns a movable new window from secondary fullscreen) onto the Primary Display first.
    private func ensureFrontmostAppOnPrimaryIfNeeded(
        ticket: ActionGate.Ticket,
        gate: ActionGate,
        geometry: CaptureGeometry
    ) async throws {
        guard let frontApp = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication }),
            frontApp.processIdentifier != getpid(),
            frontApp.bundleIdentifier != "com.apple.finder"
        else { return }
        if !axInspector.appHasOnScreenPrimaryWindow(pid: frontApp.processIdentifier, geometry: geometry) {
            let ws = PrimaryWorkspace(geometry: geometry, pid: frontApp.processIdentifier)
            _ = try await ws.placeAfterLaunch(ticket: ticket, gate: gate)
        }
    }

    private func ensureExternalTargetAppActiveIfNeeded(geometry: CaptureGeometry) async {
        let defocus = defocusHUDCallback
        let frontPID = await MainActor.run {
            defocus()
            return NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
        if let targetApp = axInspector.resolveTargetApp(geometry: geometry),
            targetApp.processIdentifier != getpid(),
            frontPID != targetApp.processIdentifier
        {
            let focusedViaWindow = axInspector.focusOnScreenPrimaryWindow(
                of: targetApp,
                at: nil,
                geometry: geometry
            )
            if !focusedViaWindow {
                await yieldAndActivate(targetApp)
            }
            await waitUntilFrontmost(targetPID: targetApp.processIdentifier, maxWaitMs: 75)
            let verifiedFront = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == targetApp.processIdentifier
            }
            if !verifiedFront {
                if let bundleURL = targetApp.bundleURL {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = true
                    _ = try? await NSWorkspace.shared.openApplication(at: bundleURL, configuration: cfg)
                } else {
                    await yieldAndActivate(targetApp)
                }
                await waitUntilFrontmost(targetPID: targetApp.processIdentifier, maxWaitMs: 90)
            }
        }
    }

    private func resolvePoint(
        ref: String?,
        x: Int?,
        y: Int?,
        geometry: CaptureGeometry,
        uiContext: UIContextSnapshot?
    ) async throws -> CGPoint {
        if let ref {
            if let resolved = axInspector.resolveCenter(
                forRef: ref,
                observationID: uiContext?.observationID,
                geometry: geometry
            ) {
                return clampToPrimary(resolved.point, geometry: geometry)
            }
            if let el = uiContext?.element(forRef: ref) {
                return clampToPrimary(geometry.toQuartz(el.activationPoint), geometry: geometry)
            }
        }
        if let x, let y {
            return geometry.toQuartz(NormalizedPoint(x: x, y: y))
        }
        throw SlimSkydiveError("目标控件 #\(ref ?? "?") 已不在主屏当前视图中，请重新观察后再操作。")
    }

    private func clampToPrimary(_ point: CGPoint, geometry: CaptureGeometry) -> CGPoint {
        let safe = geometry.quartzFrame.insetBy(dx: 1, dy: 1)
        return CGPoint(
            x: min(safe.maxX, max(safe.minX, point.x)),
            y: min(safe.maxY, max(safe.minY, point.y))
        )
    }

    private func currentMouseQuartzLocation(in geometry: CaptureGeometry) -> CGPoint {
        if let ev = CGEvent(source: nil) {
            return clampToPrimary(ev.location, geometry: geometry)
        }
        return CGPoint(x: geometry.quartzFrame.midX, y: geometry.quartzFrame.midY)
    }

    private func makeTaggedEventSource() -> CGEventSource? {
        let src = CGEventSource(stateID: .hidSystemState)
        src?.userData = SkydiveSyntheticEventTag
        return src
    }

    private func stampAndPost(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: SkydiveSyntheticEventTag)
        event.post(tap: .cghidEventTap)
    }

    private func smoothGlidePointer(
        to destination: CGPoint,
        geometry: CaptureGeometry,
        ticket: ActionGate.Ticket,
        gate: ActionGate
    ) async throws {
        let clampedDest = clampToPrimary(destination, geometry: geometry)
        let start = currentMouseQuartzLocation(in: geometry)
        let dist = hypot(clampedDest.x - start.x, clampedDest.y - start.y)
        let src = makeTaggedEventSource()
        let cb = showPointerCallback

        // Fast path: if SSE `Pointer Pre-Glide` already placed the cursor onto `clampedDest` (dist <= 4pt),
        // confirm position with 0ms sleep!
        if dist <= 4.0 {
            guard await gate.awaitReady(ticket) else { throw CancellationError() }
            if let moveEvent = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: clampedDest, mouseButton: .left) {
                notifySyntheticPointer(clampedDest)
                stampAndPost(moveEvent)
            }
            await MainActor.run { cb(clampedDest, geometry, false) }
            return
        }

        let steps = min(4, max(1, Int(dist / 170.0)))

        for i in 1...steps {
            guard await gate.awaitReady(ticket) else { throw CancellationError() }
            let t = CGFloat(i) / CGFloat(steps)
            let eased = 1.0 - pow(1.0 - t, 2.0)
            let pt = clampToPrimary(
                CGPoint(
                    x: start.x + (clampedDest.x - start.x) * eased,
                    y: start.y + (clampedDest.y - start.y) * eased
                ),
                geometry: geometry
            )
            if let moveEvent = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
                notifySyntheticPointer(pt)
                stampAndPost(moveEvent)
            }
            if i == steps {
                await MainActor.run { cb(pt, geometry, false) }
            }
            if steps > 1 {
                try await Task.sleep(for: .milliseconds(4))
            }
        }
    }

    /// Custom-rendered GPU/canvas UIs (OpenGL/Metal/Qt/SDL/CAD/game engines where `axCoverage != .rich`)
    /// run hover hit-testing, active-subregion switching, and tooltip dismissal on their own ~60Hz loop.
    /// Waiting ~2 frames after pointer landing + confirming hover prevents the first click from being
    /// swallowed by a stale tooltip or previous pane focus. Native AX apps incur 0ms overhead.
    private func settleCustomCanvasHoverIfNeeded(
        at target: CGPoint,
        uiContext: UIContextSnapshot?,
        geometry: CaptureGeometry
    ) async throws {
        guard (uiContext?.axCoverage ?? .rich) != .rich else { return }
        try await Task.sleep(for: .milliseconds(36))
        let src = makeTaggedEventSource()
        let p = clampToPrimary(target, geometry: geometry)
        if let mv = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left) {
            notifySyntheticPointer(p)
            stampAndPost(mv)
        }
        try await Task.sleep(for: .milliseconds(22))
    }

    private func postClick(
        at point: CGPoint,
        button: MouseButton,
        count: Int,
        modifiers: [KeyModifier],
        holdUs: useconds_t = 18_000
    ) throws {
        let src = makeTaggedEventSource()
        let cgButton: CGMouseButton
        let downType: CGEventType
        let upType: CGEventType

        switch button {
        case .left:
            cgButton = .left
            downType = .leftMouseDown
            upType = .leftMouseUp
        case .right:
            cgButton = .right
            downType = .rightMouseDown
            upType = .rightMouseUp
        case .middle:
            cgButton = .center
            downType = .otherMouseDown
            upType = .otherMouseUp
        }

        let flags = Self.cgFlags(from: modifiers)
        for clickIndex in 1...max(1, count) {
            guard let down = CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: point, mouseButton: cgButton),
                let up = CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: point, mouseButton: cgButton)
            else {
                throw SlimSkydiveError("无法创建合成鼠标点击事件。")
            }
            down.flags = flags
            up.flags = flags
            down.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            notifySyntheticPointer(point)
            stampAndPost(down)
            usleep(holdUs)
            notifySyntheticPointer(point)
            stampAndPost(up)
            if clickIndex < count {
                usleep(32_000)
            }
        }
    }

    private func performDrag(
        from start: CGPoint,
        to end: CGPoint,
        geometry: CaptureGeometry,
        ticket: ActionGate.Ticket,
        gate: ActionGate
    ) async throws {
        let src = makeTaggedEventSource()
        guard let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left) else {
            throw SlimSkydiveError("无法创建拖拽事件。")
        }
        notifySyntheticPointer(start)
        stampAndPost(down)
        try await Task.sleep(for: .milliseconds(35))

        let segments = 12
        let cb = showPointerCallback
        for i in 1...segments {
            guard gate.isValid(ticket), !Task.isCancelled else {
                let loc = currentMouseQuartzLocation(in: geometry)
                if let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: loc, mouseButton: .left) {
                    notifySyntheticPointer(loc)
                    stampAndPost(up)
                }
                throw CancellationError()
            }
            let t = CGFloat(i) / CGFloat(segments)
            let pt = clampToPrimary(
                CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t),
                geometry: geometry
            )
            if let drag = CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left) {
                notifySyntheticPointer(pt)
                stampAndPost(drag)
            }
            if i == segments {
                await MainActor.run { cb(pt, geometry, false) }
            }
            try await Task.sleep(for: .milliseconds(14))
        }

        if let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: end, mouseButton: .left) {
            notifySyntheticPointer(end)
            stampAndPost(up)
        }
    }

    private func performSmoothScroll(
        at point: CGPoint,
        deltaX: Int,
        deltaY: Int,
        ticket: ActionGate.Ticket,
        gate: ActionGate
    ) async throws {
        // Brief hover settle after smoothGlidePointer's final mouseMoved so NSScrollView/WKWebView hit-testing locks onto the hovered container
        try await Task.sleep(for: .milliseconds(24))

        let src = makeTaggedEventSource()
        // Positive deltaY in model coordinates ("direction: down") corresponds to negative wheel1 in macOS scroll events
        let totalWheelY = -Int32(deltaY)
        let totalWheelX = -Int32(deltaX)
        let dominant = max(abs(totalWheelY), abs(totalWheelX))
        let ticks: Int32 = min(6, max(2, dominant / 24))
        let stepY = totalWheelY / ticks
        let stepX = totalWheelX / ticks

        for i in 0..<ticks {
            guard gate.isValid(ticket), !Task.isCancelled else { throw CancellationError() }
            let wy = (i == ticks - 1) ? (totalWheelY - stepY * (ticks - 1)) : stepY
            let wx = (i == ticks - 1) ? (totalWheelX - stepX * (ticks - 1)) : stepX
            if let scroll = CGEvent(
                scrollWheelEvent2Source: src,
                units: .pixel,
                wheelCount: 2,
                wheel1: wy,
                wheel2: wx,
                wheel3: 0
            ) {
                // Full trackpad gesture phase lifecycle (`1 = kCGScrollPhaseBegan`, `2 = kCGScrollPhaseChanged`)
                // plus both smooth pixel deltas (AppKit/WebKit/Electron) and non-zero line deltas (Qt/DirectUI/SDL)
                let phase: Int64 = (i == 0) ? 1 : 2
                let lineY: Int64 = wy > 0 ? max(1, Int64(wy / 10)) : (wy < 0 ? min(-1, Int64(wy / 10)) : 0)
                let lineX: Int64 = wx > 0 ? max(1, Int64(wx / 10)) : (wx < 0 ? min(-1, Int64(wx / 10)) : 0)
                scroll.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                scroll.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: lineY)
                scroll.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: lineX)
                scroll.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(wy))
                scroll.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(wx))
                scroll.location = point
                stampAndPost(scroll)
            }
            try await Task.sleep(for: .milliseconds(16))
        }

        // Cleanly terminate trackpad scroll gesture (`4 = kCGScrollPhaseEnded`)
        if let endScroll = CGEvent(
            scrollWheelEvent2Source: src,
            units: .pixel,
            wheelCount: 2,
            wheel1: 0,
            wheel2: 0,
            wheel3: 0
        ) {
            endScroll.setIntegerValueField(.scrollWheelEventScrollPhase, value: 4)
            endScroll.location = point
            stampAndPost(endScroll)
        }
    }

    /// Task-scoped ASCII Input Source Guard:
    /// On macOS, CJK IMEs (e.g. Sogou Pinyin, Apple Pinyin) bind to a target view's `NSTextInputContext`
    /// when a text field is clicked, and switching input sources mid-typing races with IME XPC teardown
    /// (trapping ASCII/hex payloads in uncommitted pre-edit candidate bars).
    /// Switching ONCE to the system ASCII-capable layout before the task's first interactive click/type/hotkey
    /// keeps both hardware US-ANSI keycodes and direct UTF-16 Unicode injection (`keyboardSetUnicodeString`)
    /// 100% deterministic with zero IME popups, then restores the user's exact original input source once
    /// when the task finishes, pauses, or is interrupted.
    func beginTaskASCIIGuard() async {
        let switchedFromID: String? = await MainActor.run {
            guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
            let isASCII: Bool = {
                guard let raw = TISGetInputSourceProperty(current, kTISPropertyInputSourceIsASCIICapable) else { return true }
                return CFBooleanGetValue(unsafeBitCast(raw, to: CFBoolean.self))
            }()
            guard !isASCII,
                let idPtr = TISGetInputSourceProperty(current, kTISPropertyInputSourceID),
                let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue()
            else {
                return nil
            }
            let prevID = unsafeBitCast(idPtr, to: CFString.self) as String
            TISSelectInputSource(ascii)
            return prevID
        }
        guard let prevID = switchedFromID else { return }
        if savedTaskInputSourceID == nil {
            savedTaskInputSourceID = prevID
        }
        // Poll briefly for macOS TextInputMenuAgent / third-party IME teardown to commit the ASCII layout.
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(10))
            let confirmedASCII: Bool = await MainActor.run {
                guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
                    let raw = TISGetInputSourceProperty(current, kTISPropertyInputSourceIsASCIICapable)
                else { return true }
                return CFBooleanGetValue(unsafeBitCast(raw, to: CFBoolean.self))
            }
            if confirmedASCII { break }
        }
        try? await Task.sleep(for: .milliseconds(25))
    }

    func endTaskASCIIGuard() async {
        guard let prevID = savedTaskInputSourceID else { return }
        savedTaskInputSourceID = nil
        await MainActor.run {
            let props = [kTISPropertyInputSourceID: prevID] as CFDictionary
            guard let list = TISCreateInputSourceList(props, false)?.takeRetainedValue() as? [TISInputSource],
                let target = list.first
            else { return }
            TISSelectInputSource(target)
        }
    }

    private func typeASCIIKeystrokesDirectly(
        _ text: String,
        ticket: ActionGate.Ticket,
        gate: ActionGate
    ) async throws {
        guard await gate.awaitReady(ticket) else { throw CancellationError() }
        await beginTaskASCIIGuard()
        let src = makeTaggedEventSource()
        var shiftHeld = false
        func setShift(_ held: Bool) {
            guard held != shiftHeld else { return }
            if let ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Shift), keyDown: held) {
                ev.flags = held ? .maskShift : []
                stampAndPost(ev)
                usleep(3_000)
            }
            shiftHeld = held
        }
        defer {
            if shiftHeld { setShift(false) }
        }
        for ch in text {
            guard gate.isValid(ticket), !Task.isCancelled else { throw CancellationError() }
            guard let (keyCode, flags) = Self.asciiKeyStroke(for: ch) else { continue }
            // Bracket shifted ASCII keystrokes with genuine hardware `kVK_Shift` events so custom event loops
            // (Blender GHOST, SDL, GLFW, Qt, games) that track `NSEventTypeFlagsChanged` receive `#`, `_`, `A-Z` cleanly!
            setShift(flags.contains(.maskShift))
            guard let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
                let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
            else {
                throw SlimSkydiveError("无法创建硬件按键输入事件。")
            }
            down.flags = flags
            up.flags = flags
            stampAndPost(down)
            usleep(6_000)
            stampAndPost(up)
            usleep(6_000)
        }
        setShift(false)
        try await Task.sleep(for: .milliseconds(25))
    }

    private static func asciiKeyStroke(for ch: Character) -> (CGKeyCode, CGEventFlags)? {
        if let ascii = ch.asciiValue, ascii >= 0x61 && ascii <= 0x7A {
            return virtualKeyCode(for: String(ch)).map { ($0, []) }
        }
        if let ascii = ch.asciiValue, ascii >= 0x41 && ascii <= 0x5A {
            return virtualKeyCode(for: String(ch).lowercased()).map { ($0, .maskShift) }
        }
        if let ascii = ch.asciiValue, ascii >= 0x30 && ascii <= 0x39 {
            return virtualKeyCode(for: String(ch)).map { ($0, []) }
        }
        switch ch {
        case " ": return (CGKeyCode(kVK_Space), [])
        case "-": return (CGKeyCode(kVK_ANSI_Minus), [])
        case "_": return (CGKeyCode(kVK_ANSI_Minus), .maskShift)
        case "=": return (CGKeyCode(kVK_ANSI_Equal), [])
        case "+": return (CGKeyCode(kVK_ANSI_Equal), .maskShift)
        case ".": return (CGKeyCode(kVK_ANSI_Period), [])
        case ">": return (CGKeyCode(kVK_ANSI_Period), .maskShift)
        case ",": return (CGKeyCode(kVK_ANSI_Comma), [])
        case "<": return (CGKeyCode(kVK_ANSI_Comma), .maskShift)
        case "/": return (CGKeyCode(kVK_ANSI_Slash), [])
        case "?": return (CGKeyCode(kVK_ANSI_Slash), .maskShift)
        case ";": return (CGKeyCode(kVK_ANSI_Semicolon), [])
        case ":": return (CGKeyCode(kVK_ANSI_Semicolon), .maskShift)
        case "'": return (CGKeyCode(kVK_ANSI_Quote), [])
        case "\"": return (CGKeyCode(kVK_ANSI_Quote), .maskShift)
        case "[": return (CGKeyCode(kVK_ANSI_LeftBracket), [])
        case "{": return (CGKeyCode(kVK_ANSI_LeftBracket), .maskShift)
        case "]": return (CGKeyCode(kVK_ANSI_RightBracket), [])
        case "}": return (CGKeyCode(kVK_ANSI_RightBracket), .maskShift)
        case "\\": return (CGKeyCode(kVK_ANSI_Backslash), [])
        case "|": return (CGKeyCode(kVK_ANSI_Backslash), .maskShift)
        case "`": return (CGKeyCode(kVK_ANSI_Grave), [])
        case "~": return (CGKeyCode(kVK_ANSI_Grave), .maskShift)
        case "!": return (CGKeyCode(kVK_ANSI_1), .maskShift)
        case "@": return (CGKeyCode(kVK_ANSI_2), .maskShift)
        case "#": return (CGKeyCode(kVK_ANSI_3), .maskShift)
        case "$": return (CGKeyCode(kVK_ANSI_4), .maskShift)
        case "%": return (CGKeyCode(kVK_ANSI_5), .maskShift)
        case "^": return (CGKeyCode(kVK_ANSI_6), .maskShift)
        case "&": return (CGKeyCode(kVK_ANSI_7), .maskShift)
        case "*": return (CGKeyCode(kVK_ANSI_8), .maskShift)
        case "(": return (CGKeyCode(kVK_ANSI_9), .maskShift)
        case ")": return (CGKeyCode(kVK_ANSI_0), .maskShift)
        default: return nil
        }
    }

    /// Tier-2 Direct Hardware UTF-16 Unicode Character Stream (`keyboardSetUnicodeString`):
    /// - Never touches `NSPasteboard.general` (zero clipboard pollution, zero restore races!).
    /// - Commits Unicode text directly through macOS `NSTextInputClient` / Chromium / Electron without entering Pinyin IME pre-edit!
    /// - Never triggers `⌘V` file/node paste if an app container is focused!
    private func typeUnicodeCharactersDirectly(
        _ text: String,
        ticket: ActionGate.Ticket,
        gate: ActionGate
    ) async throws {
        guard await gate.awaitReady(ticket) else { throw CancellationError() }
        let utf16Units = Array(text.utf16)
        guard !utf16Units.isEmpty else { return }

        let src = makeTaggedEventSource()
        var idx = 0
        let maxChunkSize = 16

        while idx < utf16Units.count {
            guard gate.isValid(ticket), !Task.isCancelled else { throw CancellationError() }
            var end = min(utf16Units.count, idx + maxChunkSize)
            // Never split a UTF-16 surrogate pair (`0xD800...0xDBFF` high surrogate followed by `0xDC00...0xDFFF` low surrogate) across chunks!
            if end < utf16Units.count && (0xD800...0xDBFF).contains(utf16Units[end - 1]) {
                end -= 1
            }
            var chunk = Array(utf16Units[idx..<end])
            guard let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
                let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
            else {
                throw SlimSkydiveError("无法创建 Unicode 字符输入事件。")
            }
            down.flags = []
            up.flags = []
            down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
            up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
            stampAndPost(down)
            usleep(3_000)
            stampAndPost(up)
            idx = end
            if idx < utf16Units.count {
                try await Task.sleep(for: .milliseconds(6))
            }
        }
        try await Task.sleep(for: .milliseconds(25))
    }

    /// Tier-3 Serialized Transactional Pasteboard (`⌘V`) for multi-line code blocks or long payloads (> 160 UTF-16 units):
    /// Awaits any prior clipboard restore before snapshotting `NSPasteboard.general`, eliminating back-to-back clipboard races.
    private func pasteTextPreservingClipboard(
        _ text: String,
        ticket: ActionGate.Ticket,
        gate: ActionGate
    ) async throws {
        if let pendingRestore = activeClipboardRestoreTask {
            await pendingRestore.value
            activeClipboardRestoreTask = nil
        }
        guard await gate.awaitReady(ticket) else { throw CancellationError() }

        let savedSnapshotAndCount: (items: [[(String, Data)]], changeCount: Int) = await MainActor.run {
            let pb = NSPasteboard.general
            var snapshot: [[(String, Data)]] = []
            for item in pb.pasteboardItems ?? [] {
                var representations: [(String, Data)] = []
                for type in item.types {
                    if let data = item.data(forType: type) {
                        representations.append((type.rawValue, data))
                    }
                }
                if !representations.isEmpty {
                    snapshot.append(representations)
                }
            }

            pb.clearContents()
            let transientItem = NSPasteboardItem()
            transientItem.setString(text, forType: .string)
            transientItem.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
            transientItem.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
            pb.writeObjects([transientItem])
            return (snapshot, pb.changeCount)
        }

        defer {
            let snapshotToRestore = savedSnapshotAndCount.items
            let expectedCount = savedSnapshotAndCount.changeCount
            activeClipboardRestoreTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(130))
                let pb = NSPasteboard.general
                guard pb.changeCount == expectedCount else { return }
                pb.clearContents()
                guard !snapshotToRestore.isEmpty else { return }
                let restoredObjects: [NSPasteboardItem] = snapshotToRestore.map { reps in
                    let item = NSPasteboardItem()
                    for (rawType, data) in reps {
                        item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
                    }
                    return item
                }
                pb.writeObjects(restoredObjects)
            }
        }

        try await Task.sleep(for: .milliseconds(18))
        try postKey(key: "v", modifiers: [.command])
        try await Task.sleep(for: .milliseconds(75))
    }

    private static func modifierKeyCode(for modifier: KeyModifier) -> (CGKeyCode, CGEventFlags) {
        switch modifier {
        case .command: return (CGKeyCode(kVK_Command), .maskCommand)
        case .shift: return (CGKeyCode(kVK_Shift), .maskShift)
        case .option: return (CGKeyCode(kVK_Option), .maskAlternate)
        case .control: return (CGKeyCode(kVK_Control), .maskControl)
        }
    }

    private func postKey(key: String, modifiers: [KeyModifier]) throws {
        guard let keyCode = Self.virtualKeyCode(for: key) else {
            throw SlimSkydiveError("不支持的按键名称：\(key)")
        }
        let src = makeTaggedEventSource()
        let flags = Self.cgFlags(from: modifiers)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
            let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
        else {
            throw SlimSkydiveError("无法创建快捷键事件。")
        }

        // Bracket modified chords with genuine hardware modifier keyDown/keyUp events so apps that track
        // modifier state via `NSEventTypeFlagsChanged` (Blender GHOST, SDL, GLFW, CAD, games) honor `⌘A`, `⇧Z`, `⇧A`, etc.
        var activeFlags: CGEventFlags = []
        var pressedModCodes: [(CGKeyCode, CGEventFlags)] = []
        if !modifiers.isEmpty {
            for mod in modifiers {
                let pair = Self.modifierKeyCode(for: mod)
                if pressedModCodes.contains(where: { $0.0 == pair.0 }) { continue }
                activeFlags.insert(pair.1)
                if let modDown = CGEvent(keyboardEventSource: src, virtualKey: pair.0, keyDown: true) {
                    modDown.flags = activeFlags
                    stampAndPost(modDown)
                    usleep(4_000)
                }
                pressedModCodes.append(pair)
            }
        }

        down.flags = flags
        up.flags = flags
        stampAndPost(down)
        // Hold plain keys (arrows/space/WASD/Esc) for 36ms (> 2 ticks of a 60fps `requestAnimationFrame` canvas game loop);
        // modified OS shortcuts (`⌘T`, `⌘C`, `⌘S`, `⌘A`, `⇧Z`) hold briefly (`12ms`) so Cocoa/GHOST registers cleanly.
        usleep(modifiers.isEmpty ? 36_000 : 12_000)
        stampAndPost(up)

        if !pressedModCodes.isEmpty {
            usleep(4_000)
            for pair in pressedModCodes.reversed() {
                activeFlags.remove(pair.1)
                if let modUp = CGEvent(keyboardEventSource: src, virtualKey: pair.0, keyDown: false) {
                    modUp.flags = activeFlags
                    stampAndPost(modUp)
                    usleep(3_000)
                }
            }
        }
    }

    private static func cgFlags(from modifiers: [KeyModifier]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for m in modifiers {
            switch m {
            case .command: flags.insert(.maskCommand)
            case .shift: flags.insert(.maskShift)
            case .option: flags.insert(.maskAlternate)
            case .control: flags.insert(.maskControl)
            }
        }
        return flags
    }

    private static func virtualKeyCode(for raw: String) -> CGKeyCode? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "return", "enter": return CGKeyCode(kVK_Return)
        case "tab": return CGKeyCode(kVK_Tab)
        case "space": return CGKeyCode(kVK_Space)
        case "delete", "backspace": return CGKeyCode(kVK_Delete)
        case "forwarddelete": return CGKeyCode(kVK_ForwardDelete)
        case "esc", "escape": return CGKeyCode(kVK_Escape)
        case "up", "arrowup": return CGKeyCode(kVK_UpArrow)
        case "down", "arrowdown": return CGKeyCode(kVK_DownArrow)
        case "left", "arrowleft": return CGKeyCode(kVK_LeftArrow)
        case "right", "arrowright": return CGKeyCode(kVK_RightArrow)
        case "home": return CGKeyCode(kVK_Home)
        case "end": return CGKeyCode(kVK_End)
        case "pageup": return CGKeyCode(kVK_PageUp)
        case "pagedown": return CGKeyCode(kVK_PageDown)
        case "a": return CGKeyCode(kVK_ANSI_A)
        case "b": return CGKeyCode(kVK_ANSI_B)
        case "c": return CGKeyCode(kVK_ANSI_C)
        case "d": return CGKeyCode(kVK_ANSI_D)
        case "e": return CGKeyCode(kVK_ANSI_E)
        case "f": return CGKeyCode(kVK_ANSI_F)
        case "g": return CGKeyCode(kVK_ANSI_G)
        case "h": return CGKeyCode(kVK_ANSI_H)
        case "i": return CGKeyCode(kVK_ANSI_I)
        case "j": return CGKeyCode(kVK_ANSI_J)
        case "k": return CGKeyCode(kVK_ANSI_K)
        case "l": return CGKeyCode(kVK_ANSI_L)
        case "m": return CGKeyCode(kVK_ANSI_M)
        case "n": return CGKeyCode(kVK_ANSI_N)
        case "o": return CGKeyCode(kVK_ANSI_O)
        case "p": return CGKeyCode(kVK_ANSI_P)
        case "q": return CGKeyCode(kVK_ANSI_Q)
        case "r": return CGKeyCode(kVK_ANSI_R)
        case "s": return CGKeyCode(kVK_ANSI_S)
        case "t": return CGKeyCode(kVK_ANSI_T)
        case "u": return CGKeyCode(kVK_ANSI_U)
        case "v": return CGKeyCode(kVK_ANSI_V)
        case "w": return CGKeyCode(kVK_ANSI_W)
        case "x": return CGKeyCode(kVK_ANSI_X)
        case "y": return CGKeyCode(kVK_ANSI_Y)
        case "z": return CGKeyCode(kVK_ANSI_Z)
        case "0": return CGKeyCode(kVK_ANSI_0)
        case "1": return CGKeyCode(kVK_ANSI_1)
        case "2": return CGKeyCode(kVK_ANSI_2)
        case "3": return CGKeyCode(kVK_ANSI_3)
        case "4": return CGKeyCode(kVK_ANSI_4)
        case "5": return CGKeyCode(kVK_ANSI_5)
        case "6": return CGKeyCode(kVK_ANSI_6)
        case "7": return CGKeyCode(kVK_ANSI_7)
        case "8": return CGKeyCode(kVK_ANSI_8)
        case "9": return CGKeyCode(kVK_ANSI_9)
        case "-", "minus": return CGKeyCode(kVK_ANSI_Minus)
        case "=", "equal", "plus": return CGKeyCode(kVK_ANSI_Equal)
        case "[", "leftbracket": return CGKeyCode(kVK_ANSI_LeftBracket)
        case "]", "rightbracket": return CGKeyCode(kVK_ANSI_RightBracket)
        case "/", "slash": return CGKeyCode(kVK_ANSI_Slash)
        case ".", "period": return CGKeyCode(kVK_ANSI_Period)
        case ",", "comma": return CGKeyCode(kVK_ANSI_Comma)
        case "`", "grave": return CGKeyCode(kVK_ANSI_Grave)
        case "f1": return CGKeyCode(kVK_F1)
        case "f2": return CGKeyCode(kVK_F2)
        case "f3": return CGKeyCode(kVK_F3)
        case "f4": return CGKeyCode(kVK_F4)
        case "f5": return CGKeyCode(kVK_F5)
        case "f6": return CGKeyCode(kVK_F6)
        case "f7": return CGKeyCode(kVK_F7)
        case "f8": return CGKeyCode(kVK_F8)
        case "f9": return CGKeyCode(kVK_F9)
        case "f10": return CGKeyCode(kVK_F10)
        case "f11": return CGKeyCode(kVK_F11)
        case "f12": return CGKeyCode(kVK_F12)
        default: return nil
        }
    }
}
