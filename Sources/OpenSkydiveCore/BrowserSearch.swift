import Foundation

/// Only confirm a single search after the model actually submitted the requested text.
/// Multi-step goals, non-browser actions and uncertain results stay in the visual loop.
struct BrowserSearch {
    let query: String

    init?(goal: String, lines: [String]) {
        let steps = lines.filter { !$0.hasPrefix("wait ") }
        guard steps.count == 3, ["hotkey cmd+l", "hotkey cmd+t"].contains(steps[0]),
              steps[1].hasPrefix("text "), steps[2] == "press return" else { return nil }
        let requested = goal.trimmingCharacters(in: CharacterSet(charactersIn: "。！").union(.whitespacesAndNewlines))
        let parts = requested.components(separatedBy: "搜索")
        guard parts.count == 2 else { return nil }
        let prefix = parts[0].lowercased().replacingOccurrences(of: " ", with: "")
        let newTab = ["新建网页", "新建页面", "新建标签页", "新建一个页面", "新建一个标签页", "在新标签页"]
        if newTab.contains(prefix) {
            guard steps[0] == "hotkey cmd+t" else { return nil }
        } else {
            guard ["", "帮我", "请", "在浏览器", "在当前浏览器", "在当前页面", "在当前页", "在当前谷歌浏览器", "在谷歌浏览器", "在chrome"].contains(prefix) else { return nil }
            if prefix.contains("当前") && steps[0] != "hotkey cmd+l" { return nil }
        }
        query = parts[1].trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, String(steps[1].dropFirst(5)).lowercased() == query.lowercased() else { return nil }
    }

    func matches(title: String) -> Bool {
        let expected = query.lowercased()
        return [" - google 搜索", " - google search", " - 搜索", " - search", "_百度搜索"].contains {
            title.lowercased() == expected + $0
        }
    }
}
