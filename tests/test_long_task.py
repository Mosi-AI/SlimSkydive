import asyncio
import json
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from slimskydive.actions.board import choose, move, read_tiles, spawned
from slimskydive.actions.workflow_intent import Workflow, match_workflow
from slimskydive.agent.runtime import DesktopRuntime
from slimskydive.api.desktop_session import DesktopSession, MEDIA_HEADER
from slimskydive.audio.asr import MockASR
from slimskydive.config import AppConfig


@pytest.mark.parametrize("text,plan", [
    ("谷歌搜索三星,把搜索到的结果 前5个网站保存到vscode 中新建的一个文档", Workflow("export", 5, "三星")),
    ("谷歌搜索三星。 把前5个网址保存到VS code新文档。", Workflow("export", 5, "三星")),
    ("打开谷歌浏览器。搜索三星电子。把前五个网页的URL放在。VS Code里面新建的一个文件里。", Workflow("export", 5, "三星电子")),
    ("搜索Samsung TV，保存前五个链接到VS Code", Workflow("export", 5, "Samsung TV")),
    ("玩二零四八游戏，连玩十部。", Workflow("2048",10)),
    ("帮我玩2048连续走十步", Workflow("2048",10)),
    ("玩2048游戏", None),
    ("不要玩2048游戏连玩10步", None),
    ("谷歌搜索三星", None),
    ("打开2048走11步", None),
    ("搜索三星把前5个链接保存到VS code再发给朋友", None),
    ("搜索三星把前5个网站保存到桌面", None),
])
def test_intent(text, plan):
    assert match_workflow(text) == plan


def test_board_verification():
    b = (2,2,2,2)+(0,)*12
    assert move(b, "left") == (4,4)+(0,)*14
    assert move(b, "right") == (0,0,4,4)+(0,)*12
    _, after = choose(b)
    assert after != b and sum(b) == sum(after)
    assert not spawned(after, after)
    assert spawned(after, after[:-1]+(4,))
    assert not spawned(after, after[:-1]+(8,))
    assert read_tiles([["tile","tile-2","tile-position-1-1"],["tile","tile-4","tile-position-1-1"],
                       ["tile","tile-4","tile-position-2-1"]]) == (4,4)+(0,)*14


async def session(tmp_path):
    cfg = AppConfig()
    cfg.context.runs_dir = str(tmp_path)
    cfg.vad.backend = "energy"
    cfg.vad.streaming_partial = False
    cfg.agent.proactive_screen_watch = True
    runtime = DesktopRuntime(cfg, asr=MockASR("谷歌搜索三星。"), llm=SimpleNamespace())
    ws = SimpleNamespace(send_text=AsyncMock())
    sess = DesktopSession(ws, runtime)
    sess._start_task = AsyncMock()
    await sess.handle_json(json.dumps({"type":"session.create","data":{"mode":"drive"}}))
    await feed(sess, False)
    sess._toggle_long_task()
    await asyncio.sleep(0)
    return sess


async def feed(sess, voiced):
    pcm = (b"\x00\x40" if voiced else b"\x00\x00") * 14400
    await sess.handle_binary(MEDIA_HEADER.pack(2,0,1)+pcm)
    await asyncio.sleep(0)


def test_pause_and_flush(tmp_path):
    async def go():
        s = await session(tmp_path)
        await feed(s, True)
        await feed(s, False)
        await feed(s, False)
        assert s._long_parts == ["谷歌搜索三星。"]
        s._start_task.assert_not_awaited()
        s.runtime.asr.text = "把前五个网址保存到VS Code。"
        await feed(s, True)
        worker = s._long_worker
        s._toggle_long_task()
        s._toggle_long_task()  # duplicate key during final decode
        await worker
        s._start_task.assert_awaited_once_with("谷歌搜索三星。 把前五个网址保存到VS Code。",source="long_voice")
        assert not s.media_status()["long_recording"]
        await feed(s, True)
        await feed(s, False)
        await asyncio.gather(*s._asr_tasks)
        assert s._start_task.await_args.kwargs["source"] == "voice"
        await s.runtime.aclose()
    asyncio.run(go())


@pytest.mark.parametrize("action",["esc","mute","empty","revoke"])
def test_cancel_or_empty(tmp_path, action):
    async def go():
        s = await session(tmp_path)
        worker = s._long_worker
        if action != "empty":
            await feed(s, True)
            await feed(s, False)
        if action == "esc":
            await s._handle_global_esc(False)
        elif action == "mute":
            await s.handle_json('{"type":"live.stop","data":{}}')
        elif action == "revoke":
            await s.handle_json('{"type":"client.state","data":{"drive_consent":false}}')
        else:
            s._toggle_long_task()
        await asyncio.gather(worker, return_exceptions=True)
        s._start_task.assert_not_awaited()
        assert not s._long_parts and not s.media_status()["long_recording"]
        await s.runtime.aclose()
    asyncio.run(go())


def test_mac_shortcut_filter(monkeypatch):
    """Exercise the event tap with local events only, never type into the user's app."""
    q = pytest.importorskip("Quartz")
    from slimskydive.actions.esc_monitor import GlobalEscMonitor, SYNTHETIC_EVENT_TAG
    callbacks = []
    def create(*args):
        callbacks.append(args[-2])
        return None
    monkeypatch.setattr(q, "CGEventTapCreate", create)

    async def go():
        hits = []
        tap = GlobalEscMonitor(asyncio.get_running_loop(), lambda _: None,
                               on_long_task=lambda: hits.append(True))
        tap.start()
        combo = q.kCGEventFlagMaskAlternate | q.kCGEventFlagMaskControl
        for flags, repeat, tag in [(0,0,0), (combo,1,0), (combo,0,SYNTHETIC_EVENT_TAG),
                                   (combo | q.kCGEventFlagMaskShift,0,0), (combo,0,0)]:
            event = q.CGEventCreateKeyboardEvent(None, 36, True)
            q.CGEventSetFlags(event, flags)
            q.CGEventSetIntegerValueField(event, q.kCGKeyboardEventAutorepeat, repeat)
            q.CGEventSetIntegerValueField(event, q.kCGEventSourceUserData, tag)
            callbacks[0](None, q.kCGEventKeyDown, event, None)
        await asyncio.sleep(0)
        tap.stop()
        assert hits == [True]
    asyncio.run(go())
