import Foundation

/// Keeps tentative transcription separate from the command already delivered for this turn.
struct VoiceUtterance {
    private(set) var text = ""
    private(set) var consumed = false

    mutating func speechStarted() {
        if consumed { reset() }
    }

    @discardableResult
    mutating func append(_ piece: String) -> Bool {
        guard !consumed, !piece.isEmpty, piece != text else { return false }
        // Some relays repeat the full partial instead of sending a delta.
        if !text.isEmpty, piece.hasPrefix(text) {
            text = piece
        } else {
            text += piece
        }
        return true
    }

    mutating func consume() -> String {
        guard !consumed else { return "" }
        consumed = true
        let result = text
        text = ""
        return result
    }

    mutating func reset() {
        text = ""
        consumed = false
    }
}
