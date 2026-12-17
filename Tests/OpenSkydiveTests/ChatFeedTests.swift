import Foundation
import Testing
@testable import OpenSkydiveCore

@MainActor
@Suite("Chat sidebar")
struct ChatFeedTests {
    @Test func streamingAndToolReceipts() {
        let feed = ChatFeed()
        let id = UUID()
        feed.prompt("输入 hello", voice: true)
        feed.response("text he", id: id, step: 1)
        feed.tool(.typeDelta("he"))
        feed.response("llo\ndone", id: id, step: 1)
        feed.tool(.typeDelta("llo"))
        feed.tool(.typeLineFinished)
        feed.tool(.done(summary: "ok"))
        #expect(feed.entries.map(\.role) == [.voice, .model, .tool])
        #expect(feed.entries.map(\.text) == ["输入 hello", "text hello\ndone", "输入 · hello"])
        feed.response("inspect", id: UUID(), step: 2)
        #expect(feed.entries.last?.title.contains("2") == true)
        feed.reset()
        #expect(feed.entries.isEmpty)
    }
}
