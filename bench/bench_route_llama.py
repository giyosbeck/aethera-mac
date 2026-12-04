"""F0: routing latency + accuracy on llama.cpp (llama-server), with the system prompt kept in the prompt cache.

Usage: bench/.venv/bin/python bench/bench_route_llama.py models/gguf/Qwen3.5-2B-Q4_K_M.gguf [--cms 0|8192]
Prints one JSON line per model with p50/p90 wall time, cache behaviour (prompt tokens actually processed)
and accuracy on router_spec.TESTS. Raw per-command rows go to bench/raw/.
"""
import json
import pathlib
import statistics
import subprocess
import sys
import time
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from router_spec import SCHEMA, SYSTEM, TESTS, check  # noqa: E402

PORT = 8091


def post(path: str, body: dict, timeout: float = 120.0) -> dict:
    req = urllib.request.Request(
        f"http://127.0.0.1:{PORT}{path}", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def wait_ready(proc: subprocess.Popen, limit_s: float = 120.0) -> float:
    t0 = time.perf_counter()
    while time.perf_counter() - t0 < limit_s:
        if proc.poll() is not None:
            raise RuntimeError(f"llama-server exited with code {proc.returncode}")
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=1) as r:
                if r.status == 200:
                    return time.perf_counter() - t0
        except Exception:
            time.sleep(0.1)
    raise TimeoutError("llama-server did not become ready")


def rss_mb(pid: int) -> float:
    out = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return round(int(out) / 1024, 1) if out else -1.0


def route(utterance: str) -> tuple[dict | None, float, dict]:
    body = {
        "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": utterance}],
        "temperature": 0,
        "max_tokens": 60,
        "cache_prompt": True,
        "chat_template_kwargs": {"enable_thinking": False},
        "response_format": {"type": "json_schema", "json_schema": {"name": "route", "schema": SCHEMA}},
    }
    t0 = time.perf_counter()
    res = post("/v1/chat/completions", body)
    wall = time.perf_counter() - t0
    text = res["choices"][0]["message"]["content"]
    try:
        pred = json.loads(text)
    except json.JSONDecodeError:
        pred = None
    return pred, wall, res.get("timings", {})


def main() -> None:
    model = sys.argv[1]
    cms = sys.argv[sys.argv.index("--cms") + 1] if "--cms" in sys.argv else "0"
    cmd = [
        "llama-server", "-m", model, "-c", "4096", "-np", "1", "-ngl", "99", "-fa", "on", "-t", "4",
        "--ctx-checkpoints", "8", "--checkpoint-min-step", cms, "--port", str(PORT),
    ]
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        load_s = wait_ready(proc)
        _, cold_wall, cold_t = route("Hello")  # first call: full system-prompt prefill (uncached)
        rows = []
        for utt, tool, needles in TESTS:
            pred, wall, t = route(utt)
            rows.append({
                "utt": utt, "pred": pred, "ok": check(pred, tool, needles), "wall_ms": round(wall * 1000),
                "prompt_n": t.get("prompt_n"), "prompt_ms": t.get("prompt_ms"),
                "gen_n": t.get("predicted_n"), "gen_ms": t.get("predicted_ms"),
            })
        walls = sorted(r["wall_ms"] for r in rows)
        name = pathlib.Path(model).stem
        raw = pathlib.Path(__file__).parent / "raw"
        raw.mkdir(exist_ok=True)
        (raw / f"route_llama_{name}_cms{cms}.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
        print(json.dumps({
            "runtime": "llama.cpp", "model": name, "checkpoint_min_step": cms,
            "load_s": round(load_s, 2), "cold_first_call_ms": round(cold_wall * 1000),
            "cold_prompt_n": cold_t.get("prompt_n"),
            "p50_ms": walls[len(walls) // 2], "p90_ms": walls[int(len(walls) * 0.9)],
            "median_prompt_n": statistics.median(r["prompt_n"] or 0 for r in rows),
            "accuracy": f'{sum(r["ok"] for r in rows)}/{len(rows)}',
            "server_rss_mb": rss_mb(proc.pid),
        }, ensure_ascii=False))
    finally:
        proc.terminate()
        proc.wait(timeout=10)


if __name__ == "__main__":
    main()
