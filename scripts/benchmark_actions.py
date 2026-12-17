"""Compare live API latency on synthetic screens only. No desktop access or execution.

Run from the repo with .env.local exported. Sends 12 paid requests.
"""
import asyncio
import io
import statistics
import time

from PIL import Image, ImageDraw

from slimskydive.actions.parser import parse_action_line
from slimskydive.agent.runtime import SHARED_SYSTEM_PROMPT, _FAST_OUTPUT
from slimskydive.config import load_config
from slimskydive.context.memory import SharedKVCacheMemory32K
from slimskydive.llm.client import UnifiedDualModeLLM
from slimskydive.types import ScreenFrame


def screen(i):
    im = Image.new("RGB", (1000, 800), "white")
    draw = ImageDraw.Draw(im)
    for j in range(40):
        draw.text((30 + j % 4 * 240, 20 + j // 4 * 63),
                  f"Example item {j} on page {i} - open details", fill="#323232")
    for j, x in enumerate((150, 480, 850)):
        draw.rounded_rectangle((x - 90, 640, x + 90, 740), 14,
                               fill=["green", "red", "blue"][(j - i) % 3])
    buf = io.BytesIO()
    im.save(buf, "JPEG")
    return ScreenFrame(jpeg_bytes=buf.getvalue(), width=1000, height=800, seq=i)


def prompt(goal):
    return (f"[MODE: FAST_ACTION]\nNew user request (voice): {goal}\n"
            "Screenshot resolution: 1000x800 pixels (X in 0..1000, Y in 0..800).\n"
            "Step: 1/36\n" + _FAST_OUTPUT)


def correct(raw, target):
    if len(raw.strip().splitlines()) != 1:
        return False
    cmd = parse_action_line(raw.strip())
    if not cmd:
        return False
    if isinstance(target, str):
        return cmd.verb == "open_app" and cmd.args["text"].lower() == target.lower()
    return (cmd.verb == "click" and abs(cmd.args["x"] - target) <= 90
            and abs(cmd.args["y"] - 690) <= 50 and cmd.args.get("button", "left") == "left")


async def main():
    cfg = load_config("config.toml")
    if not cfg.llm.api_key():
        raise SystemExit("Export .env.local first")
    llm = UnifiedDualModeLLM(cfg.llm)
    variants = {"baseline": (0, False), "configured": (cfg.context.recent_images,
                                                       cfg.llm.deepseek_fast_no_thinking)}
    cases = [("点击绿色按钮", 150), ("打开Safari浏览器", "Safari"), ("点击蓝色按钮", 480),
             ("点击红色按钮", 480), ("打开谷歌浏览器", "Google Chrome"), ("点击绿色按钮", 850)]
    scores = {name: [] for name in variants}
    frames = [screen(i) for i in range(30)]
    try:
        for i, (goal, target) in enumerate(cases):
            mem = SharedKVCacheMemory32K(SHARED_SYSTEM_PROMPT, cfg.context)
            for j in range(20):
                mem.append_user(prompt("点击红色按钮"), frame=frames[j])
                mem.append_assistant(f"click {[480, 850, 150][j % 3]} 690")
            mem.append_user(prompt(goal), frame=frames[24 + i])
            for name in list(variants)[::(-1 if i % 2 else 1)]:
                cfg.context.recent_images, cfg.llm.deepseek_fast_no_thinking = variants[name]
                start = time.monotonic()
                raw = "".join([s async for s in llm.stream_fast_action(mem.messages())])
                elapsed = round(1000 * (time.monotonic() - start))
                ok = correct(raw, target)
                scores[name].append((elapsed, ok))
                print(i, name, round(llm.last_ttft_ms or 0), elapsed, ok,
                      llm.last_usage.get("prompt_tokens"), raw.strip()[:65], flush=True)
        for name, results in scores.items():
            print(name, "median_ms", statistics.median(t for t, _ in results),
                  "correct", sum(ok for _, ok in results), "/", len(results))
    finally:
        await llm.aclose()


if __name__ == "__main__":
    asyncio.run(main())
