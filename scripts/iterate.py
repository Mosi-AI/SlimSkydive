"""Run with .venv/bin/python scripts/iterate.py [test|status|reload]. Never rebuild the app."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import time

import httpx

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app/build/SlimSkydive.app"


def identity():
    subprocess.run(["codesign", "--verify", "--strict", APP], check=True)
    return subprocess.check_output(["codesign", "-d", "-r-", APP], stderr=subprocess.STDOUT,
                                   text=True).split("designated =>")[-1].strip()


def get(client, url):
    r = client.get(url)
    r.raise_for_status()
    return r.json()


def check(client, wait=0):
    deadline = time.monotonic() + wait
    grace = deadline + (5 if wait else 0)
    while True:
        try:
            health = get(client, "/health")
            config = get(client, "/v1/config")
            sessions = get(client, "/v1/sessions")["sessions"]
            media = [s.get("media") for s in sessions if s["kind"] == "app"]
            m = media[0] if len(media) == 1 and media[0] else {}
            perms = health["permissions"]
            checks = {
                "model token": config["has_token"],
                "backend accessibility": perms["accessibility"],
                "native screen": m.get("screen_frame"),
                "listening": m.get("listening"),
                "mic signal": m.get("audio_signal_seen"),
                "recent audio": m.get("audio_age_s") is not None and m["audio_age_s"] < 2,
            }
            missing = [name for name, ok in checks.items() if not ok]
            good = not missing
            if good or time.monotonic() >= deadline:
                print("Backend revision:", health.get("backend_revision", "unversioned"))
                print("Model:", health["model"], "token configured:", config["has_token"])
                print("Backend screen recording:", perms["screen_recording"],
                      "accessibility:", perms["accessibility"])
                print("Native media:", media)
                if missing:
                    print("Unconfirmed:", ", ".join(missing))
                return 0 if good else 2
        except httpx.HTTPError as exc:
            if time.monotonic() >= grace:
                raise SystemExit(f"SlimSkydive backend unavailable on 127.0.0.1:8790 ({exc})")
        time.sleep(1)


def reload_app(client):
    import AppKit

    bundle = AppKit.NSBundle.bundleWithPath_(str(APP))
    if not bundle or not bundle.bundleIdentifier():
        raise SystemExit("Cannot identify the application bundle.")
    apps = AppKit.NSRunningApplication.runningApplicationsWithBundleIdentifier_(bundle.bundleIdentifier())
    if len(apps) != 1 or Path(apps[0].bundleURL().path()).resolve() != APP:
        raise SystemExit("Expected one running app from this workspace.")
    app = apps[0]
    pid = subprocess.check_output(["lsof", "-nP", "-t", "-iTCP:8790", "-sTCP:LISTEN"], text=True).strip()
    if not pid.isdigit() or subprocess.check_output(["ps", "-p", pid, "-o", "ppid="],
                                                     text=True).strip() != str(app.processIdentifier()):
        raise SystemExit("Backend is not owned by this app. No processes changed.")
    sessions = get(client, "/v1/sessions")["sessions"]
    if any(s["state"] != "idle" or s["kind"] == "api" or
           s.get("media", {}).get("listening") is False for s in sessions):
        raise SystemExit("Busy, paused or external session. No processes changed.")
    if not app.terminate():
        raise SystemExit("Application declined to quit.")
    for _ in range(80):
        try:
            os.kill(int(pid), 0)
        except ProcessLookupError:
            try:
                os.kill(app.processIdentifier(), 0)
            except ProcessLookupError:
                break
        time.sleep(0.2)
    else:
        raise SystemExit("Timed out during graceful shutdown. No forced termination.")
    subprocess.run(["open", APP], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["test", "status", "reload"], default="test", nargs="?")
    mode = parser.parse_args().mode
    os.chdir(ROOT)
    before = identity()
    print("Designated requirement:", before, flush=True)
    if mode != "status":
        subprocess.run([sys.executable, "-m", "pytest", "-q"], check=True)
        if identity() != before:
            raise SystemExit("App signature changed during tests.")
    if mode == "test":
        return 0
    with httpx.Client(base_url="http://127.0.0.1:8790", trust_env=False, timeout=3) as client:
        if mode == "reload":
            reload_app(client)
        result = check(client, wait=15 if mode == "reload" else 0)
    if identity() != before:
        raise SystemExit("App signature changed.")
    return result


if __name__ == "__main__":
    sys.exit(main())
