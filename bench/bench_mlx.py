"""F0: routing latency + accuracy on MLX (mlx-lm), with the system prompt prefilled once and reused.

Usage: bench/.venv/bin/python bench/bench_mlx.py models/mlx/Qwen3.5-2B-4bit
MLX has no built-in JSON grammar here, so accuracy is measured on free greedy output parsed as JSON —
a stricter test than llama.cpp's constrained decoding (invalid JSON counts as wrong).
"""
import copy
import json
import pathlib
import re
import sys
import time

import mlx.core as mx
from mlx_lm import load, stream_generate
from mlx_lm.models.cache import make_prompt_cache

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from router_spec import SYSTEM, TESTS, check  # noqa: E402

MARK = "§§§USER§§§"


def gen(model, tok, prompt_ids, cache, max_tokens: int):
    """Returns (text, ttft_s, total_s, last_response)."""
    t0 = time.perf_counter()
    ttft, text, last = None, "", None
    for r in stream_generate(model, tok, prompt=prompt_ids, max_tokens=max_tokens, prompt_cache=cache):
        if ttft is None:
            ttft = time.perf_counter() - t0
        text += r.text
        last = r
    return text, ttft or 0.0, time.perf_counter() - t0, last


def parse(text: str):
    m = re.search(r"\{.*\}", text, re.S)
    if not m:
        return None
    try:
        return json.loads(m.group(0))
    except json.JSONDecodeError:
        return None


def main() -> None:
    path = sys.argv[1]
    t0 = time.perf_counter()
    model, tok = load(path)
    load_s = time.perf_counter() - t0

    msgs = [{"role": "system", "content": SYSTEM}, {"role": "user", "content": MARK}]
    full = tok.apply_chat_template(msgs, add_generation_prompt=True, tokenize=False, enable_thinking=False)
    prefix, suffix_tpl = full.split(MARK)
    prefix_ids = tok.encode(prefix, add_special_tokens=False)

    # Cold: whole prompt, no cache — what a first command costs if nothing is warm.
    cold_ids = tok.encode(prefix + "Hello" + suffix_tpl, add_special_tokens=False)
    _, cold_ttft, _, cold_r = gen(model, tok, cold_ids, make_prompt_cache(model), 8)

    # Warm: prefill the system prompt once, then reuse a copy of that cache for every command.
    base = make_prompt_cache(model)
    t1 = time.perf_counter()
    _, _, _, _ = gen(model, tok, prefix_ids, base, 1)
    prefix_fill_s = time.perf_counter() - t1
    # gen() appended one generated token to the cache; trim it so the cache holds exactly the prefix.
    for c in base:
        if hasattr(c, "trim") and c.is_trimmable():
            c.trim(1)

    rows = []
    for utt, tool, needles in TESTS:
        cache = copy.deepcopy(base)
        ids = tok.encode(utt + suffix_tpl, add_special_tokens=False)
        text, ttft, total, _ = gen(model, tok, ids, cache, 60)
        pred = parse(text)
        rows.append({"utt": utt, "pred": pred, "raw": text[:200], "ok": check(pred, tool, needles),
                     "ttft_ms": round(ttft * 1000), "wall_ms": round(total * 1000)})

    # Decode speed on a longer free answer (what a spoken reply costs per token).
    ans_ids = tok.encode(prefix + "Explain in 5 sentences what a calendar is." + suffix_tpl, add_special_tokens=False)
    _, _, _, ans_r = gen(model, tok, ans_ids, make_prompt_cache(model), 128)

    walls = sorted(r["wall_ms"] for r in rows)
    name = pathlib.Path(path).name
    raw = pathlib.Path(__file__).parent / "raw"
    raw.mkdir(exist_ok=True)
    (raw / f"route_mlx_{name}.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
    print(json.dumps({
        "runtime": "mlx", "model": name, "load_s": round(load_s, 2),
        "prefix_tokens": len(prefix_ids), "prefix_fill_ms": round(prefix_fill_s * 1000),
        "cold_ttft_ms": round(cold_ttft * 1000), "prefill_tps": round(cold_r.prompt_tps),
        "decode_tps": round(ans_r.generation_tps, 1),
        "p50_ms": walls[len(walls) // 2], "p90_ms": walls[int(len(walls) * 0.9)],
        "accuracy": f'{sum(r["ok"] for r in rows)}/{len(rows)}',
        "peak_mem_gb": round(mx.get_peak_memory() / 1e9, 2),
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()
