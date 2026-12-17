"""Exercise one-shot tab closure only in an owned disposable Chrome window."""
import asyncio
from functools import partial
import json
from pathlib import Path
import sys
import tempfile
import time
from unittest.mock import patch

from ax import chrome_test, wait_for, application
from web_probe import isolated, current
from voice import CACHE, DesktopRuntime, Offline, load_config, speech, trial
from slimskydive.actions import browser_macos as mac
from slimskydive.actions.browser_intent import browser_request
from slimskydive.actions.executor import MacOSExecutor


def run(log, url):
    cfg = load_config("config.toml")
    cfg.agent.auto_capture_screen = cfg.agent.proactive_screen_watch = False
    cfg.context.runs_dir = str(CACHE)
    base = DesktopRuntime(cfg, llm=Offline())
    asyncio.run(base.asr.prewarm())
    launch = partial(chrome_test, url=url, force_ax=False)
    with patch("web_probe.chrome_test", launch), isolated("chrome") as (pid, window):
        def tabs():
            return mac.tab_buttons(window)

        def add():
            if not current(pid, window):
                raise RuntimeError("Test window lost focus")
            mac.key(pid, window, 17, command=True)
            wait_for(lambda: len(tabs()) == 2 and mac.attr(tabs()[1], "Value"))
            time.sleep(.3)

        def step(text, last=False):
            row = dict(text=text, last=last, ok=False)
            count = 1 if last else 2

            async def send(cmd, elapsed):
                if (not current(pid, window) or cmd.verb != "browser" or cmd.args["pid"] != pid
                        or cmd.window != window or len(tabs()) != count
                        or browser_request(cmd.args["text"]) != ("close", "")):
                    raise RuntimeError("Unexpected command or changed test window")
                result = await MacOSExecutor().execute(cmd, None)
                row.update(sent_ms=elapsed(), error=result.error)
                if result.ok:
                    if last:
                        wait_for(lambda: window not in mac.attr(application(pid), "Windows", ()))
                    else:
                        wait_for(lambda: len(tabs()) == 1 and mac.attr(tabs()[0], "Title") == "Close test")
                    row.update(verified_ms=elapsed(), ok=True)
                return result

            sample = ("zh", "close", text, "browser", "", speech(text, "Tingting"))
            data = asyncio.run(trial(base, sample, guarded_action=send))
            row.update(transcript=data["transcript"], first_ms=data["dispatch_ms"])
            row["ok"] &= len(data["actions"]) == 1
            print(json.dumps(row, ensure_ascii=False), file=log, flush=True)
            if not row["ok"]:
                raise RuntimeError(row)

        wait_for(lambda: len(tabs()) == 1 and mac.attr(tabs()[0], "Title") == "Close test")
        wait_for(lambda: mac.focused_browser() == (pid, window))
        time.sleep(.4)
        assert mac.selected_tab(window) is None
        for phrase in ("关闭页面", "关闭标签页", "关闭当前页", "关闭当前标签页", "关闭标签页", "关闭页面"):
            add()
            step(phrase)
        add()
        if not current(pid, window) or mac.attr(tabs()[0], "Title") != "Close test":
            raise RuntimeError("Test page unavailable")
        mac.AX.AXUIElementPerformAction(tabs()[0], "AXPress")
        wait_for(lambda: mac.attr(tabs()[0], "Value"))
        mac.key(pid, window, 13, command=True)
        wait_for(lambda: len(tabs()) == 1)
        time.sleep(.3)
        step("关闭页面", last=True)
    asyncio.run(base.aclose())


if __name__ == "__main__":
    root = Path("results/chrome")
    root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temp, (root/(sys.argv[1]+".ndjson")).open("x") as log:
        html = Path(temp).resolve() / "close.html"
        html.write_text("<title>Close test</title><h1>Temporary test page</h1>")
        run(log, html.as_uri())
