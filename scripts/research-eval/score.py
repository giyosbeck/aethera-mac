"""Scores a research report (HTML) against a key-fact list: which facts it states, how many sources it cites.
Usage: python3 -I score.py <facts.json> <report.html>"""
import html, json, re, sys

facts = json.load(open(sys.argv[1], encoding="utf-8"))
raw = open(sys.argv[2], encoding="utf-8").read()
sources = len(re.findall(r'<li id="?s\d+', raw))
text = html.unescape(re.sub(r"<[^>]+>", " ", raw)).lower().replace("ё", "е")
text = re.sub(r"\s+", " ", text)
hit = [f for f in facts["facts"] if re.search(f["re"], text, re.I)]
miss = [f for f in facts["facts"] if f not in hit]
print(f"facts {len(hit)}/{len(facts['facts'])} ({100 * len(hit) // len(facts['facts'])}%), sources {sources}")
for f in miss:
    print("  missing:", f["fact"])
