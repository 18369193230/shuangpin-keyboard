#!/usr/bin/env python3
"""Build a full-pinyin dict.db from rime-ice dictionaries.

code is space-separated syllables ("ni hao", "xi an", "xian").
initials keeps zh/ch/sh ("zh g"); flat folds them ("z g") so
either abbreviation matches. No double-pinyin natural codes.
"""
import math
import os
import sqlite3
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "dict-src")
OUT = os.path.join(ROOT, "Keyboard", "bundled.db")

DIGRAPHS = {"zh": "z", "ch": "c", "sh": "s"}


def initial_of(syllable):
    for digraph in ("zh", "ch", "sh"):
        if syllable.startswith(digraph):
            return digraph
    return syllable[:1]


def load(name, min_weight):
    rows = []
    path = os.path.join(SRC, f"{name}.dict.yaml")
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.startswith("#") or "\t" not in line:
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 3:
                continue
            word, pinyin = parts[0], parts[1]
            try:
                weight = float(parts[2])
            except ValueError:
                continue
            if weight < min_weight:
                continue
            if not all("\u4e00" <= ch <= "\u9fff" for ch in word):
                continue
            if len(word) > 8:
                continue
            syllables = pinyin.split()
            if not syllables or any(not s.isalpha() for s in syllables):
                continue
            rows.append((word, syllables, weight))
    return rows


def main():
    cloud_out = None
    if len(sys.argv) > 2 and sys.argv[1] == "--cloud":
        cloud_out = sys.argv[2]
    if "--extended" in sys.argv:
        sources = (load("8105", 0) + load("base", 100)
                   + load("ext", 100))
    elif cloud_out:
        sources = load("8105", 0) + load("base", 1000)
    else:
        sources = load("8105", 0) + load("base", 1000)
    entries = {}
    for word, syllables, weight in sources:
        code = " ".join(syllables)
        initials = " ".join(initial_of(s) for s in syllables)
        flat = " ".join(DIGRAPHS.get(t, t) for t in initials.split())
        score = int(math.log10(weight + 1) * 1000)
        key = (code, word)
        if key not in entries or entries[key][0] < score:
            entries[key] = (score, initials, flat)
    out = cloud_out or OUT
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    if os.path.exists(out):
        os.remove(out)
    db = sqlite3.connect(out)
    db.execute(
        "CREATE TABLE entries ("
        "code TEXT NOT NULL, word TEXT NOT NULL, score INTEGER NOT NULL, "
        "initials TEXT NOT NULL, flat TEXT NOT NULL)")
    db.executemany(
        "INSERT INTO entries VALUES (?, ?, ?, ?, ?)",
        [(code, word, score, initials, flat)
         for (code, word), (score, initials, flat) in entries.items()],
    )
    db.execute("CREATE INDEX idx_code_word ON entries (code, score DESC, word)")
    db.execute("CREATE INDEX idx_word ON entries (word, score DESC)")
    db.execute("CREATE INDEX idx_initials ON entries (initials, score DESC)")
    db.execute("CREATE INDEX idx_flat ON entries (flat, score DESC)")
    db.commit()
    db.execute("VACUUM")
    db.close()
    print(f"entries={len(entries)} db_bytes={os.path.getsize(out)}")


if __name__ == "__main__":
    sys.exit(main())
