import asyncio
import json

import pytest

from slimskydive.agent.runtime import DesktopRuntime
from slimskydive.agent.visual import decode
from slimskydive.actions.executor import CallbackExecutor
from slimskydive.audio.asr import MockASR
from slimskydive.config import AppConfig
from slimskydive.types import ActionResult, ScreenFrame


class Model:
    last_ttft_ms = 10

    def __init__(self, replies):
        self.replies = iter(replies)
        self.requests = []

    async def stream_fast_action(self, messages):
        self.requests.append(messages)
        raw = next(self.replies)
        yield raw[:8]
        yield raw[8:]


def decision(action):
    return json.dumps({"note":"current observation", "action":action})


def setup_runtime(tmp_path, replies):
    cfg = AppConfig()
    cfg.agent.post_action_settle_ms = 0
    cfg.agent.dry_run = False
    cfg.context.runs_dir = str(tmp_path)
    log = []
    llm = Model(replies)

    def capture(seq):
        frame = ScreenFrame(f"screen{seq}".encode(), 600, 400, seq)
        log.append(("capture", frame.seq))
        return frame

    async def send(command, frame):
        assert len(llm.requests) == frame.seq
        assert llm.requests[-1][-1]["content"][-1]["image_url"]["url"] == frame.data_url()
        log.append((command.raw, frame.seq))
        return ActionResult(command)

    runtime = DesktopRuntime(cfg, llm=llm, frame_provider=capture, executor=CallbackExecutor(send), asr=MockASR())
    return runtime, log


@pytest.mark.parametrize("goal", ["玩2048游戏，连玩十步", "谷歌搜索三星，翻到最下面打开第二页，打开第二页的第一个网站", "打开谷歌浏览器", "向下滑动"])
def test_only_model_decides(tmp_path, goal):
    async def go():
        rt, log = setup_runtime(tmp_path, map(decision, ["click 11 12", "press up", "done verified"]))
        result = await rt.submit_text(goal, source="long_voice")
        assert log == [("capture",1), ("click 11 12",1), ("capture",2), ("press up",2), ("capture",3)]
        assert result["status"] == "completed"
        assert len(rt.llm.requests) == 3
        events = [json.loads(line) for line in rt.history.events_path.read_text().splitlines()]
        assert [e["frame_seq"] for e in events if e["kind"]=="visual_decision"] == [1,2,3]
        await rt.aclose()
    asyncio.run(go())


def test_reject_multiple_actions_or_stale_image(tmp_path):
    async def go():
        rt, log = setup_runtime(tmp_path, [decision("press up")+decision("press down"),
                                          decision("press up\npress down"), decision("blocked unavailable")])
        result = await rt.submit_text("hello",source="long_voice")
        assert result["status"] == "blocked"
        assert log == [("capture",1), ("capture",2), ("capture",3)]
        rt._frame_provider = lambda seq: rt.latest_frame
        result = await rt.submit_text("retry",source="long_voice")
        assert result["status"] == "error" and len(rt.llm.requests)==3
        await rt.aclose()
    asyncio.run(go())


@pytest.mark.parametrize("action",["browser search", "run_bash ls", "open_url file:///tmp", "press up down",
                                    "click 600 100", "hotkey cmd+a cmd+c", "click 5 9; press up"])
def test_no_bulk_or_hidden_commands(action):
    with pytest.raises(ValueError):
        decode(decision(action),ScreenFrame(b"x",600,400),"pixel")


def test_unchanged_click_requires_new_decision(tmp_path):
    async def go():
        rt, log = setup_runtime(tmp_path, map(decision, ["click 20 10", "click 20 10", "click 50 10", "done ok"]))
        rt._frame_provider = lambda seq: ScreenFrame(b"unchanged", 600, 400, seq)
        await rt.submit_text("open the selected item", source="long_voice")
        assert log == [("click 20 10", 1), ("click 50 10", 3)]
        assert len(rt.llm.requests) == 4
        await rt.aclose()
    asyncio.run(go())


def test_magnified_coordinates_are_model_selected():
    from io import BytesIO
    from PIL import Image
    from slimskydive.agent.visual import click_detail
    def frame(color):
        buf = BytesIO()
        Image.new("RGB", (800,600), color).save(buf, "JPEG")
        return ScreenFrame(buf.getvalue(), 800,600,1)
    screen = frame("white")
    _, click = decode(decision("click 460 450"), screen, "pixel")
    detail = click_detail(screen, screen, click, "pixel")
    assert detail[:2] == (280,350)
    _, cmd = decode(decision("detail_click 300 150"), screen, "pixel", detail)
    assert cmd.raw == "click 380 400"
    assert click_detail(frame("black"), screen, click, "pixel") is None
    with pytest.raises(ValueError):
        decode(decision("detail_click 350 650"), screen, "pixel", detail)
    with pytest.raises(ValueError):
        decode(decision("detail_click 300 150"), screen, "pixel")


def test_visual_facts_survive_app_switch(tmp_path):
    async def go():
        prices = "Alpha €18.99\nBeta €25\nGamma €12"
        rt, log = setup_runtime(tmp_path, [
            json.dumps({"note": prices, "action": "open_app Visual Studio Code"}),
            decision("hotkey cmd+n"), decision("type " + prices), decision("done verified")
        ])
        result = await rt.submit_text("把前三个商品的价格写进新文档", source="long_voice")
        assert result["status"] == "completed"
        assert ("type " + prices, 3) in log
        context = rt.llm.requests[2][-1]["content"][0]["text"]
        assert json.dumps(prices, ensure_ascii=False) in context
        assert len(rt.llm.requests) == 4
        await rt.aclose()
    asyncio.run(go())
