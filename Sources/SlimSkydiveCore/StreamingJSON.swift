import Foundation

/// Single string- and escape-aware scanner for streaming and slightly noisy LLM JSON outputs.
public enum StreamingJSON {
    /// Stateful incremental tracker that detects the exact chunk completing the first top-level JSON object `{...}`.
    public struct ObjectBalanceTracker: Sendable {
        private var depth = 0
        private var sawOpen = false
        private var inString = false
        private var escaped = false

        public init() {}

        /// Feeds the next SSE content chunk and returns `true` the instant the first top-level `{...}` closes.
        public mutating func feed(_ chunk: String) -> Bool {
            for ch in chunk {
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        sawOpen = true
                        depth += 1
                    } else if ch == "}" && sawOpen {
                        depth -= 1
                        if depth == 0 {
                            return true
                        }
                    }
                }
            }
            return false
        }
    }

    /// Extracts the first balanced top-level JSON object `{...}` (respecting quoted strings and escapes),
    /// recovering cleanly when a streaming model repeats the same object or emits trailing text.
    public static func firstCompleteObject(in text: String) -> String {
        guard let start = text.firstIndex(of: "{") else { return text }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return text
    }

    /// Extracts the first object `{...}` inside a top-level array property (e.g. `"steps": [{...}, ...]`)
    /// from an incomplete streaming JSON buffer, returning `nil` if the array is empty or not yet closed.
    public static func firstObjectInArray(forKey targetKey: String, from json: String) -> String? {
        guard let valueStart = startIndexOfTopLevelValue(forKey: targetKey, in: json) else { return nil }
        guard json[valueStart] == "[" else { return nil }
        var idx = json.index(after: valueStart)
        var inString = false
        var escaped = false
        var braceDepth = 0
        var objectStart: String.Index?

        while idx < json.endIndex {
            let ch = json[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                idx = json.index(after: idx)
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "]" && braceDepth == 0 {
                return nil
            } else if ch == "{" {
                if braceDepth == 0 { objectStart = idx }
                braceDepth += 1
            } else if ch == "}" && braceDepth > 0 {
                braceDepth -= 1
                if braceDepth == 0, let start = objectStart {
                    return String(json[start...idx])
                }
            }
            idx = json.index(after: idx)
        }
        return nil
    }

    /// Streams a partial string value for a **top-level** key (depth 1 only — never false-matches nested payloads).
    public static func topLevelStringPreview(forKey targetKey: String, in partialJSON: String, maxChars: Int = 160) -> String? {
        guard let valueStart = startIndexOfTopLevelValue(forKey: targetKey, in: partialJSON) else { return nil }
        guard partialJSON[valueStart] == "\"" else { return nil }
        var out = ""
        var escaped = false
        var idx = partialJSON.index(after: valueStart)
        while idx < partialJSON.endIndex {
            let ch = partialJSON[idx]
            if escaped {
                out.append(ch == "n" ? " " : ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                break
            } else {
                out.append(ch)
                if out.count >= maxChars { break }
            }
            idx = partialJSON.index(after: idx)
        }
        let clean = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.count >= 2 ? clean : nil
    }

    /// Finds the start index of a top-level (depth 1) JSON property's value, skipping whitespace after `:`.
    private static func startIndexOfTopLevelValue(forKey targetKey: String, in text: String) -> String.Index? {
        guard let root = text.firstIndex(of: "{") else { return nil }
        var idx = root
        var depth = 0
        var inString = false
        var escaped = false
        var stringStart: String.Index?
        var awaitingValueForKey: String?

        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                    if depth == 1, let s = stringStart {
                        let token = String(text[s..<idx])
                        if awaitingValueForKey == nil {
                            awaitingValueForKey = token
                        } else if awaitingValueForKey == targetKey {
                            return s == text.startIndex ? nil : text.index(before: s)
                        } else {
                            awaitingValueForKey = nil
                        }
                    }
                    stringStart = nil
                }
                idx = text.index(after: idx)
                continue
            }

            if ch == "\"" {
                if depth == 1, awaitingValueForKey == targetKey {
                    return idx
                }
                inString = true
                stringStart = text.index(after: idx)
            } else if ch == ":" && depth == 1 {
                if awaitingValueForKey == targetKey {
                    var vIdx = text.index(after: idx)
                    while vIdx < text.endIndex && text[vIdx].isWhitespace {
                        vIdx = text.index(after: vIdx)
                    }
                    return vIdx < text.endIndex ? vIdx : nil
                }
            } else if ch == "," && depth == 1 {
                awaitingValueForKey = nil
            } else if ch == "{" || ch == "[" {
                if depth == 1, awaitingValueForKey == targetKey {
                    return idx
                }
                depth += 1
            } else if ch == "}" || ch == "]" {
                depth -= 1
                if depth == 0 { return nil }
            }
            idx = text.index(after: idx)
        }
        return nil
    }
}
