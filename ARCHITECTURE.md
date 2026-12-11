# Candidate engine rewrite

Branch `rewrite/candidate-engine`, based on `fb4cc62` (main, app 1.0.55).
That commit stays the rollback baseline. Version number is unchanged.
Not packaged. Not device-verified.

## Score model

The table is still `entries(code, word, score)`. Cloud packages and the
incremental update path (manifest patches, AddonState rows + shadow)
are unchanged. The integer is no longer treated as one ranking key.

Three channels, applied by lane:

- **Frequency.** Stored score for a base row. For an addon overlay,
  the displaced base row's score from AddonState.shadow, or the
  neutral floor 4000 when the addon word is new. 4000 sits just under
  the daily cluster (记不住 4218, 你好 5522). Overlay identity is a
  `Set<Int>` of key hashes, not 105k Strings.
- **Source priority.** The stored addon score (8100–9200) is used only
  on the exact full-code lane. Typing an addon word's full code still
  ranks it first. Prefix and beam never see that score.
- **Personal.** `codeCounts[code][word]`, capped at 3400 (3×800 + 5×200).
  Keyed by the code the word was picked under, so 的 learned on `de`
  does not boost 的 under `di`. Legacy `userCounts` (word only) still
  loads and applies on the exact lane only, so existing learning is
  not wiped and cannot cross readings into beam.

## Lanes

`computeCandidates` merges lanes in this order. Order is the priority
rule; nothing is ranked by sneaking an insert index past another lane.

1. Learned phrases for this exact code (`userPhrases`, ~100000).
2. Exact full-code matches (stored score + legacy boost + code boost).
   For 3+ syllables the first 10 stay ahead of beam, so 记不住 beats
   a beam-assembled 级不住.
3. Beam sentences (frequency − boundary + collocation + code boost).
4. Remaining exact matches.
5. Fuzzy corrections, capped below the best exact score. No personal
   boost. `nihj` can still surface 你好; a correction cannot beat 呢.
6. Partial segments and prefix completion (frequency + code boost).
   A single letter is single-character only, so `a` does not offer 爱液.

## Sentence scoring

Replaces the flat −8500 / +2500.

- **Boundary cost 4500.** A dictionary word near the daily floor
  (4218) beats a split into two floor-level words:
  4218 + 4500 > 4200 + 4200. Derivation, not a tuned constant.
- **Collocation** is a quarter of the pair entry's own log-frequency,
  capped at 1500. It can recover a close call. It cannot close a
  5000-point frequency gap.
- **User bigram** is min(count, 4) × 400, max 1600, same bound.

## Concurrency

`Engine.accessLock` is the thread boundary. Public methods that touch
the db, caches, or learning state take it. Internal helpers assume
it is held. The odd-length path calls `candidatesLocked`, not
`candidates`, so it does not re-lock.

The controller owns a serial queue `shuangpin.candidates` and a
generation counter.

- A keystroke updates `buffer` and the preview on the main thread,
  then enqueues a search.
- The search captures the generation. If a newer keystroke has
  already bumped it, the search returns without querying.
- The result is applied on the main thread only if the generation
  and the buffer still match. A late result cannot overwrite a
  newer list.
- Space and return call `flushCandidateRefresh` on the calling
  thread. It bumps the generation first (any queued search is
  stale), then computes synchronously and uses that list to commit.
  It does not wait on the queue, so it cannot deadlock with a
  search that is waiting to hop back to main.

## Dictionary and learning migration

No schema change. Addon state files are read as before. Old
`user_counts.json`, `user_phrases.json`, and bigrams load as before.
New picks also write `user_code_counts.json`. Nothing is zeroed.

## Not verified

No device run. No CI. The checklist items below are the contract;
they are not claimed to pass until a device or a simulator run says so.
