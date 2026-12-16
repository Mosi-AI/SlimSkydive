import Foundation

public struct ReflexPlan: Sendable, Equatable {
    public let actions: [DSLAction]
    public let summary: String
}

/// Zero-LLM (<5ms) deterministic local reflex router for atomic macOS/browser gestures.
/// Matches ONLY unambiguous single-intent commands (never matching multi-clause queries or questions).
public enum LocalReflexRouter {
    public static func match(goal: String) -> ReflexPlan? {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
            .replacingOccurrences(of: "。", with: "")
            .replacingOccurrences(of: "！", with: "")
            .replacingOccurrences(of: "？", with: "")
            .replacingOccurrences(of: "，", with: "")
            .lowercased()

        guard !normalized.isEmpty else { return nil }

        // Standalone browser names are common in short spoken launch commands.
        if ["google浏览器", "谷歌浏览器", "googlechrome"].contains(normalized.replacingOccurrences(of: " ", with: "")) {
            return ReflexPlan(actions: [.openApp("Google Chrome")], summary: "已打开 Google Chrome")
        }

        // Never intercept questions, reading/summarizing tasks, or multi-clause instructions
        let complexIndicators = [
            "看看", "哪些", "什么", "怎么", "为什么", "总结", "摘要", "引用", "找", "搜", "玩",
            "然后", "并且", "再", "顺便", "第一", "第二", "链接", "文章", "论文"
        ]
        if complexIndicators.contains(where: { normalized.contains($0) }) {
            return nil
        }

        // 1. Instant Scrolling Reflexes
        let scrollDownPhrases: Set<String> = [
            "往下滑", "往下滚", "向下滑", "向下滚", "下滑", "往下拉", "往下", "往下了", "了往下了",
            "往下滑一点", "往下滚一点", "再往下滑", "继续往下滑", "下一页", "scrolldown", "scroll down"
        ]
        if scrollDownPhrases.contains(normalized) {
            return ReflexPlan(actions: [.scroll(dy: -880, dx: 0)], summary: "已向下滚动页面")
        }

        let bigScrollDownPhrases: Set<String> = [
            "多往下滑一点", "大幅往下滑", "快点往下滑", "往下多滑一点"
        ]
        if bigScrollDownPhrases.contains(normalized) {
            return ReflexPlan(actions: [.scroll(dy: -1650, dx: 0)], summary: "已大幅向下滚动页面")
        }

        let scrollUpPhrases: Set<String> = [
            "往上滑", "往上滚", "向上滑", "向上滚", "上滑", "往上拉", "往上",
            "往上滑一点", "往上滚一点", "再往上滑", "上一页", "scrollup", "scroll up"
        ]
        if scrollUpPhrases.contains(normalized) {
            return ReflexPlan(actions: [.scroll(dy: 880, dx: 0)], summary: "已向上滚动页面")
        }

        if ["滑到底", "滚到底", "到底部", "滑到最下面", "拉到底"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "down"])], summary: "已跳至页面底部")
        }

        if ["回到顶部", "滑到顶", "滚到顶", "到顶部", "滑到最上面"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "up"])], summary: "已回到页面顶部")
        }

        // 2. Instant Browser / Window Tab Reflexes
        if ["刷新", "刷新一下", "刷新页面", "重新加载"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "r"])], summary: "已刷新当前页面")
        }
        if ["返回", "后退", "返回上一页", "回退"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "["])], summary: "已返回上一页")
        }
        if ["新建标签页", "开个新标签页", "新标签页", "新建一个页面", "新建网页", "新建一个网页", "新建一个标签页"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "t"])], summary: "已新建标签页")
        }
        if ["关闭标签页", "关掉标签页", "关掉这个标签页", "关闭当前页面", "关闭当前标签页"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "w"])], summary: "已关闭当前标签页")
        }
        if ["上一个标签页", "左边标签页", "切换到左边标签页", "切到左边标签页"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "shift", "["])], summary: "已切换到左侧标签页")
        }
        if ["下一个标签页", "右边标签页", "切换到右边标签页", "切到右边标签页"].contains(normalized) {
            return ReflexPlan(actions: [.hotkey(["cmd", "shift", "]"])], summary: "已切换到右侧标签页")
        }

        // 3. Pure Single App Launch ("打开 Chrome", "打开 QQ 音乐", "打开访达")
        for prefix in ["帮我打开", "请打开", "打开"] {
            if normalized.hasPrefix(prefix) {
                let rawApp = String(normalized.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                guard !rawApp.isEmpty, rawApp.count <= 18 else { return nil }
                let knownApps: [String: String] = [
                    "chrome": "Google Chrome",
                    "chrome浏览器": "Google Chrome",
                    "googlechrome": "Google Chrome",
                    "google chrome": "Google Chrome",
                    "谷歌浏览器": "Google Chrome",
                    "google 浏览器": "Google Chrome",
                    "google浏览器": "Google Chrome",
                    "safari": "Safari",
                    "safari浏览器": "Safari",
                    "qq音乐": "QQ音乐",
                    "qq 音乐": "QQ音乐",
                    "qqmusic": "QQ音乐",
                    "微信": "WeChat",
                    "wechat": "WeChat",
                    "访达": "Finder",
                    "finder": "Finder",
                    "系统设置": "System Settings",
                    "终端": "Terminal",
                    "appstore": "App Store",
                    "app store": "App Store"
                ]
                if let canonical = knownApps[rawApp] {
                    return ReflexPlan(actions: [.openApp(canonical)], summary: "已打开 \(canonical)")
                }
            }
        }

        return nil
    }
}
