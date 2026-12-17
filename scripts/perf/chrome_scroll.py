"""Verify page motion from real-time synthetic speech, with and without AX focus."""
import asyncio
from contextlib import nullcontext
from functools import partial
import json
from pathlib import Path
import sys
import tempfile
import time
from unittest.mock import patch

from ax import chrome_test, wait_for
from web_probe import isolated, current
from voice import CACHE, DesktopRuntime, Offline, load_config, speech, trial
from slimskydive.actions import browser_macos as mac
from slimskydive.actions.executor import MacOSExecutor


def run(log, url):
    cfg = load_config("config.toml")
    cfg.agent.auto_capture_screen = cfg.agent.proactive_screen_watch = False
    cfg.context.runs_dir = str(CACHE)
    base = DesktopRuntime(cfg, llm=Offline())
    asyncio.run(base.asr.prewarm())
    launch = partial(chrome_test, url=url, force_ax=False)
    with patch("web_probe.chrome_test", launch), isolated("chrome") as (pid, window):
        def position():
            title = str(mac.attr(window, "Title", ""))
            return int(title.split()[1]) if title.startswith("Scroll ") else None

        wait_for(lambda: position() == 0, 8)
        print("window",mac.attr(window,"Subrole"),"focus",mac.focused_browser()==(pid,window),
              "web area",bool(mac.page(window)),flush=True)
        for fallback in (False, True):
            for text in ("向下滑动", "向上滑动") * 2:
                print("verified",current(pid,window),mac.focused_browser()==(pid,window),bool(mac.visible_browser()),flush=True)
                if not current(pid,window):
                    raise RuntimeError("Lost private window")
                row = dict(text=text, fallback=fallback, ok=False)
                async def send(cmd, elapsed):
                    if (not current(pid, window) or cmd.verb != "browser" or cmd.args["pid"] != pid
                            or cmd.args["text"].rstrip("。") != text
                            or cmd.window != window):
                        raise RuntimeError("Unexpected action or changed focus")
                    result = await MacOSExecutor().execute(cmd, None)
                    row["sent_ms"] = elapsed()
                    if not result.ok:
                        raise RuntimeError(result.error)
                    def changed():
                        y = position()
                        return y > 80 if "下" in text else y == 0
                    wait_for(changed, 2)
                    row.update(ok=True, verified_ms=elapsed())
                    return result

                sample = ("zh","slide",text,"browser","",speech(text,"Tingting"))
                with patch.object(mac, "system_focus", return_value=None) if fallback else nullcontext():
                    data = asyncio.run(trial(base, sample, guarded_action=send))
                row["ok"] &= len(data["actions"]) == 1
                print(json.dumps(row,ensure_ascii=False), file=log, flush=True)
                time.sleep(.3)
    asyncio.run(base.aclose())


if __name__ == "__main__":
    root = Path("results/chrome")
    root.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory() as temp, (root/(sys.argv[1]+".ndjson")).open("x") as log:
        html = Path(temp).resolve()/"scroll.html"
        html.write_text("<title>Scroll 0</title><script>onscroll=()=>document.title='Scroll '+Math.round(scrollY)</script><h1>Test</h1><div style='height:8000px'>Page</div>")
        run(log, html.as_uri())
