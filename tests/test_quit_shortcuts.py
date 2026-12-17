import asyncio
import sys
from types import SimpleNamespace

import pytest

from slimskydive.actions.browser_intent import browser_request, match_browser_action
from slimskydive.actions.executor import _LAUNCH_BUNDLES, MacOSExecutor
from slimskydive.actions.parser import match_app_quit, match_direct_voice_command, match_instant_partial_prep

mac_only = pytest.mark.skipif(sys.platform != "darwin", reason="macOS only")


def test_named_quit_is_distinct_from_close_tab():
    for phrase, name in [("关闭谷歌浏览器", "Google Chrome"), ("退出 Chrome", "Google Chrome"),
                         ("关闭时钟。", "Clock"), ("请帮我关掉日历", "Calendar"),
                         ("Close Safari", "Safari"), ("Quit Calculator", "Calculator")]:
        command = match_direct_voice_command(phrase)
        assert command.verb == "quit_app" and command.args == {"text": name}
        assert name in _LAUNCH_BUNDLES
        assert match_instant_partial_prep(phrase) is None
    for phrase in ("不要关闭时钟", "关闭", "关闭日程", "关闭所有应用", "关闭时钟然后打开日历",
                   "关闭谷歌浏览器的标签页", "Quit Clock and open Calendar", "退出 Safari 吗"):
        assert match_app_quit(phrase) is None
    for phrase in ("关闭当前页", "关闭页面", "关闭标签页", "Close this tab"):
        assert browser_request(phrase) == ("close", "")
        assert match_app_quit(phrase) is None


@mac_only
def test_target_mismatch_and_modal_are_not_actionable(monkeypatch):
    from slimskydive.actions import browser_macos as mac
    actions = []
    monkeypatch.setattr(mac, "_post_key", lambda pid, code, command: actions.append((pid,code,command)))
    monkeypatch.setattr(mac, "_request_chrome_quit", lambda pid: actions.append(("chrome",pid)))
    monkeypatch.setattr(mac, "attr", lambda obj, key, default: default)
    def send(phrase):
        return asyncio.run(MacOSExecutor().execute(match_app_quit(phrase), None))
    target = (42, "window")
    monkeypatch.setattr(mac, "_focused_window", lambda bundles: None)
    assert not send("关闭日历").ok
    for changed in ((42, "new"), (43, "window"), None):
        seq = iter([target, changed])
        monkeypatch.setattr(mac, "_focused_window", lambda bundles: next(seq))
        assert not send("关闭谷歌浏览器").ok
    monkeypatch.setattr(mac, "_focused_window", lambda bundles: target if bundles == ("com.apple.iCal",) else None)
    monkeypatch.setattr(mac, "attr", lambda *args: True)
    assert not send("关闭日历").ok
    assert not actions
    monkeypatch.setattr(mac, "attr", lambda obj, key, default: default)
    assert send("关闭日历").ok
    assert actions == [(42, 12, True)]


@mac_only
def test_close_without_browser_does_not_fall_back_to_vision(monkeypatch):
    from slimskydive.actions import browser_macos as mac
    monkeypatch.setattr(mac, "focused_browser", lambda: None)
    cmd = match_browser_action("关闭页面")
    assert cmd is not None
    assert not asyncio.run(MacOSExecutor().execute(cmd, None)).ok


def test_quit_dry_run_never_sends(monkeypatch):
    from slimskydive.api.desktop_session import _DesktopWireExecutor
    from slimskydive.config import AppConfig
    wire = _DesktopWireExecutor(SimpleNamespace(mode="dry-run", base_runtime=SimpleNamespace(cfg=AppConfig())))
    monkeypatch.setattr(wire._local_macos, "execute", lambda *args: pytest.fail("unexpected command"))
    assert asyncio.run(wire.execute(match_app_quit("关闭时钟"), None)).simulated
