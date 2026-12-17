from slimskydive.actions.browser_intent import search_url, result_index


def test_scope_query():
    assert search_url("用谷歌搜索 C++") == "https://www.google.com/search?q=C%2B%2B"
    assert search_url("Search Google for blue whales.") == "https://www.google.com/search?q=blue+whales"
    assert search_url("在B站搜索猫") == "https://search.bilibili.com/all?keyword=%E7%8C%AB"
    for goal in ("不要谷歌搜索猫", "谷歌搜索", "谷歌搜索猫然后打开网页", "Search Google for X and click the link"):
        assert search_url(goal) is None


def test_scope_result():
    assert result_index("点击第一个搜索结果。") == 0
    assert result_index("Open the second search result.") == 1
    assert result_index("打开第三条结果") == 2
    assert result_index("不要点击第一个结果") is None
    assert result_index("打开第二个结果然后下载") is None


def test_page_back_bound_to_browser(monkeypatch):
    import sys
    import pytest
    if sys.platform != "darwin":
        pytest.skip("macOS only")
    from slimskydive.actions import browser_macos as mac
    from slimskydive.actions.browser_intent import match_browser_action

    sent = []
    monkeypatch.setattr(mac, "key", lambda *args, **kwargs: sent.append((args, kwargs)))
    monkeypatch.setattr(mac, "focused_browser", lambda: None)
    assert match_browser_action("Go back") is None
    monkeypatch.setattr(mac, "focused_browser", lambda: (42, "window"))
    assert match_browser_action("Go back to work") is None
    cmd = match_browser_action("返回上一页")
    mac.execute(**cmd.args)
    assert sent == [((42, "window", 33), {"command": True})]
    monkeypatch.setattr(mac, "focused_browser", lambda: (17, "changed"))
    with pytest.raises(RuntimeError):
        mac.execute(**cmd.args)
    assert len(sent) == 1


def test_chrome_command_corpus():
    import json
    from pathlib import Path
    from slimskydive.actions.browser_intent import browser_request
    cases = Path(__file__).parents[1] / "scripts/perf/chrome_cases.json"
    for phrase, expected in json.loads(cases.read_text()):
        request = browser_request(phrase)
        assert (request[0] if request else "reject") == expected, phrase
    assert browser_request("点击 I C C V。") == ("venue", "ICCV")
    assert browser_request("Click CVPR.") == ("venue", "CVPR")
    assert browser_request("打开 I C C V。") == ("venue", "ICCV")
    assert browser_request("点一下第3个链接") == ("result", "2")
    assert search_url("帮我搜一下 C++") == "https://www.google.com/search?q=C%2B%2B"
    for phrase in ("点击 A", "点击付款", "点击第一个结果然后删除", "别关闭当前页",
                   "关闭所有标签页", "返回首页", "不要前进", "点击确认", "关闭当前页吗"):
        assert browser_request(phrase) is None, phrase


def test_tab_close_requires_unchanged_window_and_selection(monkeypatch):
    import sys
    import pytest
    if sys.platform != "darwin":
        pytest.skip("macOS only")
    from slimskydive.actions import browser_macos as mac
    from slimskydive.actions.browser_intent import match_browser_action
    sent = []
    monkeypatch.setattr(mac, "key", lambda *a, **kw: sent.append(a))
    monkeypatch.setattr(mac, "focused_browser", lambda: (1,"private"))
    monkeypatch.setattr(mac, "selected_tab", lambda w: "tab1")
    command = match_browser_action("关闭当前页")
    def send():
        mac.execute(**command.args, window=command.window, element=command.element)
    monkeypatch.setattr(mac, "focused_browser", lambda: (1,"other"))
    with pytest.raises(RuntimeError):
        send()
    monkeypatch.setattr(mac, "focused_browser", lambda: (1,"private"))
    for selected in [None, "tab2"]:
        monkeypatch.setattr(mac, "selected_tab", lambda w: selected)
        with pytest.raises(RuntimeError):
            send()
    assert not sent
    monkeypatch.setattr(mac, "selected_tab", lambda w: "tab1")
    send()
    assert sent == [(1, "private", 13)]


def test_navigation_and_link_aliases():
    from slimskydive.actions.browser_intent import browser_request

    assert browser_request("回到") is None
    assert browser_request("点击返回") == ("back", "")
    assert browser_request("点前进") == ("forward", "")
    assert browser_request("退回上一页") == ("back", "")
    assert browser_request("上一个标签也") == ("prev", "")
    assert browser_request("关闭当前标签也") is None
    assert browser_request("Click about Open Review.") == ("link", "aboutopenreview")


def test_link_ambiguity_and_venue_identity(monkeypatch):
    import sys
    import pytest
    if sys.platform != "darwin":
        pytest.skip("macOS only")
    from slimskydive.actions import browser_macos as mac
    nodes = {
        "page": {"URL": "https://openreview.net/", "LinkUIElements": ["a", "b"]},
        "a": {"Title": "CVPR", "URL": "https://openreview.net/group?id=other/CVPR"},
        "b": {"Title": "CVPR", "URL": "https://openreview.net/group?id=thecvf.com/CVPR"},
    }
    monkeypatch.setattr(mac, "page", lambda w: "page")
    monkeypatch.setattr(mac, "attr", lambda n, k, default=None: nodes[n].get(k, default))
    assert mac.find_target(None, "link", "cvpr") is None
    assert mac.find_target(None, "venue", "CVPR") == "b"
    nodes["b"]["URL"] = "https://openreview.net.example.org/group?id=thecvf.com/CVPR"
    assert mac.find_target(None, "venue", "CVPR") is None


def test_scroll_and_game_keys(monkeypatch):
    import sys
    import pytest
    if sys.platform != "darwin":
        pytest.skip("macOS only")
    from slimskydive.actions import browser_macos as mac
    sent = []
    monkeypatch.setattr(mac, "key", lambda pid, window, code: sent.append(code))
    monkeypatch.setattr(mac, "focused_browser", lambda: (42, "window"))
    monkeypatch.setattr(mac, "page", lambda w: "page")
    for host in ("www.google.com", "play2048.co"):
        monkeypatch.setattr(mac, "attr", lambda *args: f"https://{host}/")
        mac.execute("向上滑动", 42)
        mac.execute("向下滑动", 42)
    assert sent == [116, 121, 126, 125]


def test_focus_fallback_requires_verified_browser(monkeypatch):
    import sys
    import pytest
    if sys.platform != "darwin":
        pytest.skip("macOS only")
    from slimskydive.actions import browser_macos as mac
    monkeypatch.setattr(mac, "system_focus", lambda: None)
    monkeypatch.setattr(mac, "visible_browser", lambda: None)
    assert mac.focused_browser() is None
    monkeypatch.setattr(mac, "visible_browser", lambda: "browser")
    monkeypatch.setattr(mac.AX, "AXUIElementGetPid", lambda app, _: (0, 42))
    class App:
        @staticmethod
        def bundleIdentifier():
            return "com.google.Chrome"
        @staticmethod
        def runningApplicationWithProcessIdentifier_(pid):
            return App()
    monkeypatch.setattr(mac.AppKit, "NSRunningApplication", App)
    attrs = {"FocusedWindow": "window", "Subrole": "AXStandardWindow"}
    monkeypatch.setattr(mac, "attr", lambda obj, key: attrs[key])
    assert mac.focused_browser() == (42, "window")
    attrs["Subrole"] = "AXDialog"
    assert mac.focused_browser() is None


def test_short_close_phrases():
    from slimskydive.actions.browser_intent import browser_request
    for phrase in ("关闭标签页", "关闭页面。", "关掉这个页面", "关闭网页", "关闭当前页", "Close tab."):
        assert browser_request(phrase) == ("close", "")
    for phrase in ("关闭", "关闭所有标签页", "不要关闭页面", "关闭标签页然后搜索", "关闭页面吗", "关闭标签也"):
        assert browser_request(phrase) is None


def test_only_last_blank_tab_can_close(monkeypatch):
    import sys
    import pytest
    if sys.platform != "darwin":
        pytest.skip("macOS only")
    from slimskydive.actions import browser_macos as mac
    monkeypatch.setattr(mac, "tab_buttons", lambda window: ["tab"])
    nodes = {
        "tab": {"Value": True, "Title": "New Tab"},
        "window": {"Children": ["toolbar"]},
        "toolbar": {"Role": "AXToolbar", "Children": ["field"]},
        "field": {"Role": "AXTextField", "Description": "Address and search bar", "Value": ""},
    }
    monkeypatch.setattr(mac, "attr", lambda n,k,default=None: nodes[n].get(k,default))
    assert mac.selected_tab("window") == "tab"
    nodes["tab"]["Title"] = "新的无痕式标签页 - 内存用量 - 20.8 MB"
    assert mac.selected_tab("window") == "tab"
    nodes["field"]["Value"] = "example.com"
    assert mac.selected_tab("window") is None
    nodes["field"]["Value"] = ""
    nodes["tab"]["Title"] = "Document"
    assert mac.selected_tab("window") is None


def test_new_page_aliases():
    from slimskydive.actions.browser_intent import browser_request
    for text in ("新建页面。", "新建网页", "新建一个页面", "新建标签液",
                 "新建标签也", "打开一个新页面", "开个新标签页", "Open a new tab."):
        assert browser_request(text) == ("new", ""), text
    for text in ("新建测试页", "打开页面", "新建窗口", "新建页面然后搜索三星",
                 "不要新建页面", "新建两个页面", "关闭标签液", "点击新建页面"):
        assert browser_request(text) != ("new", ""), text
