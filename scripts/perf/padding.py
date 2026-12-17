"""Offline ablation of silence padding. Never replace raw transcripts with labels."""
import json
from pathlib import Path
import time
import sys
from voice import load_config, samples, speech, norm
from slimskydive.audio.asr import LocalSenseVoiceASR
from slimskydive.api.desktop_session import resample_pcm16, resample_mic_packet
from slimskydive.audio.vad import make_vad

cfg = load_config("config.toml")
rec = LocalSenseVoiceASR(cfg.asr)
rec._ensure_loaded_sync()
fine = "--fine" in sys.argv
choices = [(40,40),(40,80),(60,40),(80,40),(80,80),(120,80),(0,80)]
if fine:
    choices = [(n, 40) for n in (10,20,30,40,50,60,70,90,100,110)]
aligned = "--aligned" in sys.argv
if aligned:
    choices = [(lead, tail) for lead in (90, 40, 0, 120, 60, 80) for tail in (40,80,120,160)]
name = "aligned-sweep" if aligned else ("fine" if fine else "padding")
with Path("results/perf", name+".ndjson").open("x") as f:
    for _,group,text,_,_,pcm in [*samples(),("en","negative","Press off","","",speech("Press off","Samantha"))]:
        if (fine or aligned) and group not in ("2048", "negative"):
            continue
        if aligned and group == "negative" and text != "Press off":
            continue
        audio = (resample_mic_packet(pcm+bytes(48000))[0] if aligned else
                 resample_pcm16(pcm+bytes(48000),24000,16000))
        final=next(e for e in make_vad(cfg.vad).feed(audio) if e.kind=="speech_end")
        # Retain one real quiet frame. Sweep added silence, not speech rate or content.
        voiced=final.pcm[:-9*1024]
        if len(voiced)>48000 and group not in ("open","result"):
            continue
        for lead,tail in choices:
            buf=bytes(lead*32)+voiced+bytes(tail*32)
            start=time.perf_counter()
            transcript=rec._transcribe_sync(buf,16000)
            row=dict(text=text,group=group,lead=lead,tail=tail,transcript=transcript,
                     ms=round((time.perf_counter()-start)*1000),exact=norm(text)==norm(transcript))
            print(json.dumps(row,ensure_ascii=False),file=f,flush=True)
