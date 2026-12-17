"""Guarded bilingual action benchmark. Each browser gets a new private window."""
import asyncio
from pathlib import Path
import json
import sys
import time
from urllib.parse import urlsplit

import ApplicationServices as AX
from slimskydive.actions import browser_macos as b
from slimskydive.actions.browser_intent import match_browser_action
from slimskydive.actions.executor import MAC_KEYCODES, MacOSExecutor
from slimskydive.actions.parser import match_direct_voice_command
from voice import trial, speech, Offline, DesktopRuntime, load_config, CACHE
from slimskydive.actions.browser_intent import search_url, result_index, is_page_back
from web_probe import isolated, wait_for


def host(w):
    return urlsplit(str(b.attr(b.page(w),"URL",""))).hostname or ""


def tile_values(w):
    area = b.page(w)
    if urlsplit(str(b.attr(area, "URL",""))).hostname not in ("2048game.com","www.2048game.com"):
        return ()
    vals = []
    inside = False
    for x in b.walk(area, 22, time.monotonic()+1.5):
        if b.attr(x,"Role") not in ("AXButton","AXStaticText","AXHeading","AXLink"):
            continue
        v = str(b.attr(x,"Value") or b.attr(x,'Title') or b.attr(x,'Description'))
        if "New Game" in v:
            inside = True
        if "How to play" in v:
            break
        if inside and v.isdecimal() and int(v)>0:
            vals.append(int(v))
    return tuple(vals)


def point_y(el):
    value = b.attr(el,"Position")
    if value is not None:
        return AX.AXValueGetValue(value, AX.kAXValueCGPointType, None)[1].y


def run(name, log):
    def attempt(task, goal, verify, limit=8):
        start = time.monotonic()
        row = dict(browser=name, task=task, goal=goal, ok=False)
        async def dispatch(cmd,elapsed):
            if not cmd:
                raise RuntimeError("Missing command")
            row["action"] = cmd.verb
            if cmd.verb == "browser":
                if b.focused_browser() != (pid, w):
                    raise RuntimeError("Browser focus changed")
                actual = cmd.args["text"]
                if cmd.args["pid"] != pid or is_page_back(actual) != is_page_back(goal) or (search_url(goal) or "").lower() != (search_url(actual) or "").lower() or result_index(actual)!=result_index(goal):
                    raise RuntimeError("Unexpected browser action")
                res = await MacOSExecutor().execute(cmd,None)
                if not res.ok:
                    raise RuntimeError(res.error)
            elif cmd.verb in ("hotkey","press"):
                if not match_direct_voice_command(goal) or cmd.args!=match_direct_voice_command(goal).args:
                    raise RuntimeError("Unexpected key")
                keys = cmd.args["keys"]
                # key() itself checks the exact private window immediately before posting.
                b.key(pid,w,MAC_KEYCODES[keys[-1]],command="cmd" in keys)
            else:
                raise RuntimeError("Unexpected command")
            row["dispatch_ms"] = elapsed()
            wait_for(verify,limit)
            row["observed_ms"] = elapsed()
            row["ok"] = b.focused_browser() == (pid,w)

        try:
            if voice:
                lang = "en" if goal.isascii() else "zh"
                pcm = speech(goal, "Samantha" if lang=="en" else "Tingting")
                async def guarded(cmd,elapsed):
                    try:
                        await dispatch(cmd, elapsed)
                    except Exception as exc:
                        row["error"] = type(exc).__name__ if isinstance(exc,TimeoutError) else str(exc)[:140]
                data = asyncio.run(trial(base,(lang,task,goal,"","",pcm),guarded_action=guarded))
                row.update(transcript=data["transcript"],final_ms=data["final_ms"],first_ms=data["dispatch_ms"])
                if len(data["actions"])!=1:
                    row["ok"]=False
                    row["error"]="Missing or multiple actions"
            else:
                cmd = match_direct_voice_command(goal) or match_browser_action(goal)
                asyncio.run(dispatch(cmd,lambda:round((time.monotonic()-start)*1000)))
        except Exception as exc:
            row["error"] = type(exc).__name__ if isinstance(exc,TimeoutError) else str(exc)[:140]
        row["wall_ms"] = round((time.monotonic()-start)*1000)
        print(json.dumps(row,ensure_ascii=False),file=log,flush=True)
        print(row,flush=True)
        return row["ok"]

    with isolated(name) as (pid,w):
        time.sleep(.8)
        def results_ready():
            return "python" in b.attr(w,"Title","").lower() and b.result_link(b.page(w),0)
        ready = attempt("google","Search Google for Python documentation",results_ready,14)
        if not ready:
            b.navigate(pid,w,"https://www.google.com/search?q=Python+documentation")
            wait_for(results_ready,14)
        if wait_for(results_ready,5):
            for idx, goal in enumerate(["点击第一个搜索结果","Open the second search result"]):
                link = wait_for(lambda: b.result_link(b.page(w),idx), 4)
                if not link or "python" not in b.attr(link,"Title","").lower():
                    raise RuntimeError("Unexpected search result; refusing to click")
                if not attempt("open",goal,lambda:host(w) in ("docs.python.org","www.python.org"),13):
                    continue
                time.sleep(.7)
                if not attempt("back","返回上一页",results_ready,10):
                    break
                time.sleep(.6)
            if wait_for(results_ready,5):
                link = b.result_link(b.page(w),0)
                def y():
                    return point_y(b.result_link(b.page(w),0))
                initial = point_y(link)
                if attempt("scroll","向下滚动",lambda: y()<initial-40,2):
                    time.sleep(.55)
                    low = y()
                    attempt("scroll","Scroll up",lambda: y()>low+40,2)
        time.sleep(.6)
        def videos():
            area=b.page(w)
            if "小林说" not in b.attr(w,"Title","") or urlsplit(str(b.attr(area,"URL",""))).hostname!="search.bilibili.com":
                return False
            links = b.attr(area,"LinkUIElements") or (e for e in b.walk(area,25,time.monotonic()+.5) if b.attr(e,"Role")=="AXLink")
            for el in links:
                target = urlsplit(str(b.attr(el,"URL","")))
                if target.hostname == "www.bilibili.com" and "/video/" in target.path:
                    return True
            return False
        attempt("bilibili","在B站搜索小林说",videos,15)
    with isolated(name) as (pid,w):
        time.sleep(.8)
        b.navigate(pid,w,"https://2048game.com/")
        wait_for(lambda: len(tile_values(w))>=2,18)
        for goal in ("按上键","Press left","按下键","Press right"):
            before = wait_for(lambda:tile_values(w),4)
            attempt("2048",goal,lambda:sum(tile_values(w))>sum(before),2)
            time.sleep(.35)


if __name__=="__main__":
    voice = "--voice" in sys.argv
    if voice:
        sys.argv.remove("--voice")
        cfg = load_config("config.toml")
        cfg.agent.auto_capture_screen = cfg.agent.proactive_screen_watch = False
        cfg.context.runs_dir = str(CACHE)
        base = DesktopRuntime(cfg,llm=Offline())
        asyncio.run(base.asr.prewarm())
    with Path("results/perf",sys.argv[1]+".jsonl").open("x") as log:
        for browser in sys.argv[2:]:
            try:
                run(browser,log)
            except Exception as exc:
                print(browser,repr(exc),flush=True)
                print(json.dumps(dict(browser=browser,task="setup",ok=False,error=type(exc).__name__)),file=log,flush=True)
