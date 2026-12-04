"""Reference Smart Turn v3.2 run, to validate the Swift port (Aethera/Audio/SmartTurn.swift).

Usage: bench/.venv/bin/python -I bench/smart_turn_ref.py OUT_DIR clip.wav [clip.wav ...]
Prints p(complete) per clip and writes OUT_DIR/<clip>.f32 — the 80x800 log-mel features (row-major, mel-major)
that `Aethera --selftest-turn` compares against.

The feature code below is vendored from pipecat's numpy port of transformers.WhisperFeatureExtractor:
Copyright (c) 2024-2026, Daily — SPDX-License-Identifier: BSD-2-Clause.
"""
import os
import sys
import wave

import numpy as np
import onnxruntime as ort
from numpy.lib.stride_tricks import sliding_window_view

MODEL = os.path.expanduser("~/Library/Application Support/Aethera/Models/smart-turn-v3.2-cpu.onnx")
SR, N_FFT, HOP, N_MELS = 16000, 400, 160, 80


def hz_to_mel(f):
    f = np.atleast_1d(np.asarray(f, dtype=np.float64))
    m = 3.0 * f / 200.0
    r = f >= 1000.0
    m[r] = 15.0 + np.log(f[r] / 1000.0) * (27.0 / np.log(6.4))
    return m


def mel_to_hz(m):
    m = np.atleast_1d(np.asarray(m, dtype=np.float64))
    f = 200.0 * m / 3.0
    r = m >= 15.0
    f[r] = 1000.0 * np.exp((np.log(6.4) / 27.0) * (m[r] - 15.0))
    return f


def mel_filters():
    mels = np.linspace(hz_to_mel(0.0)[0], hz_to_mel(SR / 2)[0], N_MELS + 2)
    ff = mel_to_hz(mels)
    fft = np.linspace(0, SR // 2, N_FFT // 2 + 1)
    diff = np.diff(ff)
    slopes = ff[None, :] - fft[:, None]
    down = -slopes[:, :-2] / diff[:-1]
    up = slopes[:, 2:] / diff[1:]
    w = np.maximum(0, np.minimum(down, up))
    return w * (2.0 / (ff[2:N_MELS + 2] - ff[:N_MELS]))[None, :]


def features(audio):
    n = SR * 8
    x = audio[-n:] if len(audio) > n else np.pad(audio, (n - len(audio), 0))
    x = x.astype(np.float32)
    x = (x - x.mean()) / np.sqrt(x.var() + 1e-7)
    padded = np.pad(x.astype(np.float64), (N_FFT // 2, N_FFT // 2), mode="reflect")
    win = np.hanning(N_FFT + 1)[:-1]
    frames = sliding_window_view(padded, N_FFT)[::HOP]
    power = np.abs(np.fft.rfft(frames * win, axis=-1)) ** 2
    mel = np.maximum(1e-10, mel_filters().T @ power.T)
    log = np.log10(mel)[:, :-1]
    log = np.maximum(log, log.max() - 8.0)
    return ((log + 4.0) / 4.0).astype(np.float32)


def read_wav(path):
    w = wave.open(path)
    assert w.getframerate() == SR and w.getnchannels() == 1 and w.getsampwidth() == 2, path
    return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768.0


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    sess = ort.InferenceSession(MODEL)
    for path in sys.argv[2:]:
        f = features(read_wav(path))
        p = sess.run(None, {"input_features": f[None]})[0][0].item()
        f.tofile(os.path.join(out, os.path.basename(path) + ".f32"))
        print(f"{os.path.basename(path)}\tp={p:.4f}")


if __name__ == "__main__":
    main()
