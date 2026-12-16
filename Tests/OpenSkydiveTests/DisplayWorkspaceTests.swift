import CoreGraphics
import Foundation
import Testing
@testable import OpenSkydiveCore

@Suite("Dual display workspace")
struct DisplayWorkspaceTests {
    @Test func segmentedDisplayCommand() {
        var parser = StreamingDSLParser()
        #expect(parser.feed("disp").isEmpty)
        #expect(parser.feed("lay 2\n") == [.selectDisplay(2)])
        #expect(StreamingDSLParser.parseCompleteLine("display unknown") == .selectDisplay(nil))
    }

    @Test func switchDropsStaleCommandsFromTurnHistory() throws {
        var selection = DisplaySwitch()
        let lines = ["inspect", "display 2", "click 50,50", "text wrong screen"]
        #expect(selection.appliedLines(lines) == lines)
        #expect(throws: WorkspaceError.self) { try selection.select(3) }
        #expect(selection.targetIndex == nil)
        try selection.select(2)
        #expect(selection.targetIndex == 1)
        #expect(selection.appliedLines(lines) == ["inspect", "display 2"])
    }

    @Test func openingAnAppInDualScreenModeRequiresAFreshFrame() {
        let selection = DisplaySwitch()
        let lines = ["open Notes", "text stale input", "display 2"]
        #expect(selection.appliedLines(lines, stopAfterOpen: true) == ["open Notes"])
        #expect(selection.appliedLines(lines) == lines)
    }

    @Test func coordinatesStayOnSelectedDisplay() {
        for bounds in [CGRect(x: -1512, y: 0, width: 1512, height: 982),
                       CGRect(x: 80, y: -1080, width: 1920, height: 1080)] {
            let mapper = CoordinateMapper(cgDisplayBounds: bounds)
            for x in [-20.0, 0, 1000, 1020] {
                for y in [-20.0, 0, 1000, 1020] {
                    #expect(bounds.contains(mapper.toScreenPoint(normX: x, normY: y)))
                }
            }
        }
    }

    @Test func bothProvidersKeepDetailBeforeOverviewAndCompactTogether() throws {
        var context = RollingContext(userGoal: "copy", maxRetainedFrames: 1)
        let detail = Data([1])
        let overview = Data([2])
        context.beginTurn(stepNumber: 1, frameMetaText: "first", jpegData: detail)
        context.beginTurn(stepNumber: 2, frameMetaText: "second", jpegData: detail, overview: overview)
        let gemini = try #require(context.buildGeminiContents().last?["parts"] as? [[String: Any]])
        let openAI = try #require(context.buildOpenAIMessages(systemPrompt: "").last?["content"] as? [[String: Any]])
        let expected = [detail, overview].map { $0.base64EncodedString() }
        #expect(gemini.compactMap { ($0["inlineData"] as? [String: String])?["data"] } == expected)
        #expect(openAI.compactMap { ($0["image_url"] as? [String: String])?["url"] } ==
                expected.map { "data:image/jpeg;base64," + $0 })
        context.beginTurn(stepNumber: 3, frameMetaText: "third", jpegData: detail)
        #expect(context.turns[1].overviewBase64 == nil)
        #expect(context.turns[1].jpegBase64 == nil)
        #expect(context.turns[2].overviewBase64 == nil)
    }
}
