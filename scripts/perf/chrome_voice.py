"""Replay the Chrome command set locally. Never send a keyboard event."""
from voice import CACHE, Offline, DesktopRuntime, load_config, trial, speech
import json,sys,asyncio
from pathlib import Path
import slimskydive.actions.browser_macos as mac
from unittest.mock import patch

async def main(name):
    cfg = load_config("config.toml")
    cfg.agent.auto_capture_screen = cfg.agent.proactive_screen_watch = False
    cfg.context.runs_dir = str(CACHE)
    base = DesktopRuntime(cfg,llm=Offline())
    await base.asr.prewarm()
    async def intercept(cmd,elapsed):
        pass
    path = Path('results/chrome')
    path.mkdir(exist_ok=True,parents=True)
    with ((path/(name+'.jsonl')).open('x') as log,
          patch.object(mac,'focused_browser',return_value=(123,None)),
          patch.object(mac,'find_target',return_value=object(),create=True),
          patch.object(mac,'selected_tab',return_value=object(),create=True)):
        for text,kind in json.loads(Path(__file__).with_name('chrome_cases.json').read_text()):
            lang = 'en' if text.isascii() else 'zh'
            pcm = speech(text,'Samantha' if lang=='en' else 'Tingting')
            row = await trial(base,(lang,kind,text,'browser',kind,pcm),guarded_action=intercept)
            print(json.dumps(row,ensure_ascii=False),file=log,flush=True)
    await base.aclose()

if __name__=='__main__':
    asyncio.run(main(sys.argv[1]))
