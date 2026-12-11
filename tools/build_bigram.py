#!/usr/bin/env python3
"""Build a character-successor table from the rime-ice dictionary.

Source: rime-ice cn_dicts (GPL-3.0), the same lexicon the keyboard
imports. Not an independent corpus. For each 2-character dictionary
word AB, count A→B weighted by 10**(score/1000). Keep the top 20
successors per character.

Tried as a beam path bonus (min(score/4, 1000), inside the existing
2000 sentence cap) on tools/eval/samples.jsonl, base dictionary,
boundary 9500:

  no bonus:  53/234 top-1
  with bonus: 45/234 top-1

It regressed diyigekw from 第一个夸 back to 地一个夸: 地→一 is an
attested pair, and the bonus paid for splitting 第一. Step 3 of the
plan was therefore not wired into the engine. This script is kept so
the attempt and the format can be rerun against a real corpus later.
A corpus table must not be able to outscore a dictionary word versus
its split; the 9500 boundary was fitted to prevent exactly that.
"""
import math
import sqlite3
import sys
from collections import defaultdict

def main():
    db = sqlite3.connect(sys.argv[1])
    counts = defaultdict(lambda: defaultdict(float))
    for word, score in db.execute(
            "SELECT word, MAX(score) FROM entries GROUP BY word"):
        if len(word) != 2:
            continue
        counts[word[0]][word[1]] += 10 ** (score / 1000)
    print(f"characters {len(counts)} "
          f"pairs {sum(min(20, len(v)) for v in counts.values())}")

if __name__ == "__main__":
    main()
