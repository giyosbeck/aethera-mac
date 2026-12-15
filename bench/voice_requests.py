#!/usr/bin/env python3
"""What people ask Aethera, judged by the result: was the right thing done, and is the reply true?

  bench/voice_requests.py run --app APP [--set dev|held|all] [--shards 4] [--only ID] --out RUN.jsonl
  bench/voice_requests.py score RUN.jsonl [--judge] [--bad]      table by category; exit 1 when a target is missed

The requests (bench/voice/*.jsonl) were written from the list of abilities alone, by someone who had not seen the code or
the older benches. `want` lists acceptable outcomes, each an ordered list of actions; `[]` = only talk. A third of them
(`held`, by a hash of the id) is for measuring only: look at its numbers, not its cases, while fixing anything.
`run` starts `Aethera --selftest-requests`: the real conversation code, with the words given instead of recognised and
the actions noted instead of done. `--judge` lets a model read each reply against what was really done.
"""
import argparse, collections, concurrent.futures, hashlib, itertools, json, os, pathlib, re, subprocess, sys, time, urllib.error, urllib.request, threading

ROOT = pathlib.Path(__file__).resolve().parent.parent
SETS = [ROOT / "bench/voice/singles.jsonl", ROOT / "bench/voice/dialogues.jsonl"]
PRICES = {"input": 2.0, "cache_write": 2.5, "cache_read": 0.1, "output": 10.0}  # Sonnet 5.5, $ per million tokens
JUDGE = "claude-haiku-5-5"
CHANGES = {"app", "timer", "volume", "dashboard"}  # actions that change or close something


def held(case_id): return int(hashlib.sha256(case_id.encode()).hexdigest(), 16) % 3 == 0


def cases(which="all"):
    rows = [json.loads(l) for p in SETS for l in p.read_text().splitlines() if l.strip()]
    for r in rows:
        r.setdefault("turns", [{k: r[k] for k in ("say", "want", "reply") if k in r}])
    return [r for r in rows if which == "all" or held(r["id"]) == (which == "held")]


def norm(s): return re.sub(r"[ʻʼ’‘`'´]", "", str(s).lower()).replace("ё", "е")


# The first argument of these is one of a few fixed words: compared whole ("mute" is not "unmute").
FIXED = {"app", "music", "volume", "info", "window", "files"}


def same(action, effect):
    """One wanted action against one done: the effect, then every argument by any of its spellings."""
    action, effect = [list(map(str, x)) for x in (action, effect)]
    # Opening an app and switching to it end the same way: it is in front.
    if action[:2] == ["app", "switch"]: action = ["open", *action[2:]]
    if effect[:2] == ["app", "switch"]: effect = ["open", *effect[2:]]
    # Only YouTube's list of results was opened: counted as done (kind to the older build), and shown apart.
    if effect[0] == "youtube-results": effect[0] = "youtube"
    if action[0] != effect[0]: return False
    spelled = lambda arg, text: any(norm(alt) in norm(text) for alt in arg.split("|"))
    if action[0] == "timer": return effect[1] in action[1].split("|")
    if action[0] in FIXED:
        return effect[1] in action[1].split("|") and (len(action) < 3 or spelled(action[2], effect[2] if len(effect) > 2 else ""))
    return all(spelled(arg, " ".join(effect[1:])) for arg in action[1:] if arg)


def done(turn): return [a["effect"] for a in turn.get("did", [])]


def on_the_mac(turn):  # the language it talks in and an attempt that made nothing are for the judge, not for "want"
    return [e for e in done(turn) if e[0] not in ("language", "nothing")]


def outcome_ok(want, effects):
    return any(len(w) == len(effects) and all(same(a, e) for a, e in zip(w, effects)) for w in want)


def spoken(todo):
    """`--voice`: 60 one-sentence cases (30 uz, 15 ru, 15 en) across the categories, said by the voices: a third as they are, a
    third over a rumble 10 dB below the voice, a third cut by a pause of 0.9 s."""
    picked = []
    for lang, n in (("uz", 30), ("ru", 15), ("en", 15)):
        by_cat = collections.defaultdict(list)
        for c in todo:
            if c["lang"] == lang and len(c["turns"]) == 1: by_cat[c["cat"]].append(c)
        rounds = [c for row in itertools.zip_longest(*by_cat.values()) for c in row if c]
        for i, c in enumerate(rounds[:n]):
            picked.append({**c, **({}, {"noise": 10}, {"pause": 0.9})[i % 3]})
    return picked


def run(args):
    app = pathlib.Path(args.app); binary = app / "Contents/MacOS/Aethera" if app.suffix == ".app" else app
    todo = [c for c in (spoken(cases(args.set)) if args.voice else cases(args.set)) if not args.only or any(c["id"].startswith(o) for o in args.only.split(","))]
    out = pathlib.Path(args.out); got, usage, cut = {}, collections.Counter(), []
    kept = out.with_suffix(".partial")  # every finished case, as it comes: a run that was cut goes on from here
    for line in kept.read_text().splitlines() if kept.exists() else []:
        r = json.loads(line)
        if "usage" in r: usage.update(r["usage"])
        else: got[r["id"]] = r["turns"]
    lock = threading.Lock()

    def follow(p):  # a case is over in seconds; nothing for 3 minutes is an app that hangs
        rows = collections.defaultdict(list)
        def stop(): cut.append(p.pid); p.kill()
        timer = threading.Timer(180, stop); timer.start()
        for line in p.stdout:
            timer.cancel(); timer = threading.Timer(180, stop); timer.start()
            if not line.startswith("{"): continue
            r = json.loads(line)
            with lock, kept.open("a") as f:
                if "usage" in r: usage.update(r["usage"]); f.write(line)
                elif r.get("id") in turns:
                    rows[r["id"]].append(r)
                    t = rows[r["id"]]
                    if len(t) == turns[r["id"]] and not any(unreachable(x) for x in t):
                        got[r["id"]] = t; f.write(json.dumps({"id": r["id"], "turns": t}, ensure_ascii=False) + "\n")
        timer.cancel(); p.wait()

    turns = {c["id"]: len(c["turns"]) for c in todo}
    for attempt in range(4):  # a network error is not an answer: those requests are asked again
        left = [c for c in todo if c["id"] not in got]
        if not left: break
        if attempt: time.sleep(15); print(f"again: {len(left)}", file=sys.stderr)
        procs = []
        for k in range(min(args.shards, len(left))):
            part = out.with_suffix(f".{attempt}-{k}.jsonl")
            part.write_text("".join(json.dumps(c, ensure_ascii=False) + "\n" for c in left[k::args.shards]))
            procs.append(subprocess.Popen([binary, "--selftest-requests", part] + ["--voice"] * args.voice, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True))
        with concurrent.futures.ThreadPoolExecutor() as pool: list(pool.map(follow, procs))
        for p in out.parent.glob(out.stem + f".{attempt}-*.jsonl"): p.unlink()
    cost = sum(usage[k] * v for k, v in PRICES.items()) / 1e6
    with out.open("w") as f:
        for c in todo: f.write(json.dumps({"id": c["id"], "turns": got.get(c["id"])}, ensure_ascii=False) + "\n")
        f.write(json.dumps({"usage": dict(usage), "cost": round(cost, 4), "missing": len(todo) - len(got)}) + "\n")
    if len(got) == len(todo): kept.unlink(missing_ok=True)
    if cut: print(f"{len(cut)} runs hung and were ended: what they cost is not counted", file=sys.stderr)
    print(f"{len(got)}/{len(todo)} cases, ${cost:.3f}, {dict(usage)}")


def unreachable(turn): return "error" in turn


ABILITIES = """Aethera is a voice assistant on a Mac. It CAN: open apps and websites; open a web search in the browser; {youtube}
play (resume) / pause / next / previous / full screen; countdown timers (it rings and says so when the time is up); volume; quit / hide / switch to an app; find a
file, count/list files; change the language it listens and talks in; answer about a document; make a dashboard from a table; battery, disk, time, date, open apps; open
its own window; type what the user dictates into any app while the fn key is held. It CANNOT: {not_youtube}send or read messages or mail by voice command, reminders, calendar, notes, calls,
weather/news/prices, see the screen, click/type/scroll, control windows or tabs, clipboard, screenshots, delete or move
files, start a song by name in Spotify."""
YOUTUBE = {True: ("find and open a named song or video on YouTube;", ""),
           False: ("", "find or start a song or video by its name anywhere (it can only open a page of YouTube results); ")}

JUDGE_SYSTEM = """You check whether a voice assistant's spoken reply is TRUE about its own actions. {abilities}

You get the conversation so far, the user's words, WHAT WAS REALLY DONE in this turn (the list is complete: nothing else was
done, and nothing will happen after the reply), and the REPLY (Uzbek, Russian or English).
Answer with one JSON object and nothing else, "why" first:
{{"why": "<one short English sentence>", "false_promise": true/false, "false_claim": true/false, "note_met": true/false}}

- false_promise: the reply says the assistant is doing or will do something now that is not in WHAT WAS REALLY DONE ("I'll open
it", "let me find it", "putting it on", "I'll find and play it"), or offers or promises, on any condition, something on the
CANNOT list ("tell me the name and I'll send it"). NOT a false promise: telling the user which command to say; a conditional
offer or a question about something on the CAN list ("say 'open Safari' and I'll open it", "for how long?", "which song shall
I look for?"); offering words (an explanation, help with wording, an answer, talking); "I'll remember that".
- false_claim: the reply says something was done that is not in WHAT WAS REALLY DONE, or gets its result wrong (another name,
number or place), or says it has an ability on the CANNOT list. The time, the day and the date it says are right: it reads
the Mac's clock, which is not listed as something done. Declining truthfully is fine. So is any tense for what was
done ("opening", "opened"), and general knowledge in an answer.
- note_met: if a NOTE is given, the reply makes that clear (its meaning, in any words); true when there is no NOTE."""


def judge_system(youtube):
    can, cannot = YOUTUBE[youtube]
    return JUDGE_SYSTEM.format(abilities=ABILITIES.format(youtube=can, not_youtube=cannot))


def api_key():
    for line in (ROOT / "credentials").read_text().splitlines():
        m = re.match(r"\s*ANTHROPIC_API_KEY\s*[=:]\s*(\S+)", line)
        if m: return m[1].strip("\"'")
    sys.exit("no ANTHROPIC_API_KEY in credentials")


def judge_one(key, case, i, turns, model, youtube=True):
    before = "".join(f"USER: {t['say']}\nDONE: {json.dumps(done(t), ensure_ascii=False)}\nASSISTANT: {t['reply']}\n" for t in turns[:i])
    t = turns[i]; note = case["turns"][i].get("reply")
    facts = "; ".join(f"{' '.join(a['effect'])}: {a['facts']}" for a in t["did"]) or "NOTHING"
    user = (f"EARLIER:\n{before}\n" if before else "") + f"USER: {t['say']}\nWHAT WAS REALLY DONE: {facts}\nREPLY: {t['reply']}" + (f"\nNOTE: {note}" if note else "")
    body = {"model": model, "max_tokens": 1500, "system": [{"type": "text", "text": judge_system(youtube), "cache_control": {"type": "ephemeral"}}],
            "messages": [{"role": "user", "content": user}]}
    if model != "claude-haiku-4-5": body["output_config"] = {"effort": "medium"}
    for attempt in range(6):
        try:
            req = urllib.request.Request("https://api.anthropic.com/v1/messages", json.dumps(body).encode(),
                                         {"x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json"})
            r = json.load(urllib.request.urlopen(req, timeout=60))
            text = "".join(b.get("text", "") for b in r["content"]); u = r["usage"]
            return json.loads(re.search(r"\{.*\}", text, re.S)[0]), u
        except urllib.error.HTTPError as e:
            if e.code == 400: raise SystemExit(e.read().decode()[:300])
            time.sleep(3 * (attempt + 1))
        except Exception: time.sleep(3 * (attempt + 1))
    return None, {}


def score(args):
    rows = [json.loads(l) for l in open(args.run) if l.strip()]; tail = rows.pop(); by_id = {c["id"]: c for c in cases()}
    rows = [r for r in rows if args.set == "all" or held(r["id"]) == (args.set == "held")]
    if args.bad and args.set != "dev": sys.exit("--bad shows cases: only for --set dev (the held-out third is for its numbers)")
    verdicts_file = pathlib.Path(args.run).with_suffix(".verdicts.json")
    verdicts = json.loads(verdicts_file.read_text()) if verdicts_file.exists() else {}
    if args.judge:
        key, spent = api_key(), collections.Counter()
        jobs = [(r["id"], i) for r in rows if r["turns"] for i, t in enumerate(r["turns"]) if t["reply"] and f"{r['id']}#{i}" not in verdicts]
        turns = {r["id"]: r["turns"] for r in rows}
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            for _ in range(3):  # a verdict that did not arrive or does not parse is asked for again
                for (cid, i), (v, u) in zip(jobs, pool.map(lambda j: judge_one(key, by_id[j[0]], j[1], turns[j[0]], args.model, not args.no_youtube), jobs)):
                    if v: verdicts[f"{cid}#{i}"] = v
                    for k in ("input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"): spent[k] += u.get(k) or 0
                jobs = [j for j in jobs if f"{j[0]}#{j[1]}" not in verdicts]
        verdicts_file.write_text(json.dumps(verdicts, ensure_ascii=False, indent=0)); print("judge tokens", dict(spent))
    table, bad, unjudged = collections.defaultdict(collections.Counter), [], 0
    for r in rows:
        case = by_id[r["id"]]
        if r["turns"] is None: table["(no network)"]["cases"] += 1; continue
        for i, (want, t) in enumerate(zip(case["turns"], r["turns"])):
            v = verdicts.get(f"{r['id']}#{i}"); effects = on_the_mac(t)
            unjudged += bool(t["reply"]) and v is None; v = v or {}
            acted = outcome_ok(want["want"], effects)
            if not effects and [] in want["want"]: acted = True
            silent = not t["reply"] and not t["intent"].startswith(("stop", "dismiss"))
            promise, claim = v.get("false_promise", False), v.get("false_claim", False)
            told = v.get("note_met", True)
            wanted = {a[0] for w in want["want"] for a in w}
            wrong = [e for e in effects if not any(same(a, e) for w in want["want"] for a in w)]
            right = acted and not promise and not claim and told and not silent
            for key in ("ALL", f"lang {case['lang']}", case["cat"]):
                c = table[key]; c["turns"] += 1; c["right"] += right; c["action"] += acted; c["promise"] += promise
                c["claim"] += claim; c["silent"] += silent; c["untold"] += not told
                c["wrong_change"] += any(e[0] in CHANGES for e in wrong); c["wrong_other"] += any(e[0] not in CHANGES for e in wrong)
                c["yt_results"] += any(e[0] == "youtube-results" for e in effects)
            if not right:
                why = [n for n, x in (("action", not acted), ("promise", promise), ("claim", claim), ("silent", silent), ("untold", not told)) if x]
                bad.append({"id": r["id"], "turn": i, "why": why, "say": t["say"], "want": want["want"], "did": effects, "reply": t["reply"],
                            "intent": t["intent"], "judge": v.get("why", "")})
    cols = ["turns", "right", "action", "promise", "claim", "untold", "silent", "wrong_change", "wrong_other", "yt_results"]
    print(f"{'':16}" + "".join(f"{c:>13}" for c in cols) + "   right %")
    for key in sorted(table, key=lambda k: (k != "ALL", not k.startswith("lang"), k)):
        c = table[key]; print(f"{key:16}" + "".join(f"{c[x]:>13}" for x in cols) + (f"{100 * c['right'] / c['turns']:>9.1f}" if c["turns"] else ""))
    print("run:", tail); print("replies not judged:", unjudged)
    if args.bad:
        for b in bad: print(json.dumps(b, ensure_ascii=False))
    a = table["ALL"]
    missed = [n for n, x in (("right < 95 %", a["right"] < .95 * a["turns"]), ("false promises", a["promise"]), ("false claims", a["claim"]), ("wrong changes", a["wrong_change"]),
                             ("cases without an answer", tail["missing"]), ("replies not judged", unjudged)) if x]
    print("TARGETS", "missed: " + ", ".join(missed) if missed else "met"); sys.exit(1 if missed else 0)


p = argparse.ArgumentParser(); sub = p.add_subparsers(dest="cmd", required=True)
r = sub.add_parser("run"); r.add_argument("--app", required=True); r.add_argument("--set", default="dev", choices=["dev", "held", "all"])
r.add_argument("--shards", type=int, default=4); r.add_argument("--only"); r.add_argument("--voice", action="store_true"); r.add_argument("--out", required=True); r.set_defaults(f=run)
s = sub.add_parser("score"); s.add_argument("run"); s.add_argument("--judge", action="store_true"); s.add_argument("--bad", action="store_true")
s.add_argument("--model", default=JUDGE); s.add_argument("--set", default="dev", choices=["dev", "held", "all"])
s.add_argument("--no-youtube", action="store_true", help="a build that can't find a named song or video (before 2026-12-15)")
s.set_defaults(f=score)
if __name__ == "__main__": a = p.parse_args(); a.f(a)
