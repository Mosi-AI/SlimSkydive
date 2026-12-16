import Foundation

public enum MouseButtonKind: String, Sendable, Equatable {
    case left
    case right
    case middle
}

/// Compact line-based GUI primitives modeled after Skydive's low-token command syntax.
public enum DSLAction: Sendable, Equatable {
    case moveAbsolute(x: Double, y: Double)
    case moveRelative(dx: Double, dy: Double)
    case click(x: Double?, y: Double?, button: MouseButtonKind, count: Int)
    case dragTo(x: Double, y: Double)
    case scroll(dy: Int, dx: Int, x: Double? = nil, y: Double? = nil)
    /// On-demand Accessibility UI tree query (`inspect` or `inspect X,Y`).
    case inspect(x: Double? = nil, y: Double? = nil)
    /// Streaming text typing chunk (`skydive-instant-typing` equivalent).
    case typeDelta(String)
    /// Marks completion of a streaming `text ...` line.
    case typeLineFinished
    case pressKey(String)
    case hotkey([String])
    case selectDisplay(Int?)
    case openApp(String)
    case wait(milliseconds: Int)
    case done(summary: String)
    case ask(question: String)
}

/// Incremental streaming parser that emits actions line-by-line as SSE chunks arrive,
/// and emits `.typeDelta` character-by-character as soon as `text ` is recognized!
public struct StreamingDSLParser: Sendable {
    private var lineBuffer: String = ""
    private var isStreamingTextLine: Bool = false
    private var pendingDoneLines: [String]? = nil
    private var streamedLines: [String] = []

    public init() {}

    /// All raw non-empty lines parsed so far (used for compact RollingContext history).
    public var completedLines: [String] { streamedLines }

    /// Feeds a new text chunk from the model SSE stream and returns any ready actions immediately.
    public mutating func feed(_ chunk: String) -> [DSLAction] {
        guard !chunk.isEmpty else { return [] }
        var emitted: [DSLAction] = []

        for ch in chunk {
            if ch == "\r" { continue }
            if ch == "\n" {
                let finishedLine = lineBuffer
                lineBuffer.removeAll(keepingCapacity: true)
                if isStreamingTextLine {
                    isStreamingTextLine = false
                    let trimmed = finishedLine.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty { streamedLines.append(trimmed) }
                    emitted.append(.typeLineFinished)
                } else if pendingDoneLines != nil {
                    let trimmed = finishedLine.trimmingCharacters(in: .whitespaces)
                    if !trimmed.hasPrefix("```") {
                        pendingDoneLines?.append(trimmed)
                        if !trimmed.isEmpty { streamedLines.append(trimmed) }
                    }
                } else if let action = Self.parseCompleteLine(finishedLine) {
                    streamedLines.append(finishedLine.trimmingCharacters(in: .whitespaces))
                    if case .done(let firstSummary) = action {
                        pendingDoneLines = firstSummary.isEmpty ? [] : [firstSummary]
                    } else {
                        emitted.append(action)
                    }
                }
                continue
            }

            lineBuffer.append(ch)

            if isStreamingTextLine {
                emitted.append(.typeDelta(String(ch)))
            } else if pendingDoneLines == nil {
                // Check if the buffer just became a `text ` prefix (ignoring leading spaces)
                let leadingTrimmed = lineBuffer.drop(while: { $0 == " " || $0 == "\t" })
                if leadingTrimmed.lowercased() == "text " {
                    isStreamingTextLine = true
                }
            }
        }

        return emitted
    }

    /// Flushes any trailing command or multi-line `done` summary when the SSE stream closes.
    public mutating func finish() -> [DSLAction] {
        defer {
            lineBuffer.removeAll()
            isStreamingTextLine = false
            pendingDoneLines = nil
        }
        if var doneLines = pendingDoneLines {
            let trimmed = lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !trimmed.hasPrefix("```") {
                doneLines.append(trimmed)
                streamedLines.append(trimmed)
            }
            let fullSummary = Self.stripQuotes(doneLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
            return [.done(summary: fullSummary)]
        }
        guard !lineBuffer.isEmpty else { return [] }
        if isStreamingTextLine {
            let trimmed = lineBuffer.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { streamedLines.append(trimmed) }
            return [.typeLineFinished]
        }
        if let action = Self.parseCompleteLine(lineBuffer) {
            streamedLines.append(lineBuffer.trimmingCharacters(in: .whitespaces))
            return [action]
        }
        return []
    }

    /// Parses a single complete non-streaming DSL line.
    public static func parseCompleteLine(_ rawLine: String) -> DSLAction? {
        var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        if line.hasPrefix("```") || line.hasPrefix("#") || line.hasPrefix("//") {
            return nil
        }
        // Strip accidental bullet prefix like "- move 100,200"
        if line.hasPrefix("- ") {
            line.removeFirst(2)
            line = line.trimmingCharacters(in: .whitespaces)
        }

        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let headSub = parts.first else { return nil }
        let verb = headSub.lowercased()
        let arg = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""

        switch verb {
        case "display": return .selectDisplay(Int(arg))
        case "move":
            guard let (v1, v2, isRel) = parsePair(arg) else { return nil }
            return isRel ? .moveRelative(dx: v1, dy: v2) : .moveAbsolute(x: v1, y: v2)

        case "click":
            if arg.isEmpty { return .click(x: nil, y: nil, button: .left, count: 1) }
            // Check if model passed coordinates directly, e.g. `click 480, 390` or `click 480,390 right`
            let tokens = arg.lowercased().split(separator: " ").map(String.init)
            let btn = tokens.compactMap(MouseButtonKind.init(rawValue:)).first ?? .left
            let isDouble = tokens.contains("double")
            if case let (cx, cy, false)? = parsePair(arg) {
                return .click(x: cx, y: cy, button: btn, count: isDouble ? 2 : 1)
            }
            let count = tokens.compactMap(Int.init).filter({ $0 <= 3 }).first ?? (isDouble ? 2 : 1)
            return .click(x: nil, y: nil, button: btn, count: max(1, min(count, 3)))

        case "double_click", "doubleclick", "dblclick":
            if case let (cx, cy, false)? = parsePair(arg) {
                return .click(x: cx, y: cy, button: .left, count: 2)
            }
            return .click(x: nil, y: nil, button: .left, count: 2)

        case "right_click", "rightclick":
            if case let (cx, cy, false)? = parsePair(arg) {
                return .click(x: cx, y: cy, button: .right, count: 1)
            }
            return .click(x: nil, y: nil, button: .right, count: 1)

        case "drag":
            guard let (x, y, _) = parsePair(arg) else { return nil }
            return .dragTo(x: x, y: y)

        case "scroll":
            let lowerArg = arg.lowercased()
            if lowerArg.hasPrefix("down") {
                let amt = lowerArg.dropFirst(4).trimmingCharacters(in: .whitespaces)
                let mag = abs(Int(amt) ?? 650)
                return .scroll(dy: -mag, dx: 0, x: nil, y: nil)
            }
            if lowerArg.hasPrefix("up") {
                let amt = lowerArg.dropFirst(2).trimmingCharacters(in: .whitespaces)
                let mag = abs(Int(amt) ?? 650)
                return .scroll(dy: mag, dx: 0, x: nil, y: nil)
            }
            let nums = arg.split(whereSeparator: { $0 == "," || $0 == " " })
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard let dy = nums.first.flatMap({ Int($0) }) else { return nil }
            let dx = nums.count > 1 ? (Int(nums[1]) ?? 0) : 0
            if nums.count >= 4, let tx = Double(nums[2]), let ty = Double(nums[3]) {
                return .scroll(dy: dy, dx: dx, x: tx, y: ty)
            }
            return .scroll(dy: dy, dx: dx, x: nil, y: nil)

        case "inspect":
            if arg.isEmpty {
                return .inspect(x: nil, y: nil)
            }
            if let (ix, iy, _) = parsePair(arg) {
                return .inspect(x: ix, y: iy)
            }
            return .inspect(x: nil, y: nil)

        case "text":
            guard !arg.isEmpty else { return nil }
            return .typeDelta(arg)

        case "press", "key":
            guard !arg.isEmpty else { return nil }
            return .pressKey(arg.lowercased())

        case "hotkey", "shortcut":
            let combo = arg
                .lowercased()
                .replacingOccurrences(of: " ", with: "")
                .split(separator: "+")
                .map(String.init)
                .filter { !$0.isEmpty }
            guard !combo.isEmpty else { return nil }
            return .hotkey(combo)

        case "open", "open_app", "launch":
            let appName = stripQuotes(arg).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appName.isEmpty else { return nil }
            return .openApp(appName)

        case "wait", "sleep":
            let ms = Int(arg.replacingOccurrences(of: "ms", with: "").trimmingCharacters(in: .whitespaces)) ?? 200
            return .wait(milliseconds: max(0, min(ms, 5000)))

        case "done", "finish":
            return .done(summary: stripQuotes(arg))

        case "ask", "confirm":
            return .ask(question: stripQuotes(arg))

        default:
            return nil
        }
    }

    private static func parsePair(_ text: String) -> (Double, Double, Bool)? {
        let cleaned = text.replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
        let items = cleaned.split(whereSeparator: { $0 == "," || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard items.count >= 2,
              let a = Double(items[0]),
              let b = Double(items[1]) else {
            return nil
        }
        let isRelative = items[0].hasPrefix("+") || items[0].hasPrefix("-")
            || items[1].hasPrefix("+") || items[1].hasPrefix("-")
        return (a, b, isRelative)
    }

    private static func stripQuotes(_ s: String) -> String {
        var out = s
        if (out.hasPrefix("\"") && out.hasSuffix("\"")) || (out.hasPrefix("'") && out.hasSuffix("'")) {
            if out.count >= 2 {
                out.removeFirst()
                out.removeLast()
            }
        }
        return out
    }
}
