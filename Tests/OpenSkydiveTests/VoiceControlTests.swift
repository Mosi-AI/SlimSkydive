import Carbon.HIToolbox
import CoreGraphics
import Testing
import os
@testable import OpenSkydiveCore

@Suite("Voice-controlled desktop input")
struct VoiceControlTests {
    @Test func distinguishesDirectionFromScrollAndCompoundGoals() {
        #expect(DirectionalInput.match("向上。") == .contextual(.up))
        #expect(DirectionalInput.match("往上") == .contextual(.up))
        #expect(DirectionalInput.match("按一下右方向键") == .key(.right))
        #expect(DirectionalInput.match("向上滚动") == .scroll(.up))
        #expect(DirectionalInput.match("press down") == .key(.down))
        #expect(DirectionalInput.match("向上滚动然后点导出") == nil)
        #expect(DirectionalInput.match("向上？") == nil)
        #expect(DirectionalInput.match("帮我玩2048，我说向上你再向上") == .startStepControl)
        #expect(DirectionalInput.match("你自己继续玩") == .resumeAutomaticPlay)
        #expect(LocalReflexRouter.match(goal: "往上") == nil)
    }

    @Test @MainActor func stopPhrasesTakePriorityWithoutMatchingDiscussion() {
        for command in ["先停一下", "停。", "停止当前任务", "别按了", "Stop now!", "停一下，然后向上"] {
            #expect(GeminiLiveSession.isStopCommand(command))
            #expect(GeminiLiveSession.commitDelayMs(command) < 100)
        }
        for command in ["别停", "怎么停止录屏", "关闭自动停止"] {
            #expect(!GeminiLiveSession.isStopCommand(command))
        }
        #expect(GeminiLiveSession.isMeaningfulVoiceCommand("press up"))
        #expect(GeminiLiveSession.commitDelayMs("向上") < 200)
    }

    @Test func partialAndFinalUpdatesDoNotCommitTheSameUtteranceTwice() {
        var utterance = VoiceUtterance()
        _ = utterance.append("向")
        _ = utterance.append("向上")
        let repeatedPartial = utterance.append("向上")
        #expect(!repeatedPartial)
        #expect(utterance.consume() == "向上")
        let lateFinal = utterance.append("向上。")
        #expect(!lateFinal)
        #expect(utterance.consume().isEmpty)
        utterance.speechStarted()
        _ = utterance.append("向")
        _ = utterance.append("上")
        #expect(utterance.consume() == "向上")
    }

    @Test func stoppingWhilePausedInvalidatesOldInputAndUnblocksNewInput() async throws {
        let posted = OSAllocatedUnfairLock(initialState: [CGEventType]())
        let executor = ActionExecutor(eventSink: { event in
            let type = event.type
            posted.withLock { $0.append(type) }
        })
        let oldGeneration = executor.generation
        executor.setSpeechPaused(true)
        let mapper = CoordinateMapper(cgDisplayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let pending = Task { try await executor.execute(.pressKey("up"), mapper: mapper, expectedGeneration: oldGeneration) }
        let nextGeneration = executor.advanceGenerationAndRelease()
        executor.setSpeechPaused(false)

        await #expect(throws: ActionExecutorError.staleGeneration) { try await pending.value }
        #expect(posted.withLock { $0.isEmpty })
        try await executor.waitForSpeechPause(expectedGeneration: nextGeneration)
    }

    @Test func aDirectionKeySendsExactlyOneDownAndOneUp() async throws {
        struct KeyEvent: Equatable {
            let type: CGEventType
            let key: Int64
        }
        let posted = OSAllocatedUnfairLock(initialState: [KeyEvent]())
        let executor = ActionExecutor(eventSink: { event in
            let key = KeyEvent(type: event.type, key: event.getIntegerValueField(.keyboardEventKeycode))
            posted.withLock { $0.append(key) }
        })
        let mapper = CoordinateMapper(cgDisplayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900))
        try await executor.execute(.pressKey("up"), mapper: mapper, expectedGeneration: executor.generation)
        #expect(posted.withLock { $0 } == [
            KeyEvent(type: .keyDown, key: Int64(kVK_UpArrow)),
            KeyEvent(type: .keyUp, key: Int64(kVK_UpArrow))
        ])
    }
}
