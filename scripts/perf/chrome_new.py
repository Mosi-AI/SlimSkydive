"""Replay new-tab requests in an isolated Chrome window and verify one new selection."""
import asyncio
from functools import partial
import json
from pathlib import Path
import sys
import time
from unittest.mock import patch

from ax import chrome_test, wait_for
from web_probe import isolated, current
from voice import CACHE, DesktopRuntime, Offline, load_config, speech, trial
from slimskydive.actions import browser_macos as mac
from slimskydive.actions.browser_intent import browser_request
from slimskydive.actions.executor import MacOSExecutor


async def run(log):
    cfg = load_config("config.toml")
    cfg.agent.auto_capture_screen = cfg.agent.proactive_screen_watch = False
    cfg.context.runs_dir = str(CACHE)
    base = DesktopRuntime(cfg, llm=Offline())
    await base.asr.prewarm()
    launch = partial(chrome_test, url="data:text/html,<title>Tab test</title>", force_ax=False)
    with patch("web_probe.chrome_test", launch), isolated("chrome") as (pid, window):
        def tabs():
            return mac.tab_buttons(window)

        wait_for(lambda: mac.focused_browser() == (pid, window) and len(tabs()) == 1)
        time.sleep(.4)
        for text in ("新建页面", "新建标签页", "新建网页", "打开一个新页面",
                     "新建一个页面", "开个新标签页", "Open a new tab", "新建页面"):
            before = tabs()
            row = dict(text=text, ok=False)

            def added():
                after = tabs()
                return (len(after) == len(before)+1 and after[:-1] == before
                        and bool(mac.attr(after[-1], "Value")) and current(pid, window))

            async def send(cmd, elapsed):
                if (not current(pid, window) or cmd.verb != "browser" or cmd.args["pid"] != pid
                        or cmd.window != window or tabs() != before
                        or browser_request(cmd.args["text"]) != ("new", "")):
                    raise RuntimeError("Unexpected command or changed test window")
                result = await MacOSExecutor().execute(cmd, None)
                row.update(sent_ms=elapsed(), error=result.error)
                if result.ok:
                    wait_for(added, 3)
                    row.update(verified_ms=elapsed(), ok=True)
                return result

            en = text.isascii()
            pcm = speech(text, "Samantha" if en else "Tingting")
            sample = ("en" if en else "zh", "new", text, "browser", "", pcm)
            data = await trial(base, sample, guarded_action=send)
            await asyncio.sleep(.25)
            row.update(transcript=data["transcript"], first_ms=data["dispatch_ms"])
            row["ok"] &= len(data["actions"]) == 1 and added()
            print(json.dumps(row, ensure_ascii=False), file=log, flush=True)
    await base.aclose()


if __name__ == "__main__":
    root = Path("results/chrome")
    root.mkdir(parents=True, exist_ok=True)
    with (root/(sys.argv[1]+".ndjson")).open("x") as log:
        asyncio.run(run(log))
