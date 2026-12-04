"""Expected phonemizer output for the Swift dizione port (AetheraTests/DizioneParityTests.swift).

    bench/.venv/bin/python -I bench/tinyvoca_parity.py DIZIONE_SRC models/tiny-voca/phonemizer \
        AetheraTests/Fixtures/dizione-parity.json

DIZIONE_SRC is a checkout of https://github.com/n4ze3m/dizione at the commit pinned in
scripts/install-tiny-voca.sh (its ``src`` folder is put on sys.path; nothing is installed).
Sentences: the TEXT lines of dizione's tests/data/tricky_sentences.txt plus bench/tinyvoca_sentences.txt.
For each one the fixture keeps the rewritten text and the words (to show where a difference starts)
and the token ids and stress the model gets.
"""

import json
import os
import sys
from pathlib import Path


def sentences(src_root):
    out = []
    tricky = Path(src_root) / "tests" / "data" / "tricky_sentences.txt"
    for line in tricky.read_text(encoding="utf-8").splitlines():
        if line.startswith("TEXT:"):
            out.append(("tricky", line[5:].strip()))
    extra = Path(__file__).with_name("tinyvoca_sentences.txt")
    for line in extra.read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            out.append(("extra", line.strip()))
    return out


ERRORS = ["🙂🙂", "Привет, как дела?", "…", "!!!", "   .  ", "😀 ok 😀", "Hello 世界"]


def layer_words(engine):
    """Words for the g2p and single-word layers: a fixed sample of the lexicon, the same words with regular
    endings and prefixes (the morphology rules), compounds of two words, and made-up spellings (the model)."""
    import random
    rng = random.Random(20261117)
    lexicon = sorted(w for w in engine.lexicon if w.isalpha() and w.isascii())
    sample = rng.sample(lexicon, 1500)
    letters = "abcdefghijklmnopqrstuvwxyz"
    made_up = sorted({"".join(rng.choice(letters) for _ in range(rng.randint(3, 11))) for _ in range(1500)})
    derived = []
    for w in sample[:1200]:
        derived.append(w + rng.choice(["s", "es", "ed", "ing", "ly", "ness", "less", "ful", "er", "ment", "'s", "able"]))
        derived.append(rng.choice(["un", "re", "dis", "over", "under", "non", "anti", "pre", "mis", "out"]) + w)
    compounds = [a + b for a, b in zip(sample[:300], sample[300:600]) if len(a) >= 4 and len(b) >= 4]
    special = ["kayleigh", "ryleighs", "coronavirus", "zubayr", "aethera", "giyosiddin", "okafor", "colour", "realise",
               "centre", "travelling", "theatre", "catalogue", "programme", "tchaikovsky", "przemyslaw", "ngozi"]
    g2p = sorted(set(sample[:1000] + made_up))
    words = sorted(set(sample + derived + compounds + made_up[:800] + special))
    return g2p, words


def main(src_root, data_dir, out_path):
    os.environ["DIZIONE_DATA"] = str(Path(data_dir).resolve())
    sys.path.insert(0, str(Path(src_root).resolve() / "src"))
    import dizione
    from dizione import normalize

    engine = dizione.get()
    identity = dizione.identity()
    cases = []
    for origin, text in sentences(src_root):
        case = {"origin": origin, "text": text}
        try:
            case["rewritten"] = engine.normalizer.rewrite(text)
            case["words"] = [("|" + t.mark) if isinstance(t, normalize.Punct) else
                             (("+" if t.attach else "") + t.text + ("*" if t.spell else "") + ("{}" if t.phones else ""))
                             for t in engine.normalizer.tokens(text)]
            result = dizione.phonemize(text)
            case["ids"] = list(result.ids)
            case["stress"] = list(result.stress)
        except ValueError as error:
            case["error"] = str(error)
        cases.append(case)
    for text in ERRORS:
        case = {"origin": "error", "text": text}
        try:
            result = dizione.phonemize(text)
            case["ids"], case["stress"] = list(result.ids), list(result.stress)
        except ValueError as error:
            case["error"] = str(error)
        cases.append(case)
    g2p, words = layer_words(engine)
    fixture = {"dizione_fingerprint": identity["fingerprint"], "version": dizione.VERSION, "cases": cases,
               "g2p": [[w, engine.model.predict(w)] for w in g2p],
               "words": [[w, " ".join(f"{p}{s}" for p, s in engine.word(w)[0]), engine.word(w)[1]] for w in words]}
    Path(out_path).write_text(json.dumps(fixture, ensure_ascii=False, indent=0), encoding="utf-8")
    print(f"{len(cases)} cases, fingerprint {identity['fingerprint']}")


if __name__ == "__main__":
    main(*sys.argv[1:4])
