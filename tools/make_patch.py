#!/usr/bin/env python3
"""Diff two dictionary DBs into an incremental patch JSON.

Usage: make_patch.py OLD.db NEW.db FROM_VERSION TO_VERSION OUT.json
Upload OUT.json next to the dictionary and add to manifest.json:
  "patches": [{"from": "...", "to": "...", "url": "...",
               "sha256": "<printed>", "bytes": <printed>}]
The keyboard chains patches from the local version; if no chain
reaches the target version it falls back to the full download.
"""
import hashlib
import json
import sqlite3
import sys


def load(path):
    conn = sqlite3.connect(path)
    rows = conn.execute("SELECT code, word, score FROM entries").fetchall()
    conn.close()
    return {(code, word): score for code, word, score in rows}


def main():
    old_path, new_path, from_v, to_v, out = sys.argv[1:6]
    old, new = load(old_path), load(new_path)
    upserts = [[code, word, str(score)] for (code, word), score in new.items()
               if old.get((code, word)) != score]
    deletes = [[code, word] for (code, word) in old if (code, word) not in new]
    payload = {"from": from_v, "to": to_v,
               "upserts": sorted(upserts), "deletes": sorted(deletes)}
    data = json.dumps(payload, ensure_ascii=False,
                      separators=(",", ":")).encode()
    with open(out, "wb") as f:
        f.write(data)
    print(f"upserts={len(upserts)} deletes={len(deletes)} bytes={len(data)}")
    print("sha256=" + hashlib.sha256(data).hexdigest())


if __name__ == "__main__":
    main()
