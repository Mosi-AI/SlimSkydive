import AppKit
import Foundation
import OpenSkydiveCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let session = AgentSession()
    private var composerController: FloatingComposerController?
    private var transcriptBubble: TranscriptBubble?
    private var overlayController: OverlayCanvasController?
    private var annotationCanvas: ScreenAnnotationCanvas?
    private var statusItem: NSStatusItem?
    private var hotKey: GlobalHotKey?
    private var lastExternalApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        DiagnosticLog.info("OpenSkydive applicationDidFinishLaunching (pid=\(ProcessInfo.processInfo.processIdentifier))")

        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let currentFront = NSWorkspace.shared.frontmostApplication, currentFront.processIdentifier != ownPID {
            lastExternalApp = currentFront
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ownPID else {
                return
            }
            MainActor.assumeIsolated {
                self?.lastExternalApp = app
                self?.composerController?.previousTargetApp = app
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(layoutChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        setupVirtualCursorOverlay()
        setupFloatingPanel()
        transcriptBubble = TranscriptBubble(voice: session.liveSession)
        composerController?.onPanelVisibility = { [weak self] visible in self?.transcriptBubble?.setComposerVisible(visible) }
        setupStatusItem()

        // Register Option+Space (launcher) and Option+V (hands-free voice toggle) global shortcuts
        hotKey = GlobalHotKey(
            onTogglePanel: { [weak self] in
                self?.togglePanel()
            },
            onToggleVoice: { [weak self] in
                self?.composerController?.triggerVoiceToggleFromHotKey()
            }
        )

        // Pre-warm ScreenCaptureKit stream, EventTap, and Antigravity/Gemini session immediately
        showPanel()

        // Automatically pop up native permission dialog & System Settings if any permission is missing!
        let perms = PermissionHelper.currentStatus()
        if !perms.allGranted {
            PermissionHelper.promptAndOpenSettingsForMissingPermissions()
        } else {
            session.warmUp()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            btn.title = "🪂"
            btn.toolTip = "SlimSkydive (Option+Space)"
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "显示 / 隐藏面板 (⌥Space)", action: #selector(togglePanelAction), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "🎙️ 开启 / 关闭语音输入", action: #selector(toggleLiveAction), keyEquivalent: "l"))
        menu.addItem(NSMenuItem(title: "急停当前任务", action: #selector(stopTaskAction), keyEquivalent: "."))
        menu.addItem(NSMenuItem(title: "清除屏幕批注", action: #selector(clearAnnotationsAction), keyEquivalent: ""))
        let workspace = menu.addItem(withTitle: "选择工作区", action: nil, keyEquivalent: "")
        workspace.submenu = composerController?.makeWorkspaceMenu()
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 SlimSkydive", action: #selector(quitAction), keyEquivalent: "q"))
        for menuItem in menu.items where menuItem.action != nil {
            menuItem.target = self
        }
        item.menu = menu
        self.statusItem = item
    }

    @objc private func layoutChanged() {
        transcriptBubble?.displayLayoutChanged()
        session.clearAnnotations()
        session.validateWorkspace()
        guard let controller = composerController else { return }
        let displayKey = NSDeviceDescriptionKey("NSScreenNumber")
        let pinnedID = controller.pinnedScreen?.deviceDescription[displayKey] as? NSNumber
        let screen = NSScreen.screens.first { ($0.deviceDescription[displayKey] as? NSNumber) == pinnedID }
        controller.positionPanel(on: screen ?? Self.screenContainingMouse())
    }

    private func setupVirtualCursorOverlay() {
        let overlay = OverlayCanvasController()
        self.overlayController = overlay
        session.executor.onVirtualCursorEvent = { [weak overlay] event in
            Task { @MainActor [weak overlay] in
                overlay?.handle(event)
            }
        }
        let canvas = ScreenAnnotationCanvas()
        annotationCanvas = canvas
        session.onAnnotationEvent = { [weak canvas] event in canvas?.handle(event) }
    }

    private func setupFloatingPanel() {
        let controller = FloatingComposerController(session: session)
        controller.positionPanel(on: Self.screenContainingMouse())
        self.composerController = controller
    }

    private static func screenContainingMouse() -> NSScreen? {
        let mouseLoc = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    func togglePanel() {
        guard let controller = composerController else { return }
        let panel = controller.panel
        if panel.isVisible && panel.isKeyWindow {
            controller.hidePanel()
        } else {
            showPanel(focusInput: true)
        }
    }

    func showPanel(focusInput: Bool = true) {
        guard let controller = composerController else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalApp = front
        }
        controller.previousTargetApp = lastExternalApp
        let mouseScreen = Self.screenContainingMouse()
        if !controller.panel.isVisible || controller.pinnedScreen !== mouseScreen {
            controller.positionPanel(on: mouseScreen)
        }
        session.warmUp()
        // CRITICAL: Because `FloatingComposerPanel` is `.nonactivatingPanel`, `makeKeyAndOrderFront`
        // accepts typing WITHOUT calling `NSApp.activate` — so Chrome / Safari / QQ音乐 NEVER loses active app focus!
        if focusInput {
            controller.panel.makeKeyAndOrderFront(nil)
            controller.focusPrompt()
        } else {
            controller.panel.orderFront(nil)
        }
        transcriptBubble?.setComposerVisible(true)
    }

    @objc private func togglePanelAction() {
        togglePanel()
    }

    @objc private func toggleLiveAction() {
        showPanel(focusInput: false)
        composerController?.triggerVoiceToggleFromHotKey()
    }

    @objc private func stopTaskAction() {
        if session.liveSession.isActive {
            session.liveSession.stop()
        }
        session.stop()
    }

    @objc private func clearAnnotationsAction() {
        session.clearAnnotations()
    }

    @objc private func quitAction() {
        if session.liveSession.isActive {
            session.liveSession.stop()
        }
        session.stop()
        NSApp.terminate(nil)
    }
}

@main
struct OpenSkydiveEntry {
    @MainActor private static var retainedDelegate: AppDelegate?

    /// IMPORTANT: `main()` MUST be synchronous (not `async`) so `NSApplication.shared.run()`
    /// drives the main CFRunLoop natively without blocking Swift Concurrency's `@MainActor` executor queue!
    @MainActor
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
            .filter { !$0.hasPrefix("-NSDocumentRevisionsDebugMode") && !$0.hasPrefix("-psn_") }

        if args.first == "--help" || args.first == "-h" {
            print("""
            SlimSkydive v0.5.0 — Native macOS Low-Latency Computer Use Agent

            用法:
              1) 悬浮窗交互模式 (推荐打包 .app 运行，按 Option+Space 呼出面板，按 Option+V 开关语音):
                 ./scripts/build-app.sh && open ./dist/SlimSkydive.app

              2) 命令行单次任务模式:
                 swift run OpenSkydive "帮我打开浏览器搜索 OpenAI Skydive"

            环境变量 (可写入项目目录 .env 或通过面板 ⚙️ 可视化保存):
              OPENSKYDIVE_BACKEND    可选 gemini-api | openai (默认自动识别)
              OPENSKYDIVE_BASE_URL   OpenAI 兼容接口地址 (官方 Gemini 直连留空即可)
              OPENSKYDIVE_API_KEY    主视觉模型 API Key
              OPENSKYDIVE_MODEL      主视觉模型名称 (如 gemini-3.5-flash-lite / qwen3-vl-plus / gpt-6.1-sol)
              GEMINI_API_KEY         Google 官方 Gemini Key (用于直连 Flash 与 🎙️ Live 静默语音转写)
              OPENSKYDIVE_LIVE_MODEL 语音转写模型 (默认 gemini-3.1-flash-live-preview)
            """)
            return
        }

        // One-shot CLI prompt mode if user passed a task string on command line
        if !args.isEmpty {
            let goal = args.joined(separator: " ")
            let cfg = GeminiConfiguration.loadFromEnvironment()
            print("🪂 SlimSkydive CLI 模式启动 | 通道: \(cfg.backend.displayName) | 模型: \(cfg.model)")
            print("🎯 目标: \(goal)")
            print("💡 提示: 执行期间移动鼠标、点击或按 Esc / Cmd+. 可随时急停接管。\n")

            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)

            let session = AgentSession()
            session.warmUp()
            Task { @MainActor in
                let result = await session.runTaskAndWait(goal: goal)
                switch result {
                case .completed(let summary):
                    print("\n✅ 完成: \(summary)")
                    exit(0)
                case .waitingConfirmation(let question), .waitingForGuidanceStep(let question):
                    print("\n⏸️ 等待人工确认: \(question)")
                    exit(0)
                case .interrupted(let reason):
                    print("\n🛑 已打断退让: \(reason)")
                    exit(0)
                case .failed(let message):
                    print("\n❌ 失败: \(message)")
                    exit(1)
                case .idle, .running:
                    exit(0)
                }
            }
            RunLoop.main.run()
            return
        }

        // Default: Floating HUD Desktop Agent mode
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.run()
    }
}
