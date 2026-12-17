"""Minimal pairs in real-time sessions. Keep different speech rates outside the main suite."""
import asyncio
import json
import sys
from pathlib import Path

from voice import CACHE, Offline, DesktopRuntime, load_config, speech, trial


async def compare(label):
    cfg = load_config("config.toml")
    cfg.agent.auto_capture_screen = cfg.agent.proactive_screen_watch = False
    cfg.agent.dry_run = True
    cfg.context.runs_dir = str(CACHE)
    base = DesktopRuntime(cfg, llm=Offline())
    await base.asr.prewarm()
    with Path("results/perf", label+".ndjson").open("x") as f:
        for rate in (170,160,180):
            for text in ("Press up", "Press off"):
                pcm = speech(text, "Samantha", rate)
                sample = ("en","control",text,"press" if text=="Press up" else "none","up",pcm)
                row = await trial(base, sample)
                print(json.dumps(dict(row, rate=rate)), file=f, flush=True)
    await base.aclose()


if __name__ == "__main__":
    asyncio.run(compare(sys.argv[1]))
