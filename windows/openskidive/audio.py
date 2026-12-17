"""20 ms mono PCM frames from PortAudio or a real-time paced WAV source."""
import asyncio
import collections
import contextlib
from array import array
from dataclasses import dataclass
import wave

import webrtcvad

from .metrics import clock

RATE = 16000
MS = 20
SIZE = RATE * MS // 1000
PERIOD = MS / 1000
SILENCE = bytes(SIZE * 2)


@dataclass(frozen=True)
class Chunk:
    pcm: bytes
    end: float


class Vad:
    def __init__(self, silence_ms=500, mode=2, *, history_ms=200):
        self.detector = webrtcvad.Vad(mode)
        self.history = collections.deque(maxlen=history_ms // MS)
        self.active = False
        self.count = 0
        self.silence = silence_ms // MS

    def push(self, frame):
        # Hysteresis avoids treating a single plosive or click as a command.
        voice = self.detector.is_speech(frame.pcm, RATE)
        if not self.active:
            self.history.append(frame)
            self.count = self.count + 1 if voice else 0
            if self.count < 2:
                return None
            self.active, self.count = True, 0
            audio = list(self.history)
            self.history.clear()
            return "start", audio
        self.count = 0 if voice else self.count + 1
        if self.count >= self.silence:
            self.active, self.count = False, 0
            return "end", [frame]
        return ("voice" if voice else "silence"), [frame]


@contextlib.asynccontextmanager
async def microphone(device):
    import sounddevice as sd

    loop = asyncio.get_running_loop()
    frames = asyncio.Queue(maxsize=32)
    error = None

    def put(frame, fault):
        nonlocal error
        if fault or frames.full():
            error = RuntimeError("Audio overrun, stopped to avoid executing stale commands.")
        if not frames.full():
            frames.put_nowait(frame)

    def callback(data, n, stamp, status):
        delay = stamp.currentTime - stamp.inputBufferAdcTime - PERIOD
        end = clock() - max(0, delay) if 0 <= delay <= 1 else clock()
        loop.call_soon_threadsafe(put, Chunk(bytes(data), end), bool(status) or n != SIZE)

    async def stream():
        while True:
            frame = await asyncio.wait_for(frames.get(), 2)
            if error:
                raise error
            yield frame

    with sd.RawInputStream(device=device, samplerate=RATE, channels=1,
                           blocksize=SIZE, dtype="int16", callback=callback):
        yield stream()


def load_wav(path):
    with wave.open(str(path), "rb") as f:
        if (f.getframerate(), f.getnchannels(), f.getsampwidth()) != (RATE, 1, 2):
            raise ValueError("WAV must be 16 kHz, mono, signed 16-bit PCM")
        pcm = f.readframes(f.getnframes())
    chunks = [pcm[i:i + SIZE*2].ljust(SIZE*2, b"\0") for i in range(0, len(pcm), SIZE*2)]
    # Independent end reference. Do not use the end of the trailing WAV silence.
    peaks = [max(map(abs, array("h", p))) for p in chunks]
    threshold = max(100, max(peaks, default=0) * .01)
    voiced = [i for i, peak in enumerate(peaks) if peak > threshold]
    if not voiced:
        raise ValueError("Silent WAV")
    return [SILENCE]*10 + chunks[:voiced[-1]+1]


async def replay(chunks, silence_ms, reference):
    target = clock()
    for index, pcm in enumerate(chunks + [SILENCE]*(silence_ms//MS + 25)):
        target += PERIOD
        await asyncio.sleep(max(0, target - clock()))
        now = clock()
        if index == len(chunks)-1:
            reference(now)
        yield Chunk(pcm, now)
