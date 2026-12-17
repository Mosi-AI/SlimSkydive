from slimskydive.actions.parser import match_direct_voice_command as direct, match_instant_partial_prep as partial


def test_bilingual_explicit_shortcuts():
    for text in ("打开谷歌浏览器", "Open Google Chrome.", "please launch Chrome"):
        assert direct(text).args["text"] == "Google Chrome"
        assert partial(text).args["text"] == "Google Chrome"
    assert partial("Open Google") is None
    assert partial("Open Google Chme.") is None
    assert direct("Open the calculator.").args["text"] == "Calculator"
    assert direct("Press the left arrow key.").args["keys"] == ["left"]
    for text in ("向下滚动。", "Scroll down!"):
        assert direct(text).args["keys"] == ["pagedown"]
    for text in ("返回上一页", "Go back."):
        assert direct(text).args["keys"] == ["cmd", "["]


def test_no_local_shortcut_for_ambiguous_requests():
    for text in ("Do not open clock", "Open clock and set a timer", "Open Google Chrome settings",
                 "Scroll down and click", "Go back to work", "按左键两次", "别向下滚动", "不要网页回退"):
        assert direct(text) is None


def test_local_endpoint_requires_continuous_silence():
    import asyncio
    from types import SimpleNamespace
    from slimskydive.api.desktop_session import DesktopSession
    from slimskydive.audio.asr import MockASR
    from slimskydive.audio.vad import SileroVAD
    from slimskydive.config import AppConfig

    async def run():
        cfg = AppConfig()
        cfg.vad.command_silence_ms = 128
        cfg.asr.mode = 'local'
        vad = SileroVAD(cfg.vad, prob_fn=lambda b: float(any(b)))
        sess = object.__new__(DesktopSession)
        sess.runtime = SimpleNamespace(cfg=cfg, vad=vad, asr=MockASR("Open calculator"))
        sess.live_on = True
        sess._endpoint_revision = -1
        sess._endpoint_task = sess._partial_asr_task = None
        sess._utterance_gen = 0
        accepted = []

        async def emit(*args, **kwargs):
            pass

        sess.emit = emit
        sess._spawn_asr_job = lambda pcm, **kwargs: accepted.append(kwargs["decoded"].text)
        sound, silence = b"\\1"*1024, bytes(1024)
        vad.feed(sound*16 + silence)
        sess._try_command_endpoint()
        first = sess._endpoint_task
        await asyncio.sleep(.005)
        assert not accepted
        vad.feed(sound*2 + silence*4)
        await first
        assert not accepted and vad.in_speech
        sess._try_command_endpoint()
        await sess._endpoint_task
        assert accepted == ["Open calculator"] and not vad.in_speech
        vad.feed(sound*16 + silence*4)
        sess.runtime.asr = MockASR("Open calculator and type")
        sess._try_command_endpoint()
        await sess._endpoint_task
        assert vad.in_speech and len(accepted) == 1
        cfg.asr.mode = "http"
        sess._endpoint_task = None
        vad.feed(sound + silence*4)
        sess._try_command_endpoint()
        assert sess._endpoint_task is None

    asyncio.run(run())


def test_silero_preroll_keeps_onset_without_tripping_start():
    from slimskydive.audio.vad import SileroVAD
    from slimskydive.config import VADConfig
    cfg = VADConfig(pre_roll_ms=64, start_ms=90)
    vad = SileroVAD(cfg, prob_fn=lambda win: float(win[0] > 1))
    lead, voiced = b"\1" * 1024, b"\2" * 1024
    assert not vad.feed(lead * 8 + voiced * 2)
    start, = vad.feed(voiced)
    assert start.kind == "speech_start"
    assert start.pcm == lead * 2 + voiced * 3
    vad.reset()
    assert not vad.in_speech


def test_mic_resampling_is_packet_independent():
    import numpy as np
    from slimskydive.api.desktop_session import resample_mic_packet
    pcm = np.array([-1, 32767, 32767, 2, -32768, -32768] * 2049, dtype="<i2").tobytes()
    expected, rest = resample_mic_packet(pcm)
    assert not rest
    assert np.frombuffer(expected, dtype="<i2")[:4].tolist() == [-1, 32767, 2, -32768]
    for size in (1024, 4096, 4800):
        parts, tail = [], b""
        for i in range(0,len(pcm),size):
            chunk, tail = resample_mic_packet(tail + pcm[i:i+size])
            parts.append(chunk)
        assert not tail and b"".join(parts) == expected


def test_chrome_transcription_variants_are_scoped():
    for text in ("打开crome浏览器。", "打开科me浏览器", "启动 Chrome 浏览器"):
        assert direct(text).args["text"] == "Google Chrome"
    for text in ("打开科me", "不要打开crome浏览器", "打开科me浏览器然后搜索游戏"):
        assert direct(text) is None
