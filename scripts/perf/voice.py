"""Replay synthetic microphone packets through the app session. No live actions or model calls."""
import asyncio
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import time
import wave

import numpy as np
from PIL import Image
from slimskydive.agent.runtime import DesktopRuntime
from slimskydive.api.desktop_session import DesktopSession, MEDIA_HEADER
from slimskydive.actions.executor import CallbackExecutor
from slimskydive.config import load_config
from slimskydive.types import ActionResult
from slimskydive.llm.client import LLMCallResult

CASES = json.loads(Path(__file__).with_name("cases.json").read_text())
CACHE = Path("runs/perf")
CACHE.mkdir(exist_ok=True, parents=True)


def speech(text, voice, speed=170):
    path = CACHE / f"{voice}-{speed}-{text}.wav"
    if not path.exists():
        tmp = path.with_suffix(".aiff")
        subprocess.run(["say", "-v", voice, "-r", str(speed), "-o", str(tmp), text],
                       check=True, timeout=12)
        subprocess.run(["afconvert","-f","WAVE","-d","LEI16@24000",str(tmp),str(path)],check=True)
        tmp.unlink()
    with wave.open(str(path)) as w:
        assert w.getframerate() == 24000 and w.getnchannels() == 1
        return w.readframes(w.getnframes())


def samples():
    for lang, voice in (("zh", "Tingting"), ("en", "Samantha")):
        for group, zh, en, verb, arg in CASES:
            text = zh if lang == "zh" else en
            yield lang, group, text, verb, arg, speech(text, voice)


if __name__ == "__main__" and sys.argv[1] == "generate":
    print(len(list(samples())))


class Offline:
    last_usage = {}
    last_ttft_ms = None

    async def stream_fast_action(self, messages):
        yield "noop\n"

    async def reflect_low_thinking(self, messages):
        return LLMCallResult(content='{"task_completed":true,"should_continue":false,"next_action_plan":"","reason":"offline","confidence":1}', elapsed_ms=0)

    async def aclose(self):
        pass


def norm(s):
    return re.sub(r"[\W_]+", "", s.lower())


async def trial(base, sample, packet=2048, guarded_action=None):
    lang, group, text, verb, arg, pcm = sample
    # Last 10 ms window above -42 dBFS, independent of production VAD.
    data = np.frombuffer(pcm, dtype="<i2").astype(float)
    rms = np.sqrt(np.mean(data[:len(data)//240*240].reshape(-1,240)**2, axis=1))
    end = (np.where(rms > 260)[0][-1]+1)*.01
    packets = pcm + bytes(48000)
    actions, finals = [], []

    class Socket:
        async def send_text(self, payload):
            ev = json.loads(payload)
            if ev["type"] == "live.transcript" and ev["data"].get("final"):
                finals.append((ev["data"]["text"], elapsed()))

    async def execute(cmd, frame):
        if cmd.verb not in ("noop","done","say"):
            actions.append((cmd.verb, cmd.args, elapsed()))
            if guarded_action and len(actions)==1:
                result = await guarded_action(cmd, elapsed)
                if result is not None:
                    return result
        return ActionResult(command=cmd, simulated=True)

    sess = DesktopSession(Socket(), base)
    sess.runtime.executor = CallbackExecutor(execute)
    sess.runtime.cfg.agent.dry_run = guarded_action is None
    buf = io.BytesIO()
    Image.new("RGB", (960,600)).save(buf, "JPEG")
    await sess.handle_binary(MEDIA_HEADER.pack(1,0,1)+buf.getvalue())
    start = time.monotonic()
    def elapsed():
        return round((time.monotonic()-start-end)*1000)
    for i in range(0,len(packets)-packet*2,packet*2):
        deadline = start+(i+packet*2)/48000
        await asyncio.sleep(max(0,deadline-time.monotonic()))
        await sess.handle_binary(MEDIA_HEADER.pack(2,i/48000,i)+packets[i:i+packet*2])
        if finals and not sess.runtime.vad.in_speech and elapsed() > 400:
            break
    await asyncio.gather(*sess._asr_tasks)
    if sess.runtime._active_task:
        await sess.runtime._active_task
    sess._cancel_partial_asr()
    await sess.runtime.aclose()
    transcript = " ".join(x[0] for x in finals)
    return dict(lang=lang, group=group, text=text, transcript=transcript, exact=norm(text)==norm(transcript),
                final_ms=finals[-1][1] if finals else None, actions=actions,
                dispatch_ms=actions[0][2] if actions else None, expected=[verb,arg])


async def main(stage):
    cfg = load_config("config.toml")
    cfg.agent.auto_capture_screen = False
    cfg.agent.proactive_screen_watch = False
    cfg.agent.dry_run = True
    cfg.context.runs_dir = str(CACHE)
    base = DesktopRuntime(cfg, llm=Offline())
    await base.asr.prewarm()
    path = Path("results/perf")/f"{stage}.jsonl"
    path.parent.mkdir(exist_ok=True, parents=True)
    with path.open("x") as log:
        for sample in samples():
            row = await trial(base,sample)
            print(json.dumps(row, ensure_ascii=False), file=log, flush=True)
    await base.aclose()


if __name__ == "__main__" and sys.argv[1] != "generate":
    asyncio.run(main(sys.argv[1]))
