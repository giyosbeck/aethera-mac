#!/usr/bin/env python3
"""Lucide's icons (ISC, github.com/lucide-icons/lucide) → Aethera/Resources/Film/icons.json: the lines of every icon, and
which icon an ordinary word means.

Usage: film_icons.py icon-nodes.json tags.json OUT
"""
import json
import sys


def main():
    nodes, tags = (json.load(open(p)) for p in sys.argv[1:3])
    words = {}
    for name in sorted(nodes, key=lambda n: (n.count("-"), len(n))):
        for tag in [*name.split("-"), *tags.get(name, [])]:
            tag = tag.lower().strip()
            if tag.isalpha() and len(tag) > 2 and tag not in nodes:
                words.setdefault(tag, name)
    json.dump({"icons": nodes, "words": words}, open(sys.argv[3], "w"), ensure_ascii=False, separators=(",", ":"))
    print(len(nodes), "icons,", len(words), "words")


if __name__ == "__main__":
    main()
