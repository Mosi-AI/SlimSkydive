"""Replay speech against disposable processes only; never quit a pre-existing app."""
import asyncio
import json
import os
from pathlib import Path
import subprocess
import sys
from unittest.mock import patch

from ax import wait_for
from web_probe import isolated, current
from voice import CACHE, DesktopRuntime, Offline, load_config, speech, trial
from slimskydive.actions import browser_macos as mac
from slimskydive.actions.executor import _LAUNCH_BUNDLES, MacOSExecutor


async def run(log):
    cfg = load_config("config.toml")
    cfg.agent.auto_capture_screen = cfg.agent.proactive_screen_watch = False
    cfg.context.runs_dir = str(CACHE)
    base = DesktopRuntime(cfg, llm=Offline())
    await base.asr.prewarm()

    async def attempt(text, name, pid, ended):
        row = dict(text=text, ok=False)
        bundle = _LAUNCH_BUNDLES[name]
        def ready():
            target = mac._focused_window((bundle,))
            return target and target[0] == pid
        original = mac._post_key

        def guard(actual, code, **kwargs):
            if actual != pid or code != 12 or not kwargs.get("command") or not ready():
                raise RuntimeError("Blocked an unexpected shortcut")
            original(actual, code, **kwargs)

        native = mac._request_chrome_quit

        def guard_chrome(actual):
            if actual != pid or name != "Google Chrome" or not ready():
                raise RuntimeError("Unexpected Chrome instance")
            native(actual)

        async def send(cmd, elapsed):
            if cmd.verb != "quit_app" or cmd.args["text"] != name or not ready():
                raise RuntimeError("Unexpected command or changed test app")
            with patch.object(mac, "_post_key", guard), patch.object(mac, "_request_chrome_quit", guard_chrome):
                result = await MacOSExecutor().execute(cmd, None)
            row.update(sent_ms=elapsed(), error=result.error)
            if result.ok:
                try:
                    wait_for(ended, 3)
                    row.update(verified_ms=elapsed(), ok=True)
                except TimeoutError:
                    row["error"] = "Quit not confirmed"
            return result

        en = text.isascii()
        pcm = speech(text, "Samantha" if en else "Tingting")
        wait_for(ready, 8)
        data = await trial(base, ("en" if en else "zh", "quit", text, "quit_app", name, pcm),
                           guarded_action=send)
        row.update(transcript=data["transcript"], actions=len(data["actions"]))
        row["ok"] &= len(data["actions"]) == 1
        print(json.dumps(row,ensure_ascii=False), file=log, flush=True)

    for text, name in [("关闭时钟", "Clock"), ("关闭计算器", "Calculator"),
                       ("Quit Calculator", "Calculator")]:
        bundle = _LAUNCH_BUNDLES[name]
        if mac.AppKit.NSRunningApplication.runningApplicationsWithBundleIdentifier_(bundle):
            print("Skipping existing", name)
            continue
        proc = subprocess.Popen([f"/System/Applications/{name}.app/Contents/MacOS/{name}"],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            app = wait_for(lambda: mac.AppKit.NSRunningApplication.runningApplicationWithProcessIdentifier_(proc.pid))
            app.activateWithOptions_(mac.AppKit.NSApplicationActivateIgnoringOtherApps)
            await attempt(text, name, proc.pid, lambda: proc.poll() is not None)
        finally:
            if proc.poll() is None:
                test = mac.AppKit.NSRunningApplication.runningApplicationWithProcessIdentifier_(proc.pid)
                if test and test.bundleIdentifier() == bundle:
                    test.terminate()
            await asyncio.sleep(.5)
    with isolated("chrome") as (pid, window):
        wait_for(lambda: current(pid, window))
        def chrome_ended():
            try:
                if os.waitpid(pid, os.WNOHANG)[0] == pid:
                    return True
            except ChildProcessError:
                pass
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return True
            return False
        await attempt("关闭谷歌浏览器", "Google Chrome", pid, chrome_ended)
    await base.aclose()


if __name__ == "__main__":
    root = Path("results/shortcuts")
    root.mkdir(parents=True, exist_ok=True)
    with (root/(sys.argv[1]+".ndjson")).open("x") as log:
        asyncio.run(run(log))
