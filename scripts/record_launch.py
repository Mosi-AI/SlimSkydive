"""Record repeatable foreground latency trials on macOS against the running local service."""
import concurrent.futures
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import uuid

import AppKit as A
import httpx

out = Path(__file__).resolve().parents[1] / "results"
out.mkdir(exist_ok=True)
stage = sys.argv[1]
movie = out / (stage + ".mov")
assert not movie.exists()
client = httpx.Client(base_url="http://127.0.0.1:8790", trust_env=False, timeout=60)
health = client.get("/health").json()
assert not health["dry_run"] and health["permissions"]["accessibility"]
for _ in range(40):
    if all(s["state"] == "idle" for s in client.get("/v1/sessions").json()["sessions"]):
        break
    time.sleep(.5)
else:
    raise SystemExit("Service busy")
app = A.NSApplication.sharedApplication()
app.setActivationPolicy_(A.NSApplicationActivationPolicyRegular)
ws = A.NSWorkspace.sharedWorkspace()
screen = A.NSScreen.mainScreen().frame()
win = A.NSWindow.alloc().initWithContentRect_styleMask_backing_defer_(screen, 0, 2, False)
win.setBackgroundColor_(A.NSColor.colorWithSRGBRed_green_blue_alpha_(0.045, 0.095, 0.25, 1))
def label(y, size):
    t = A.NSTextField.labelWithString_("")
    t.setFrame_(A.NSMakeRect(48, y, screen.size.width-96, size*1.6))
    t.setFont_(A.NSFont.boldSystemFontOfSize_(size))
    t.setTextColor_(A.NSColor.whiteColor())
    win.contentView().addSubview_(t)
    return t
title = label(screen.size.height-115, 24)
task = label(screen.size.height-219, 46)
detail = label(100, 22)
title.setStringValue_("SlimSkydive    /    " + stage + "    /    " + health["model"])
def pump(t):
    A.NSRunLoop.currentRunLoop().runUntilDate_(A.NSDate.dateWithTimeIntervalSinceNow_(t))
def cover():
    app.activateIgnoringOtherApps_(True)
    win.makeKeyAndOrderFront_(None)
    win.orderFrontRegardless()
    pump(.6)
    assert ws.frontmostApplication().processIdentifier() == os.getpid()
tasks = [("打开计算器", "com.apple.calculator"), ("打开时钟", "com.apple.clock")] * 2
cover()
for _, bundle in tasks[:2]:
    subprocess.run(["open", "-b", bundle], check=True)
    pump(1.4)
cover()
rec = subprocess.Popen(["screencapture", "-x", "-v", "-D1", "-V" + str(int(sys.argv[2]) if len(sys.argv)>2 else 42), str(movie)])
pool = concurrent.futures.ThreadPoolExecutor(1)
rows = []
try:
    pump(1.8)
    assert rec.poll() is None
    for n, (goal, bundle) in enumerate(tasks, 1):
        task.setStringValue_(f"{n:02d}    {goal}")
        detail.setStringValue_("Ready   ·   local API   /   text")
        cover()
        sid = "trial_" + uuid.uuid4().hex[:12]
        t0 = time.monotonic()
        future = pool.submit(client.post, "/v1/input/text", json=dict(text=goal, session_id=sid))
        seen = None
        while True:
            elapsed = round(1000 * (time.monotonic()-t0))
            actual = ws.frontmostApplication().bundleIdentifier()
            if actual == bundle and seen is None:
                seen = elapsed
            detail.setStringValue_(f"{elapsed/1000:.2f} s    ·    {actual}")
            if future.done():
                break
            pump(.02)
        result = future.result().raise_for_status().json()
        ok = seen is not None and actual == bundle and result["status"] == "completed"
        row = dict(task=goal, expected=bundle, actual=actual, foreground_ms=seen, total_ms=elapsed,
                   status=result["status"], verification=result["steps"][-1].get("verification","model") if result["steps"] else None, ok=ok, sid=sid, steps=len(result["steps"]))
        print(row, flush=True)
        rows.append(row)
        (out / (stage+".json")).write_text(json.dumps(rows, ensure_ascii=False, indent=2))
        client.delete("/v1/sessions/"+sid).raise_for_status()
        detail.setStringValue_(f"{result['status']}    ·    foreground {seen} ms    /    total {elapsed} ms")
        pump(1.25)
    task.setStringValue_(f"{sum(r['ok'] for r in rows)} / {len(rows)}     completed")
    detail.setStringValue_("Foreground / total (ms)     " + "     ".join(f"{r['foreground_ms']} / {r['total_ms']}" for r in rows))
    cover()
    pump(1.6)
finally:
    while rec.poll() is None: pump(.1)
    rec.wait(timeout=12)
    print("recording", rec.returncode, movie, flush=True)
