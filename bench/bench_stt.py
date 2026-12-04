"""F0: Parakeet TDT 0.6B v3 (int8 ONNX, CPU via sherpa-onnx) — transcription latency and text on RU/EN clips.

Why: STT sits on the critical path of the ≤1 s budget. This CPU number is an UPPER bound — the shipped app
runs Parakeet on the Neural Engine via FluidAudio (CoreML), which should be faster and frees the CPU.
Run: bench/.venv/bin/python bench/bench_stt.py
"""
import json
import pathlib
import time

import sherpa_onnx
import soundfile as sf

ROOT = pathlib.Path(__file__).resolve().parent.parent
D = next((ROOT / "models" / "stt").glob("sherpa-onnx-nemo-parakeet-tdt-0.6b-v3*"))


def main() -> None:
    t0 = time.perf_counter()
    rec = sherpa_onnx.OfflineRecognizer.from_transducer(
        encoder=str(next(D.glob("encoder*.onnx"))), decoder=str(next(D.glob("decoder*.onnx"))),
        joiner=str(next(D.glob("joiner*.onnx"))), tokens=str(D / "tokens.txt"),
        model_type="nemo_transducer", num_threads=4)
    load_s = time.perf_counter() - t0
    print(json.dumps({"model": D.name, "load_s": round(load_s, 2)}))
    for wav in sorted((ROOT / "bench" / "audio").glob("*.wav")):
        samples, sr = sf.read(str(wav), dtype="float32")
        times, text = [], ""
        for _ in range(3):
            s = rec.create_stream()
            s.accept_waveform(sr, samples)
            t = time.perf_counter()
            rec.decode_stream(s)
            times.append(time.perf_counter() - t)
            text = s.result.text
        dur = len(samples) / sr
        ms = sorted(times)[1] * 1000
        print(json.dumps({"clip": wav.name, "audio_s": round(dur, 2), "decode_ms": round(ms),
                          "rtf": round(ms / 1000 / dur, 3), "text": text}, ensure_ascii=False))


if __name__ == "__main__":
    main()
