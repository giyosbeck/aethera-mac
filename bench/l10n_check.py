#!/usr/bin/env python3
"""Localization coverage gate for Aethera's String Catalogs (ru + uz next to the English source).

Why: a key that is missing, stale, empty, still "needs review", or whose %-placeholders differ from the English source
silently falls back to English (or crashes a String(format:)) — on screen that looks like a half-translated app.

Usage: bench/l10n_check.py [--derived-data build/DD-l10n]
  With --derived-data the keys the Swift compiler extracted (SWIFT_EMIT_LOC_STRINGS .stringsdata) are compared with
  the catalog both ways. Exit code 1 on any failure.
"""
import argparse
import glob
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = [ROOT / "Aethera/Localizable.xcstrings", ROOT / "Aethera/InfoPlist.xcstrings"]
LANGS = ("ru", "uz")
RU_PLURAL = {"one", "few", "many", "other"}
SPEC = re.compile(r"%(?:(\d+)\$)?(?:[-+ 0#]*\d*(?:\.\d+)?)(lld|ld|d|@|lf|f|%)")
# Uzbek Latin: oʻ / gʻ take U+02BB only — never ASCII ', ‘, ’, backtick or ʼ (U+02BC, the glottal-stop letter).
UZ_BAD_OKINA = re.compile(r"[oOgG]['‘’`ʼ]")


def specs(s: str) -> list[str]:
    """Placeholder types in argument order (positional %2$@ sorted by index); %% ignored."""
    found = [(m.group(1), m.group(2)) for m in SPEC.finditer(s) if m.group(2) != "%"]
    if any(i for i, _ in found):
        return [t for _, t in sorted(found, key=lambda x: int(x[0] or 0))]
    return [t for _, t in found]


def values(loc: dict) -> list[tuple[str, str, str]]:
    """(form, state, value) for a plain unit or every plural form."""
    if "stringUnit" in loc:
        u = loc["stringUnit"]
        return [("", u.get("state", ""), u.get("value", ""))]
    plural = loc.get("variations", {}).get("plural", {})
    return [(form, v["stringUnit"].get("state", ""), v["stringUnit"].get("value", "")) for form, v in plural.items()]


def extracted_keys(dd: str) -> set[str]:
    keys = set()
    pattern = f"{dd}/Build/Intermediates.noindex/Aethera.build/**/*.stringsdata"
    for f in glob.glob(pattern, recursive=True):
        if "ExtractedAppShortcutsMetadata" in f:
            continue
        for item in json.load(open(f)).get("tables", {}).get("Localizable", []):
            keys.add(item["key"])
    if not keys:
        sys.exit(f"no extracted keys under {pattern} — build with SWIFT_EMIT_LOC_STRINGS=YES first")
    return keys


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--derived-data")
    args = ap.parse_args()
    problems: list[str] = []
    for path in CATALOGS:
        strings = json.load(open(path))["strings"]
        skipped = [k for k, e in strings.items() if e.get("shouldTranslate") is False]
        counts = {l: 0 for l in LANGS}
        for key, entry in strings.items():
            if entry.get("shouldTranslate") is False:
                continue
            source = entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value", key)
            for lang in LANGS:
                loc = entry.get("localizations", {}).get(lang)
                if not loc:
                    problems.append(f"{path.name}: [{lang}] missing: {key!r}")
                    continue
                forms = values(loc)
                if lang == "ru" and "variations" in loc and {f for f, _, _ in forms} != RU_PLURAL:
                    problems.append(f"{path.name}: [ru] plural needs one/few/many/other: {key!r}")
                ok = True
                for form, state, value in forms:
                    tag = f"[{lang}{'/' + form if form else ''}]"
                    if state != "translated" or not value.strip():
                        problems.append(f"{path.name}: {tag} state={state!r} empty={not value.strip()}: {key!r}")
                        ok = False
                    elif specs(value) != specs(source):
                        problems.append(f"{path.name}: {tag} placeholders {specs(value)} != {specs(source)}: {key!r}")
                        ok = False
                    elif lang == "uz" and UZ_BAD_OKINA.search(value):
                        problems.append(f"{path.name}: {tag} oʻ/gʻ must use U+02BB: {value!r}")
                        ok = False
                counts[lang] += ok
        total = len(strings) - len(skipped)
        print(f"{path.name}: {len(strings)} keys, {len(skipped)} not translatable {sorted(skipped)}; "
              + ", ".join(f"{l} {counts[l]}/{total}" for l in LANGS))
    if args.derived_data:
        catalog = set(json.load(open(CATALOGS[0]))["strings"])
        code = extracted_keys(args.derived_data)
        for k in sorted(code - catalog):
            problems.append(f"Localizable: in code, not in catalog: {k!r}")
        for k in sorted(catalog - code):
            problems.append(f"Localizable: in catalog, not in code (stale): {k!r}")
        print(f"compiler-extracted keys: {len(code)}; catalog keys: {len(catalog)}")
    for p in problems:
        print("FAIL", p)
    print("PASS" if not problems else f"{len(problems)} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
