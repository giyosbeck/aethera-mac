"""F0: local TTS first-chunk latency (Piper RU/EN, Kokoro EN via sherpa-onnx) and "Jarvis" wake-word cost/accuracy.

Why: the voice picker must label each voice fast/natural honestly, and an always-on wake word must cost
almost no CPU while catching "Jarvis" and ignoring normal speech.
Run: bench/.venv/bin/python bench/bench_tts_kws.py
"""
import json
import pathlib
import time

import numpy as np
import sherpa_onnx
import soundfile as sf

ROOT = pathlib.Path(__file__).resolve().parent.parent
M = ROOT / "models"
AUDIO = ROOT / "bench" / "audio"


def piper(name: str) -> sherpa_onnx.OfflineTts:
    d = M / "tts" / name
    onnx = next(d.glob("*.onnx"))
    cfg = sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
        vits=sherpa_onnx.OfflineTtsVitsModelConfig(model=str(onnx), tokens=str(d / "tokens.txt"),
                                                   data_dir=str(d / "espeak-ng-data")),
        num_threads=2))
    return sherpa_onnx.OfflineTts(cfg)


def kokoro() -> sherpa_onnx.OfflineTts:
    d = M / "tts" / "kokoro-int8-en-v0_19"
    onnx = next(d.glob("*.onnx"))
    cfg = sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
        kokoro=sherpa_onnx.OfflineTtsKokoroModelConfig(model=str(onnx), voices=str(d / "voices.bin"),
                                                       tokens=str(d / "tokens.txt"),
                                                       data_dir=str(d / "espeak-ng-data")),
        num_threads=2))
    return sherpa_onnx.OfflineTts(cfg)


def tts_case(label: str, tts: sherpa_onnx.OfflineTts, text: str, sid: int = 0) -> dict:
    tts.generate(text, sid=sid)  # warm-up
    times = []
    for _ in range(3):
        t0 = time.perf_counter()
        a = tts.generate(text, sid=sid)
        times.append(time.perf_counter() - t0)
    audio_s = len(a.samples) / a.sample_rate
    ms = sorted(times)[1] * 1000
    return {"voice": label, "chars": len(text), "first_chunk_ms": round(ms), "audio_s": round(audio_s, 2),
            "rtf": round(ms / 1000 / audio_s, 3)}


def kws_run() -> list[dict]:
    d = M / "kws" / "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
    kw_file = ROOT / "bench" / "raw" / "keywords.txt"
    kw_file.parent.mkdir(exist_ok=True)
    # Keywords in the model's own BPE units (checked with bpe.model: JARVIS -> ▁JA R VI S); @label is returned on hit.
    kw_file.write_text("▁JA R VI S @JARVIS\n▁HE Y ▁JA R VI S @HEY_JARVIS\n")
    spotter = sherpa_onnx.KeywordSpotter(
        tokens=str(d / "tokens.txt"),
        encoder=str(next(d.glob("encoder-*.int8.onnx"))),
        decoder=str(next(d.glob("decoder-*.onnx"))),
        joiner=str(next(d.glob("joiner-*.int8.onnx"))),
        keywords_file=str(kw_file), num_threads=1, keywords_threshold=float(__import__("os").environ.get("KWS_T","0.25")), keywords_score=float(__import__("os").environ.get("KWS_S","1.0")))
    out = []
    for wav in sorted(AUDIO.glob("*.wav")):
        samples, sr = sf.read(str(wav), dtype="float32")
        s = spotter.create_stream()
        hits = []
        t0 = time.perf_counter()
        chunk = int(0.1 * sr)  # feed 100 ms at a time, like a live mic
        for i in range(0, len(samples), chunk):
            s.accept_waveform(sr, samples[i:i + chunk])
            while spotter.is_ready(s):
                spotter.decode_stream(s)
                r = spotter.get_result(s)
                if r:
                    hits.append(r)
                    spotter.reset_stream(s)
        s.accept_waveform(sr, np.zeros(int(0.5 * sr), dtype=np.float32))
        s.input_finished()
        while spotter.is_ready(s):
            spotter.decode_stream(s)
            r = spotter.get_result(s)
            if r:
                hits.append(r)
        cpu_s = time.perf_counter() - t0
        dur = len(samples) / sr
        out.append({"clip": wav.name, "audio_s": round(dur, 2), "detections": hits,
                    "cpu_pct_of_one_core": round(100 * cpu_s / dur, 2)})
    return out


def main() -> None:
    import sys
    if "--kws-only" in sys.argv:
        for r in kws_run():
            print(json.dumps(r, ensure_ascii=False))
        return
    en_short = "Yes, sir. Reminder set for five p.m."
    ru_short = "Слушаю, сэр. Напоминание на пять вечера готово."
    rows = [
        tts_case("piper en_GB-alba", piper("vits-piper-en_GB-alba-medium"), en_short),
        tts_case("piper ru_RU-dmitri", piper("vits-piper-ru_RU-dmitri-medium"), ru_short),
    ]
    k = kokoro()
    # kokoro-en-v0_19 has 11 voices (voices.bin = 11 x 523,264 bytes); sherpa-onnx order: 9 = bm_george, 10 = bm_lewis.
    rows.append(tts_case("kokoro bm_george", k, en_short, 9))
    rows.append(tts_case("kokoro bm_lewis", k, en_short, 10))
    for r in rows:
        print(json.dumps(r, ensure_ascii=False))
    for r in kws_run():
        print(json.dumps(r, ensure_ascii=False))


if __name__ == "__main__":
    main()
