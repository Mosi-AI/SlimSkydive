import Foundation
import Testing
@testable import OpenSkydiveCore

@MainActor
@Suite("Voice endpoint submission")
struct VoiceSubmissionTests {
    @Test func englishQuestionsSubmitOnceWithTheirOriginalText() {
        let session = GeminiLiveSession()
        var commands: [String] = []
        session.onVoiceCommandCommitted = { commands.append($0) }
        let questions = ["Can you see the game in the browser", "Okay, can you see the game in the browser",
                         "Um can you see the game in the browser", "What's on my screen?"]
        for text in questions {
            session.commitFinalTranscript(text)
            #expect(session.finalTranscript == text)
            #expect(session.liveUserTranscript.isEmpty)
        }
        #expect(commands == questions)
    }

    @Test func jevReadsBooleansAndProbabilities() throws {
        for (value, expected) in [("true", true), ("false", false), ("0.89", true), ("0.13", false), ("0.5", true)] {
            let data = Data(#"{"answers":{"execute":{"type":"noul","noul":VALUE}}}"#.replacingOccurrences(of: "VALUE", with: value).utf8)
            #expect(try JevVoiceGate.allows(data) == expected)
        }
        #expect(throws: JevVoiceGate.Failure.self) {
            try JevVoiceGate.allows(Data(#"{"answers":{}}"#.utf8))
        }
    }

    @Test func jevReplacesEnglishWhitelistAndRejectsFalseAndErrors() async {
        let session = GeminiLiveSession()
        let request = "Use Google to search twenty forty eight"
        var decisions: [String] = []
        var commands: [String] = []
        var messages: [String] = []
        session.onVoiceCommandCommitted = { commands.append($0) }
        session.onLogEvent = { messages.append($0) }
        session.gateMode = .jev
        session.decideWithJev = { text in
            decisions.append(text)
            if text == "error" { throw JevVoiceGate.Failure.invalidAnswer }
            return text == request
        }
        for text in [request, "嗯", "error"] { session.commitFinalTranscript(text) }
        let deadline = ContinuousClock.now + .seconds(2)
        while decisions.count < 3 && ContinuousClock.now < deadline { await Task.yield() }
        #expect(decisions == [request, "嗯", "error"])
        #expect(commands == [request])
        #expect(messages.contains { $0.contains("判定失败") })
    }

    @Test func fillerAndIncompleteRequestsDoNotStartTasks() {
        let session = GeminiLiveSession()
        var commands: [String] = []
        var messages: [String] = []
        session.onVoiceCommandCommitted = { commands.append($0) }
        session.onLogEvent = { messages.append($0) }
        for text in ["Okay", "Um, can you", "two of which are", "帮我打开"] {
            session.commitFinalTranscript(text)
        }
        #expect(commands.isEmpty)
        #expect(messages.count == 4 && messages.allSatisfy { $0.contains("未提交任务") })
    }
}
