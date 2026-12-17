"""Local Nemotron streaming transducer. stdin: framed PCM16LE, stdout: JSON lines."""
import argparse
import json
import sys
import time
from pathlib import Path


def emit(kind, text="", generation=0, **details):
    print(json.dumps(dict(kind=kind, text=text, generation=generation, **details)), flush=True)


def run():
    emit("loading", "正在导入推理库", stage=1)
    import numpy as np
    import sherpa_onnx

    parser = argparse.ArgumentParser()
    parser.add_argument("model", type=Path)
    parser.add_argument("language")
    parser.add_argument("threads", type=int)
    parser.add_argument("silence_ms", type=int)
    args = parser.parse_args()
    model = args.model
    emit("loading", "正在加载 ONNX 权重并初始化识别器", stage=2)
    recognizer = sherpa_onnx.OnlineRecognizer.from_transducer(
        tokens=str(model / "tokens.txt"),
        encoder=str(model / "encoder.int8.onnx"),
        decoder=str(model / "decoder.int8.onnx"),
        joiner=str(model / "joiner.int8.onnx"),
        num_threads=args.threads,
        enable_endpoint_detection=True,
        rule2_min_trailing_silence=args.silence_ms / 1000,
        provider="cpu",
    )

    def new_stream():
        stream = recognizer.create_stream()
        stream.set_option("language", args.language)
        return stream

    emit("loading", "正在创建识别流", stage=3)
    stream = new_stream()
    previous = ""
    generation = 0
    emit("ready")
    source = sys.stdin.buffer
    while header := source.read(1):
        if header == b"R":
            generation += 1
            stream = new_stream()
            previous = ""
            continue
        if header != b"A":
            raise ValueError("Invalid audio frame")
        # A length prefix keeps capture buffer size independent of model chunk size.
        length = int.from_bytes(source.read(4), "little")
        if not 0 < length <= 65536 or length % 2:
            raise ValueError("Invalid PCM length")
        data = source.read(length)
        if len(data) != length:
            return
        samples = np.frombuffer(data, dtype="<i2").astype(np.float32) / 32768
        stream.accept_waveform(16000, samples)
        while recognizer.is_ready(stream):
            started = time.monotonic_ns()
            emit("decodeStarted", generation=generation, startNS=started)
            recognizer.decode_stream(stream)
            emit("decode", generation=generation, startNS=started, endNS=time.monotonic_ns())
            text = recognizer.get_result(stream).strip()
            if text and text != previous:
                emit("partial", text, generation)
            previous = text
            if recognizer.is_endpoint(stream):
                if text:
                    emit("final", text, generation)
                recognizer.reset(stream)
                stream.set_option("language", args.language)
                previous = ""


if __name__ == "__main__":
    try:
        run()
    except Exception as error:
        emit("error", str(error))
        sys.exit(1)
