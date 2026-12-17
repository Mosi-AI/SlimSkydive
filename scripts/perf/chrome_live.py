"""Real Chrome in an isolated profile. Log dispatch separately from verified page changes."""
import asyncio
import json
from pathlib import Path
import sys
import time
from urllib.parse import parse_qs, urlsplit
from browser import point_y
from web_probe import isolated, wait_for
from voice import CACHE, DesktopRuntime, Offline, load_config, speech, trial
from slimskydive.actions import browser_macos as mac
from slimskydive.actions.browser_intent import browser_request
from slimskydive.actions.executor import MacOSExecutor

def run(base, log, use_voice):
    with isolated("chrome") as (pid, window):
        def check_focus():
            if mac.focused_browser() != (pid,window):
                raise RuntimeError("Lost private window")

        def url():
            return urlsplit(str(mac.attr(mac.page(window),"URL","")))

        def home():
            u = url()
            return u.hostname == "openreview.net" and u.path == "/" and mac.find_target(window,"venue","CVPR") is not None

        def venue(name):
            u = url()
            return u.hostname=="openreview.net" and parse_qs(u.query).get("id")==["thecvf.com/"+name]

        def google():
            u = url()
            return u.hostname=="www.google.com" and u.path=="/search" and mac.result_link(mac.page(window),0)

        def tabs():
            return mac.tab_buttons(window)

        def step(text,verify,timeout=6):
            check_focus()
            row = dict(text=text, ok=False)
            async def send(cmd,elapsed):
                check_focus()
                if (cmd.verb!="browser" or cmd.args["pid"]!=pid or cmd.window!=window
                        or browser_request(cmd.args["text"])!=browser_request(text)):
                    row["error"]="unexpected command"
                    return
                if browser_request(text)[0]=="result":
                    target=urlsplit(str(mac.attr(cmd.element,"URL","")))
                    title = str(mac.attr(cmd.element, "Title", ""))
                    official = (target.scheme == "https" and target.hostname == "www.google.com"
                                and target.path == "/goto" and title.endswith(" https://docs.python.org"))
                    if not official and target.hostname not in ("docs.python.org","www.python.org"):
                        row["error"]="unexpected Google target: " + str(target.hostname)
                        return
                if browser_request(text)[0]=="link" and str(mac.attr(cmd.element,"URL"))!="https://openreview.net/about":
                    row["error"]="unexpected named link"
                    return
                result=await MacOSExecutor().execute(cmd,None)
                row["dispatch_ms"]=elapsed()
                if result.ok:
                    try:
                        wait_for(lambda: verify() and mac.focused_browser()==(pid,window),timeout)
                        row["observed_ms"]=elapsed()
                        row["ok"]=mac.focused_browser()==(pid,window)
                    except TimeoutError:
                        row["error"]="verification timeout"
                        row["page"]=str(url())[:130]
                else:
                    row["error"]=result.error
                return result
            if use_voice:
                en=text.isascii()
                pcm=speech(text,"Samantha" if en else "Tingting")
                data=asyncio.run(trial(base,("en" if en else "zh","chrome",text,"browser","",pcm),guarded_action=send))
                row.update(transcript=data["transcript"], first_ms=data["dispatch_ms"])
                if len(data["actions"])!=1:
                    row.update(ok=False,error="missing or multiple actions")
            else:
                from slimskydive.actions.browser_intent import match_browser_action
                start=time.monotonic()
                cmd=match_browser_action(text)
                if cmd:
                    asyncio.run(send(cmd,lambda:round(1000*(time.monotonic()-start))))
            print(json.dumps(row,ensure_ascii=False),file=log,flush=True)
            print(row,flush=True)
            time.sleep(.4)
            return row["ok"]

        wait_for(lambda: mac.focused_browser()==(pid,window),5)
        if step("Search Google for Python documentation",google,12):
            y=point_y(google())
            if step("向下滑动",lambda:point_y(google())<y-40):
                step("向上滑动",lambda:point_y(google())>=y-30)
            if step("点击第一个搜索结果",lambda:url().hostname in ("docs.python.org","www.python.org"),12):
                if step("返回上一页",google):
                    step("前进",lambda:url().hostname in ("docs.python.org","www.python.org"))
        if not step("打开OpenReview",home,14):
            mac.navigate(pid,window,"https://openreview.net/")
            wait_for(home,14)
        for label,name in [("点击CVPR","CVPR"),("Click ICCV","ICCV")]:
            if step(label,lambda:venue(name),10):
                if not step("返回",home,10):
                    mac.navigate(pid,window,"https://openreview.net/")
                    wait_for(home,14)
        if step("前进",lambda:venue("ICCV"),10):
            step("返回",home,10)
        if step("Click About OpenReview",lambda:url().hostname=="openreview.net" and url().path=="/about",10):
            step("返回",home,10)
        if step("新建标签页",lambda:len(tabs())==2):
            step("切换到最左边的标签页",lambda:len(tabs())==2 and mac.attr(tabs()[0],"Value"))
            if step("点击最右边的标签页",lambda:len(tabs())==2 and mac.attr(tabs()[-1],"Value")):
                step("关闭当前页",lambda:len(tabs())==1 and home())

if __name__=="__main__":
    cfg=load_config("config.toml")
    cfg.agent.auto_capture_screen=cfg.agent.proactive_screen_watch=False
    cfg.context.runs_dir=str(CACHE)
    base=DesktopRuntime(cfg,llm=Offline())
    voice="--voice" in sys.argv
    if voice:
        asyncio.run(base.asr.prewarm())
    root=Path("results/chrome")
    root.mkdir(exist_ok=True,parents=True)
    with (root/(sys.argv[1]+".ndjson")).open("x") as log:
        run(base,log,voice)
    asyncio.run(base.aclose())
