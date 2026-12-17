"""Local decoder timing versus window end. No remote connection or desktop actions."""
from voice import samples, np, CACHE, load_config, time, json
from slimskydive.api.desktop_session import resample_pcm16
from slimskydive.audio.vad import make_vad
from slimskydive.audio.asr import resolve_sensevoice_dir
import sherpa_onnx
import sys

cfg = load_config("config.toml")
model = resolve_sensevoice_dir("")
threads = int(sys.argv[1])
decoder = sherpa_onnx.OfflineRecognizer.from_sense_voice(model=str(model/"model.int8.onnx"),
    tokens=str(model/"tokens.txt"), num_threads=threads,language="",use_itn=True,debug=False)
for lang, group, text, verb, arg, pcm in samples():
    if group not in ("launch","2048","back","scroll"):
        continue
    data = np.frombuffer(pcm, dtype="<i2").astype(float)
    rms = np.sqrt(np.mean(data[:len(data)//240*240].reshape(-1,240)**2, axis=1))
    end = (np.where(rms > 260)[0][-1]+1)*.01
    vad = make_vad(cfg.vad)
    buf = resample_pcm16(pcm+bytes(48000),24000,16000)
    events = vad.feed(buf)
    final = next(e for e in events if e.kind=="speech_end")
    offset=buf.index(final.pcm)/32000
    stop=offset+len(final.pcm)/32000-.320
    row=dict(text=text,start=round(offset*1000),tail=round((stop-end)*1000))
    for delay in (64,):
        audio = buf[:int((stop+delay/1000)*16000)*2]
        stream = decoder.create_stream()
        stream.accept_waveform(16000,np.frombuffer(audio,dtype="<i2").astype(np.float32)/32768)
        t0=time.perf_counter()
        decoder.decode_stream(stream)
        row[str(delay)]=[round(1000*(time.perf_counter()-t0)),stream.result.text]
    print(json.dumps(row,ensure_ascii=False),flush=True)
