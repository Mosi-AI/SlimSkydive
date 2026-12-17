import CoreGraphics
import ImageIO
import Foundation
import Testing
@testable import OpenSkydiveCore

@Suite("OpenSkydiveCore Tests")
struct OpenSkydiveCoreTests {

    @Test(arguments: [(1280, 720), (360, 640), (640, 200)])
    func jpegContainsNineGuidesPerAxis(size: (Int, Int)) throws {
        let (w, h) = size
        let context = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let jpeg = try ScreenStream.encodeWithCursor(image: #require(context.makeImage()),
            cursorNormalized: (0, 0), quality: 0.62, showPointer: false)
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        // Sample across clear interior regions, away from labels and intersections.
        for tick in 1...9 {
            let x = w * tick / 10, y = h * tick / 10
            #expect((-1...1).contains { pixels[(h / 4) * w + x + $0] < 238 })
            #expect((-1...1).contains { pixels[(y + $0) * w + w / 4] < 238 })
            #expect(pixels[(h / 4) * w + x + w / 20] > 245)
            #expect(pixels[(y + h / 20) * w + w / 4] > 245)
        }
    }

    @Test("CoordinateMapper maps 0..1000 normalized coordinates accurately")
    func coordinateMapping() {
        let mapper = CoordinateMapper(cgDisplayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let pt = mapper.toScreenPoint(normX: 500, normY: 250)
        #expect(pt.x == 720)
        #expect(pt.y == 225)

        let back = mapper.toNormalized(screenPoint: pt)
        #expect(back.x == 500)
        #expect(back.y == 250)
    }

    @Test("CoordinateMapper handles secondary display with negative CG origin")
    func secondaryDisplayMapping() {
        let mapper = CoordinateMapper(cgDisplayBounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080))
        let pt = mapper.toScreenPoint(normX: 500, normY: 500)
        #expect(pt.x == -960)
        #expect(pt.y == 540)
    }

    @Test("StreamingDSLParser emits commands line-by-line and streams text deltas character-by-character")
    func streamingInstantTypingAndBatch() {
        var parser = StreamingDSLParser()

        let a1 = parser.feed("move 420,310\ncli")
        #expect(a1 == [.moveAbsolute(x: 420, y: 310)])

        let a2 = parser.feed("ck\ntext 腾讯")
        #expect(a2 == [
            .click(x: nil, y: nil, button: .left, count: 1),
            .typeDelta("腾"),
            .typeDelta("讯")
        ])

        let a3 = parser.feed("会议\npress return\ndone \"搜索完成\"")
        #expect(a3 == [
            .typeDelta("会"),
            .typeDelta("议"),
            .typeLineFinished,
            .pressKey("return")
        ])

        let a4 = parser.finish()
        #expect(a4 == [.done(summary: "搜索完成")])
        #expect(parser.completedLines.count == 5)
    }

    @Test("StreamingDSLParser parses relative moves, hotkeys, scrolls, and ignores markdown fences")
    func dslVariants() {
        var parser = StreamingDSLParser()
        let out = parser.feed("""
        ```
        hotkey cmd+space
        wait 180
        move +25,-40
        scroll -240,0
        ```
        """)
        #expect(out == [
            .hotkey(["cmd", "space"]),
            .wait(milliseconds: 180),
            .moveRelative(dx: 25, dy: -40),
            .scroll(dy: -240, dx: 0)
        ])
    }

    @Test("RollingContext compacts older base64 frames while preserving recent frames and transcripts")
    func rollingContextCompaction() {
        var ctx = RollingContext(userGoal: "打开浏览器", maxRetainedFrames: 2)
        let dummyJPEG = Data([0xFF, 0xD8, 0xFF, 0xD9])

        ctx.beginTurn(stepNumber: 1, frameMetaText: "Step 1", jpegData: dummyJPEG)
        ctx.completeLatestTurn(modelDSL: "hotkey cmd+space")

        ctx.beginTurn(stepNumber: 2, frameMetaText: "Step 2", jpegData: dummyJPEG)
        ctx.completeLatestTurn(modelDSL: "text Chrome\npress return")

        ctx.beginTurn(stepNumber: 3, frameMetaText: "Step 3", jpegData: dummyJPEG)

        #expect(ctx.turns.count == 3)
        #expect(ctx.turns[0].jpegBase64 == nil)
        #expect(ctx.turns[1].jpegBase64 != nil)
        #expect(ctx.turns[2].jpegBase64 != nil)

        let geminiContents = ctx.buildGeminiContents()
        #expect(geminiContents.count == 5)
    }

    @Test("Relay BaseURL normalizer and open <App> Micro-DSL work across common relay formats")
    func relayURLNormalizationAndOpenApp() {
        #expect(
            GeminiConfiguration.resolveOpenAIChatCompletionsURL(baseURL: "https://relay.example.com")?.absoluteString
            == "https://relay.example.com/v1/chat/completions"
        )
        #expect(
            GeminiConfiguration.resolveOpenAIChatCompletionsURL(baseURL: "https://relay.example.com/v1/")?.absoluteString
            == "https://relay.example.com/v1/chat/completions"
        )
        #expect(
            GeminiConfiguration.resolveGeminiStreamURL(baseURL: "https://gemini-proxy.example.com", model: "gemini-2.5-flash")?.absoluteString
            == "https://gemini-proxy.example.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse"
        )

        var parser = StreamingDSLParser()
        let actions = parser.feed("open App Store\nclick 480, 390\nwait 800\n")
        #expect(actions == [
            .openApp("App Store"),
            .click(x: 480, y: 390, button: .left, count: 1),
            .wait(milliseconds: 800)
        ])
    }

    @Test("StreamingDSLParser preserves multi-line bulleted done answers and parses inspect & extended scroll")
    func multiLineDoneAndInspectAndScroll() {
        var parser = StreamingDSLParser()
        let duringStream = parser.feed("""
        inspect 140,220
        scroll down 800
        scroll -500,0,520,560
        done 该论文主要引用了以下文献：
        1. Attention Is All You Need (2017)
        2. FlashAttention-2 (2023)
        3. Triton: An Intermediate Language (2019)
        """)
        #expect(duringStream == [
            .inspect(x: 140, y: 220),
            .scroll(dy: -800, dx: 0, x: nil, y: nil),
            .scroll(dy: -500, dx: 0, x: 520, y: 560)
        ])

        let finalActions = parser.finish()
        #expect(finalActions == [
            .done(summary: """
            该论文主要引用了以下文献：
            1. Attention Is All You Need (2017)
            2. FlashAttention-2 (2023)
            3. Triton: An Intermediate Language (2019)
            """)
        ])
    }

    @Test func rejectsInvalidMousePositionsAndScrollOffsets() {
        for line in ["click nan,150", "click -5,150", "double_click inf,4", "right_click 10,unknown",
                     "scroll down \(Int.min)", "scroll \(Int.max),0", "scroll 50,0,inf,20"] {
            #expect(StreamingDSLParser.parseCompleteLine(line) == nil)
        }
        #expect(StreamingDSLParser.parseCompleteLine("click right") == .click(x: nil, y: nil, button: .right, count: 1))
        #expect(StreamingDSLParser.parseCompleteLine("scroll down 800") == .scroll(dy: -800, dx: 0))
    }

    @Test("RollingContext includes multi-turn prior conversation exchanges without bloating image frames")
    func multiTurnConversationContext() {
        let history = [
            ConversationExchange(
                userPrompt: "去 arXiv 找 ForgeKernel 论文",
                assistantOutcome: "已打开 https://arxiv.org/html/2611.04998v1"
            )
        ]
        var ctx = RollingContext(
            userGoal: "往下滑，帮我看看它引用了哪些文章",
            priorExchanges: history,
            maxRetainedFrames: 2
        )
        ctx.beginTurn(stepNumber: 1, frameMetaText: "Step 1 | FrontApp: Google Chrome", jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]))

        let header = ctx.formattedGoalHeader()
        #expect(header.contains("去 arXiv 找 ForgeKernel 论文"))
        #expect(header.contains("CURRENT ACTIVE TASK (execute ONLY this request now): 往下滑，帮我看看它引用了哪些文章"))

        let messages = ctx.buildOpenAIMessages(systemPrompt: "SYS")
        #expect(messages.count == 2)
    }

    @Test("safeScrollPoint repositions pointer stuck near top browser toolbar into scrollable content area")
    func safeScrollRepositioning() {
        let mapper = CoordinateMapper(cgDisplayBounds: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        // Pointer at (50, 40) is in top-left corner / titlebar dead-zone
        let repositioned = AccessibilityInspector.safeScrollPoint(currentPointer: CGPoint(x: 50, y: 40), mapper: mapper)
        #expect(repositioned.didReposition == true)
        #expect(repositioned.point.y > 200)
    }

    @Test("LiveAudioEngine resamples 48kHz Float32 audio cleanly to 16kHz Int16 little-endian PCM")
    func liveAudioResampling48kTo16k() {
        // 480 samples @ 48kHz = 10ms -> should produce exactly 160 samples (320 bytes) @ 16kHz
        let input = [Float](repeating: 0.5, count: 480)
        let pcmData = LiveAudioEngine.resampleTo16kHzInt16LE(samples: input, sourceSampleRate: 48_000.0)
        #expect(pcmData.count == 320)

        let firstSample: Int16 = pcmData.withUnsafeBytes { ptr in
            Int16(littleEndian: ptr.load(as: Int16.self))
        }
        // 0.5 * 32767 ~= 16383
        #expect(abs(Int(firstSample) - 16383) <= 2)
    }

    @Test("GeminiLiveSession resolves official BidiGenerateContent WebSocket URL and normalizes silent voice commands")
    @MainActor
    func geminiLiveSilentVoiceCommandHelpers() {
        let wsURL = GeminiLiveSession.resolveLiveWebSocketURL(baseURL: "https://www.dmxapi.cn")
        #expect(wsURL?.absoluteString == "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        #expect(wsURL?.query == nil)

        let setupJSON = GeminiLiveSession.buildSetupPayloadJSON(model: "models/gemini-3.1-flash-live-preview")
        #expect(setupJSON != nil)
        #expect(setupJSON?.contains("inputAudioTranscription") == true)

        #expect(
            GeminiLiveSession.normalizeChineseSpacing("打 开 QQ 音 乐 搜 周 杰 伦")
            == "打开 QQ 音乐搜周杰伦"
        )
        #expect(
            GeminiLiveSession.normalizeChineseSpacing("帮 我 去 Hugging Face 打 开 daily paper")
            == "帮我去 Hugging Face 打开 daily paper"
        )
        #expect(GeminiLiveSession.isStopCommand("停一下。") == true)
        #expect(GeminiLiveSession.isMeaningfulVoiceCommand("嗯") == false)
        #expect(GeminiLiveSession.isMeaningfulVoiceCommand("위치") == false)
        #expect(GeminiLiveSession.isMeaningfulVoiceCommand("ティニティニ") == false)
        #expect(GeminiLiveSession.isMeaningfulVoiceCommand("sao sảng nè.") == false)
        #expect(GeminiLiveSession.isMeaningfulVoiceCommand("two of which are") == false)
        #expect(GeminiLiveSession.looksLikeIncompletePrefix("来帮我") == true)
        #expect(GeminiLiveSession.isMeaningfulVoiceCommand("打开浏览器") == true)
    }

    @Test("ActionExecutor virtual pointer moves emit VirtualCursorEvents without altering independent display state")
    func virtualPointerIndependentMovement() async throws {
        let executor = ActionExecutor()
        let bounds = CGRect(x: -1200, y: 0, width: 1200, height: 1800)
        let mapper = CoordinateMapper(cgDisplayBounds: bounds)
        let gen = executor.generation

        final class EventCollector: @unchecked Sendable {
            var events: [VirtualCursorEvent] = []
        }
        let collector = EventCollector()
        executor.onVirtualCursorEvent = { ev in
            collector.events.append(ev)
        }

        try await executor.execute(.moveAbsolute(x: 500, y: 250), mapper: mapper, expectedGeneration: gen)
        let vp1 = executor.currentVirtualPointer(in: bounds)
        #expect(vp1 == CGPoint(x: -600, y: 450))

        try await executor.execute(.moveRelative(dx: 100, dy: 100), mapper: mapper, expectedGeneration: gen)
        let vp2 = executor.currentVirtualPointer(in: bounds)
        #expect(vp2 == CGPoint(x: -480, y: 630))
        #expect(collector.events.count == 2)
    }

    @Test("LocalReflexRouter executes atomic <5ms gestures locally while deferring complex tasks to VLM")
    func localReflexRouterMatching() {
        #expect(LocalReflexRouter.match(goal: "往下滑")?.actions == [.scroll(dy: -880, dx: 0)])
        #expect(LocalReflexRouter.match(goal: "往下滚一点。")?.actions == [.scroll(dy: -880, dx: 0)])
        #expect(LocalReflexRouter.match(goal: "往上滑")?.actions == [.scroll(dy: 880, dx: 0)])
        #expect(LocalReflexRouter.match(goal: "刷新一下")?.actions == [.hotkey(["cmd", "r"])])
        #expect(LocalReflexRouter.match(goal: "新建标签页")?.actions == [.hotkey(["cmd", "t"])])
        #expect(LocalReflexRouter.match(goal: "打开 QQ 音乐")?.actions == [.openApp("QQ音乐")])

        // Multi-clause or reading/question intents MUST fall through to VLM
        #expect(LocalReflexRouter.match(goal: "往下滑，帮我看看它引用了哪些文章") == nil)
        #expect(LocalReflexRouter.match(goal: "打开 Chrome 搜一下 Skydive") == nil)
        #expect(LocalReflexRouter.match(goal: "帮我总结一下当前页面") == nil)
    }
}

@Suite("Interaction latency and routing")
struct InteractionTests {
    @Test @MainActor
    func shortVoiceCommands() {
        for command in ["返回。", "刷新", "上滑", "向左", "向右。"] {
            #expect(GeminiLiveSession.isMeaningfulVoiceCommand(command))
            #expect(!GeminiLiveSession.looksLikeIncompletePrefix(command))
        }
        #expect(!GeminiLiveSession.isMeaningfulVoiceCommand("嗯"))
        #expect(GeminiLiveSession.looksLikeIncompletePrefix("在浏览器搜索"))
        #expect(!GeminiLiveSession.looksLikeIncompletePrefix("点击搜索。"))
        #expect(GeminiLiveSession.commitDelayMs("停。") < 200)
        #expect(GeminiLiveSession.commitDelayMs("刷新。") < 500)
        #expect(GeminiLiveSession.commitDelayMs("帮我打开") > 1000)
    }

    @Test func voiceAliasesPreserveCompoundGoals() {
        #expect(LocalReflexRouter.match(goal: "Google 浏览器。")?.actions == [.openApp("Google Chrome")])
        #expect(LocalReflexRouter.match(goal: "新建一个页面。")?.actions == [.hotkey(["cmd", "t"])])
        #expect(LocalReflexRouter.match(goal: "新建网页搜索 bilibili") == nil)
        #expect(LocalReflexRouter.match(goal: "打开 Google 浏览器然后点击第一个视频") == nil)
    }

    @Test func strictBrowserVerification() throws {
        let lines = ["hotkey cmd+l", "wait 150", "text open ai", "press return"]
        let search = try #require(BrowserSearch(goal: "在当前页面搜索 Open AI 。", lines: lines))
        #expect(search.matches(title: "open ai - Google 搜索"))
        #expect(!search.matches(title: "open ai news - Google 搜索"))
        #expect(!search.matches(title: "open ai"))
        #expect(BrowserSearch(goal: "搜索 open ai，然后点第一个", lines: lines) == nil)
        #expect(BrowserSearch(goal: "新建网页搜索 open ai", lines: lines) == nil)
        #expect(BrowserSearch(goal: "搜索 open ai", lines: lines + ["click 1,2"]) == nil)
        #expect(BrowserSearch(goal: "搜索 open ai", lines: Array(lines.dropLast())) == nil)
    }

    @Test func latestFramePreservesActionHistory() {
        var context = RollingContext(userGoal: "test", maxRetainedFrames: GeminiConfiguration().maxRetainedFrames)
        context.beginTurn(stepNumber: 1, frameMetaText: "first", jpegData: Data([1]))
        context.completeLatestTurn(modelDSL: "press return")
        context.beginTurn(stepNumber: 2, frameMetaText: "second", jpegData: Data([2]))
        #expect(context.turns[0].jpegBase64 == nil)
        #expect(context.turns[0].modelResponseDSL == "press return")
        #expect(context.turns[1].jpegBase64 != nil)
    }
}
