#!/usr/bin/env python3
"""Collected styles + how each is drawn (map) + names → Aethera/Resources/Film/styles.json.

Usage: film_styles.py styles.json map.txt names.json OUT
"""
import json
import sys

ALIASES = {"chalkwhite": "paper", "ruledlight": "plain"}

# Display letters, their weight, the letters of the smaller text. macOS's own fonts only; where one has no Russian
# letters, the next in the list has.
NEXT = '"Avenir Next", sans-serif'
FONTS = {
    "sans": ('"Helvetica Neue", sans-serif', 800, None), "sansblack": ('"Arial Black", "Helvetica Neue", sans-serif', 900, '"Helvetica Neue", sans-serif'),
    "sf": ("-apple-system, sans-serif", 800, None), "round": ("ui-rounded, -apple-system, sans-serif", 800, None),
    "avenir": (NEXT, 800, None), "avenirblack": (NEXT, 900, None), "futura": (f"Futura, {NEXT}", 700, NEXT),
    "futurax": ('"Futura-CondensedExtraBold", Impact, sans-serif', 400, NEXT), "din": ('"DIN Alternate", sans-serif', 700, NEXT),
    "impact": ("Impact, sans-serif", 400, NEXT), "stencil": ("Impact, sans-serif", 400, NEXT), "phosphate": ("Phosphate, Impact, sans-serif", 400, NEXT),
    "superc": ("Superclarendon, Rockwell, serif", 700, NEXT), "rockwell": ("Rockwell, serif", 700, NEXT), "typew": ('"American Typewriter", serif', 700, NEXT),
    "mono": ("ui-monospace, Menlo, monospace", 700, None), "menlos": ("Menlo, monospace", 700, None), "georgia": ("Georgia, serif", 700, None),
    "didot": ('Didot, "PT Serif", Georgia, serif', 700, NEXT), "bodoni": ('"Bodoni 72", "PT Serif", Georgia, serif', 700, NEXT),
    "baskerville": ("Baskerville, serif", 700, None), "palatino": ("Palatino, serif", 700, None), "iowan": ('"Iowan Old Style", serif', 700, None),
    "hoefler": ('"Hoefler Text", serif', 700, None), "cochin": ("Cochin, serif", 700, None), "luminari": ("Luminari, serif", 400, "Palatino, serif"),
    "copper": ("Copperplate, serif", 700, "Palatino, serif"), "optima": ("Optima, Seravek, sans-serif", 700, NEXT),
    "marker": ('"Marker Felt", sans-serif', 700, '"Chalkboard SE", sans-serif'), "chalkboard": ('"Chalkboard SE", sans-serif', 700, None),
    "bradley": ('"Bradley Hand", cursive', 700, '"Chalkboard SE", sans-serif'), "noteworthy": ("Noteworthy, cursive", 700, NEXT),
    "snell": ('"Snell Roundhand", cursive', 700, "Palatino, serif"), "papyrusalt": ("Trattatello, fantasy", 400, "Palatino, serif"),
    "verdana": ("Verdana, sans-serif", 700, None),
}


def rgb(h):
    h = h.lstrip("#")
    return [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]


def hexed(c):
    return "#" + "".join(f"{round(min(1, max(0, x)) * 255):02x}" for x in c)


def light(h):
    lin = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in rgb(h)]
    return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]


def contrast(a, b):
    x, y = sorted((light(a), light(b)), reverse=True)
    return (x + 0.05) / (y + 0.05)


def mix(a, b, k):
    return hexed([x + (y - x) * k for x, y in zip(rgb(a), rgb(b))])


def reach(colour, ground, least):
    """The same hue, moved towards white or black until it can be read on the ground."""
    to = "#ffffff" if light(ground) < 0.18 else "#000000"
    for i in range(21):
        c = mix(colour, to, i / 20)
        if contrast(c, ground) >= least:
            return c
    return to


def vivid(h):
    c = rgb(h)
    return max(c) - min(c)


def palette(colors):
    bg, rest = colors[0], colors[1:]
    inks = sorted((c for c in rest if contrast(c, bg) >= 6 and vivid(c) < 0.45), key=lambda c: -contrast(c, bg))
    ink = inks[0] if inks else ("#ffffff" if contrast("#ffffff", bg) >= contrast("#141210", bg) else "#141210")
    if contrast(ink, bg) < 4.5:  # a middle ground carries no text: it is made deeper or paler
        bg = reach(bg, ink, 4.6) if ink == "#ffffff" else mix(bg, "#ffffff", 0.25)
    others = [c for c in rest if c != ink] or rest
    accent = max(others, key=lambda c: vivid(c) + min(contrast(c, bg), 6) / 6)
    second = next((c for c in others if c != accent), mix(accent, ink, 0.45))
    dark = light(bg) < 0.18
    return {"bg": bg, "ink": ink, "accent": reach(accent, bg, 4), "accent2": second, "sheet": mix(bg, "#ffffff", 0.1 if dark else 0.72)}


def row(style, names, parts):
    key, back, move, layout, plate, mark, font, *more = parts
    named = names.get(key, {})
    out = {"id": key, "group": {"three-d": "nature"}.get(style["group"], style["group"]), "title": {"en": style["title"], **{k: v[0] for k, v in named.items()}},
           "detail": {"en": style["detail"], **{k: v[1] for k, v in named.items()}}, **palette(style["colors"]),
           "backdrop": ALIASES.get(back, back), "motion": move, "layout": layout, "display": FONTS[font][0], "weight": FONTS[font][1],
           "text": FONTS[font][2] or FONTS[font][0], "brief": style["brief"], "best": style["best"]}
    if plate != "none":
        out["plate"] = plate
    if mark != "-":
        out["mark"] = mark
    for flag in more:
        if flag.startswith("big="):
            out["big"] = float(flag[4:])
        elif flag in ("caps", "slant", "lower", "chapters"):
            out[flag] = True
    if style.get("source"):
        out["source"] = f'{style["source"]} ({style["licence"]})'
    return out


def main():
    styles = {s["id"]: s for s in json.load(open(sys.argv[1]))}
    names = json.load(open(sys.argv[3]))
    out = [row(styles[line.split()[0]], names, line.split()) for line in open(sys.argv[2]) if line.strip()]
    json.dump(out, open(sys.argv[4], "w"), ensure_ascii=False, separators=(",", ":"))
    print(len(out), "styles")


if __name__ == "__main__":
    main()
