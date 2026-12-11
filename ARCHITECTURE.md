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
  `Set<Int>` of key hashes, not 105k Strings. Coverage caveat: only
  about 12% of overlay rows (12851 of 104918) displaced a base row
  and have a shadow score; the other ~88% (poetry rows are the bulk)
  sit at the 4000 floor on prefix/beam/association lanes, so
  composing a poetry line through beam is weaker than typing its
  full code on the exact lane. That is the accepted trade-off for
  keeping source priority out of those lanes.
- **Source priority.** The stored addon score (8100–9200) is used only
  on the exact full-code lane. Typing an addon word's full code still
  ranks it first. Prefix, beam, partial, association, fuzzy and
  mixed lanes all rank by frequency, never by that score.
- **Personal.** `codeCounts[code][word]`, capped at 3400 (3×800 + 5×200),
  decaying on the same 7/30-day brackets as legacy boost (pick times
  in `user_code_count_times.json`; counts recorded before times
  existed take the middle factor). Keyed by the code the word was
  picked under, so 的 learned on `de` does not boost 的 under `di`.
  Legacy `userCounts` (word only) still loads and applies on the
  exact lane only, so existing learning is not wiped and cannot
  cross readings into beam. Forgetting a word clears both.

## Lanes

`computeCandidates` merges lanes in this order. Order is the priority
rule; nothing is ranked by sneaking an insert index past another lane.

1. Learned phrases for this exact code (`userPhrases`, ~100000).
2. Exact full-code matches (stored score + legacy boost + code boost).
   For 3+ syllables the first 10 stay ahead of beam, so 记不住 beats
   a beam-assembled 级不住.
3. Beam sentences (frequency − boundary + collocation + code boost).
4. Remaining exact matches.
5. Fuzzy corrections (frequency − 2600), capped below the best exact
   score. No personal boost. `nihj` can still surface 你好
   (frequency 5522 − 2600 beats the other variants); a correction
   cannot beat 呢.
6. Partial segments and prefix completion (frequency + code boost).
   A single letter is single-character only, so `a` does not offer 爱液.

## Sentence scoring

Replaces the flat −8500 / +2500.

- **Boundary cost 9500** per word. This is a fitted constant, not a
  derived bound: a split path also collects per-word codeBoost (up
  to +3400) and collocation/bigram bonuses, and competes against
  long entries whose frequency can sit at the 4000 floor, so no
  value makes splitting never pay. 9500 was fitted on the merged
  dictionary with a 40-sentence sample (2026-12-11 local
  simulation): top-1 exact segmentation 10/40 at the first
  calibration 4500 (diyigekw came out as 地一个夸, each extra word
  netting +2000–3000), 30/40 at 9500, diyigekw/diyipirf both start
  with 第一. Known cost: bias toward fewer, longer words (two
  5700 daily words lose to a 4200 long entry by 2300), same bias
  as the old flat −8500, slightly stronger.
- **Collocation** is a quarter of the pair entry's frequency-lane
  score, capped at 1000 per boundary. **User bigram** is
  min(count, 4) × 400. Combined collocation + bigram bonus over a
  whole sentence is capped at 2000, so overlapping pairs
  (地一 + 一个) cannot double-count past the boundary cost.

## Concurrency

`Engine.accessLock` is the thread boundary. Every public method that
touches the db, caches, or learning state takes it: candidate
search, learning (one `learnSelection` entry per pick), associations,
cache clearing, frequency reset, persistence snapshot/prune, and
dictionary open/swap/import bookkeeping. Internal `*Unlocked`
helpers assume it is held. The odd-length path calls
`candidatesLocked`, not `candidates`, so it does not re-lock.
Dictionary swap holds the lock for the whole file swap (a background
search waits; it must never step a finalized statement or use a
closed db) and fires its completion after unlocking. After a swap
records versions and saves addon state, the overlay index is
reloaded and layering caches dropped, so score lanes apply
immediately after an addon import, not after a restart.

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
  search that is waiting to hop back to main; it may wait on
  `accessLock` for one in-flight search. If the strip already
  shows this buffer's result against the current dictionary
  generation, flush skips the recompute. A tap on a list that
  still belongs to a previous buffer flushes first and picks the
  same position in the fresh list.

## Dictionary and learning migration

No schema change. Addon state files are read as before. Old
`user_counts.json`, `user_phrases.json`, and bigrams load as before.
New picks also write `user_code_counts.json` and
`user_code_count_times.json` (decay times; counts without a time
decay at the middle factor). Code-keyed counts are pruned to the
3000 most recent pairs past 4000, same bound as legacy counts.
Nothing is zeroed.

## Not verified

No device run. No CI. The checklist items below are the contract;
they are not claimed to pass until a device or a simulator run says so.

## Eval (corrected)

`tools/eval_rank.py` beam now matches `bestSentences`: dp is indexed
by the landing syllable, and `dp[i+1]` is cut to 40 after position i.
The 53/234 figure from 161e9ec measured a different engine and is void.

`keepSegment` was dead code. A segment is one code length, and
`length(code) == 2*length(word)` for every dictionary row, so single
characters and longer words never share a pool. The 2/4/2 split never
ran. It has been removed. Beam and partial are `prefix(8)` plus the
learned-phrase slot again.

Corrected baseline, base dictionary, boundary 9500, 234 rankable
samples: **171/234 (73.1%)**.

- diyigekw → 第一个夸
- diyipirf → 第一批人
- jibuvu → 记不住
- nihk → 你好
- ne → 呢
- dmha → 点哈

Character-successor table from rime-ice 2-character words (GPL-3.0),
4525 characters, 42620 pairs, `tools/build_bigram.py`. Bonus is
`min(table[last][next], cap)` on a single-character boundary, then
the sentence cap of 2000. Three caps, same samples:

- cap 250: 169/234, diyigekw still 第一个夸, jibuvu still 记不住
- cap 500: 166/234, same two
- cap 1000: 164/234, same two

Below baseline at every cap, so not wired in. boundaryCost stays 9500;
nothing in this round earned a refit.

Per-length keep, offline only, engine unchanged. Fetch is 40 by
stored score. On the base dictionary, codes with more than 8 rows:
length 1 = 73%, length 2 = 1%, length 3 = 0%, length 4 = 0%. So a
keep above 8 only has rows to take for single characters and a thin
slice of 2-character words.

- 8/8/8/8: 171/234, 1540 expansions/sentence
- 4/12/8/8: 171/234, 798 expansions/sentence
- 6/12/10/8: 171/234, 1228 expansions/sentence

No top-1 change. Recommendation: leave keep at 8. Raising length 2–4
cannot see rows the dictionary does not have; raising length 1 grows
the path count for no gain on this set.


## Full coverage and segment correction

Lane for 3+ syllables is exact top 5, then beam top 5, then the rest.
exact 10 + beam 3 put the expected text in the first 5 for 203/234;
exact 5 + beam 5 does 215/234. Top-1 stayed 171/234. jibuvu is still
记不住, diyigekw still starts with 第一.

If any candidate consumes the whole buffer, at least two of the first
five do, and a full-coverage row is not dropped by the cut to 60.

Segment correction: length 1 and 2 may take one adjacent-key variant,
one correction per path, dp keeps 32 clean + 8 corrected. Penalty
2600, the same as whole-word fuzzy. Calibrated on the injected eval:
1500 flipped 4 clean top-1, 2600 flipped 0, 4000 and 6000 recovered
less. The best corrected sentence takes position 5 if the score merge
did not already place it there, so it reaches the first screen
without displacing the clean first candidate. Whole-word fuzzy is
unchanged (nihj, dmha).

Injection (one adjacent substitution, position (i*3+1) % len, first
neighbour), no correction: syl3 0/16 top5, syl4 0/8. With the above:
syl3 8/16 top5, syl4 5/8. Expansions 2465/sentence against 1540 clean,
1.6x. Still on the background queue.
