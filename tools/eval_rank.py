#!/usr/bin/env python3
"""Offline top-1 eval for the candidate ranker.

Does not ship in the app. Beam approximates Engine.bestSentences
(clean rows only, no learning state): dp is indexed by the landing
syllable, and dp[i+1] is sorted and cut to 40 clean paths after
position i is expanded (32 clean + 8 corrected when correction is
on, as in beam_corrected below). The previous version stuffed every
length into one list and treated it as dp[i+1]; that was a different
engine, and its 53/234 number is void.

Not simulated, and why it does not change this file's top-1:
- userPhrases / userBoost / codeBoost: no learning state in the
  offline run, those lanes are empty.
- fuzzy rows (nihj): markers only, kind != rank.
- prefix lane (n/ni/jib, single letter a): not what top-1 of a full
  code is decided by.
- user bigram (min(count,4)*400): empty offline.

Simulated and aligned: fetch 40 per segment, keep 8, boundary 9500,
collocation min(pairFreq/4, 1000), sentence bonus cap 2000, lane
order exact-top-5 then 5 beam sentences for 3+ syllables. Segment
correction (beam_corrected) mirrors the engine's unified beam
structure (same pruning, penalty and reserve rules; learning-state
differences stated below):
length 1-2 segments may take one adjacent-key variant, per variant
only the top 3 stored rows are read (Engine.fuzzyVariantRows
LIMIT 3), corrected segment rows keep 4, dp keeps 32 clean + 8
corrected, corrected rows carry an explicit flag, and a corrected
row whose word is already a clean row of the same segment is
dropped. CodeBoost difference, stated plainly: the engine's clean
beam rows carry codeBoost and learned phrases, its corrected rows
carry neither; offline there is no learning state, so both are 0
here and the difference cannot move these numbers. It can move
device ranking for a user with learning history.

Sample generation (written into samples.jsonl by --generate):
- regression: hand-listed codes and the expected first candidate.
  These are the checklist items, not tuned exceptions in the ranker.
- sentences: a fixed list of everyday sentences. Each character is
  encoded as its highest-score 2-letter code in the base dictionary.
  Expected top-1 is the sentence text. Polyphonic characters therefore
  use one fixed reading; the ranker has no per-sentence special case.
  User-reported misses can be appended as {"code","expect","source":"user"}.

Usage:
  python3 tools/eval_rank.py --db /tmp/dictcheck/natural-standard.db \
      --generate tools/eval/samples.jsonl
  python3 tools/eval_rank.py --db /tmp/dictcheck/merged.db \
      --samples tools/eval/samples.jsonl --boundary 9500
"""
import argparse
import json
import os
import sqlite3
from collections import defaultdict

NEUTRAL = 4000
COLLOCATION_CAP = 1000
SENTENCE_BONUS_CAP = 2000

# Everyday sentences. Fixed list, not mined from the eval output.
SENTENCES = """
我今天去公司上班
明天下午有一个会议
这个方案还需要再改一下
请把文件发给我
我们一起吃晚饭吧
昨天下了一整天的雨
这本书写得非常好
我想喝一杯咖啡
火车站在前面左转
请帮我查一下订单
小孩子在公园里玩
这部电影很好看
你什么时候有空
我们下周再讨论
请记得带上门卡
今天的天气不错
我想买一件新衣服
这个问题比较复杂
请稍等一下马上就好
晚饭后出去走走
手机没电了
钥匙放在桌子上
请把窗户打开
我已经到了楼下
这个价格可以接受
请再说一遍
我们三点见面
作业还没有写完
请注意安全
明天记得早点来
第一批人已经到了
第一个我还不认识
我记不住这个密码
你好啊最近怎么样
这件事情我不清楚
请把灯关掉
我们坐地铁过去
超市在第二条街
请留一个电话
我下午三点有空
这个问题先放一放
请把名字写上
我们一起加油
今天路上有点堵
请把空调开小一点
我想去看海
这本书可以借我吗
请帮我打印两份
我们中午吃什么
请把门关上
小朋友在睡觉
这个颜色很好看
请把音乐关掉
我明天出差
请准备一下材料
我们周五交报告
请把座位留一下
我想学习做饭
这个通知请查收
请不要迟到
我们晚上见
请把垃圾倒了
我喜欢喝茶
这个地方很安静
请慢一点说
我们分工合作
请把照片发过来
我已经吃过了
这个主意不错
请保持联系
我们下次再聊
请把合同看一下
我想休息一会儿
这个季节适合出游
请带好雨伞
我们准时开始
请把意见写下来
我正在开会
这个功能很好用
请先保存文件
我们需要更多时间
请把地址发给我
我想换一个工作
这个月比较忙
请提前告诉我
我们走这边
请把声音调小
我同意这个安排
这个词我不会读
请帮我翻译一下
我们分头行动
请确认收到
我马上就到
这个房间有点小
请把椅子搬过来
我们一起完成
请不要担心
我知道了谢谢
这个答案是对的
请再检查一遍
我们明天继续
请把钱包拿好
我想点一份外卖
这个故事很有意思
请排队等候
我们换个地方说
请把书包收拾好
我周末在家
这个季节容易感冒
请多喝热水
我们注意身体
请把作业交上来
我想买点水果
这个商店关门了
请走这边
我们到了请下车
请把票准备好
我找一下卫生间
这个路口右转
请看路牌
我们在门口等你
请回复我消息
我想订一张票
这个时间可以
请提前十分钟
我们分组讨论
请把重点标出来
我需要帮助
这个步骤很重要
请按顺序来
我们先做这个
请不要着急
我明白你的意思
这个计划可行
请大家安静
我们开始吧
请把手机静音
我想问一个问题
这个例子很清楚
请看黑板
我们课后复习
请把笔记整理好
我今天请假
这个理由可以
请批准一下
我们下周一开会
请准备发言
我想加入这个项目
这个进度正常
请继续推进
我们保持同步
请把风险写上
我建议这样改
这个版本可以发布
请再测一次
我们记录下来
请把结果发给大家
我同意发布
这个需求明确
请补充细节
我们估算时间
请排期
我想先做调研
这个方向对
请收集反馈
我们下周评审
请邀请相关同事
我负责这一部分
这个接口要改
请更新文档
我们联调一下
请把日志发来
我看到报错了
这个问题已修复
请重新安装
我们观察一下
请随时联系
我想确认环境
这个配置正确
请重启服务
我们检查网络
请把截图发来
我已经处理好了
这个任务完成了
请关闭工单
我们总结一下
请写下结论
我想补充两点
这个方案通过了
请通知大家
我们庆祝一下
请早点休息
我先下班了
路上小心
明天见
谢谢你的帮助
不客气
好的知道了
没问题
请说
我在听
稍等
马上
好的
收到
明白
同意
可以
不行
再看看
回头说
先这样
辛苦了
早点睡
吃饭了吗
在忙吗
到了吗
走吧
等我一下
一起去
别着急
慢慢来
注意安全
带伞
多穿点
喝水
休息一下
加油
""".strip().splitlines()


def load_db(path):
    db = sqlite3.connect(path)
    by_code = defaultdict(list)
    char_code = {}
    for code, word, score in db.execute(
            "SELECT code, word, score FROM entries"):
        by_code[code].append((word, score))
        if len(word) == 1 and len(code) == 2:
            prev = char_code.get(word)
            if prev is None or score > prev[1]:
                char_code[word] = (code, score)
    for code in by_code:
        by_code[code].sort(key=lambda r: -r[1])
    return by_code, char_code


def keep_rows(ranked, n):
    """Prefix n of an already score-sorted segment list.
    A segment is one code length, so every row has the same word
    length. There is no single/multi split to do here.
    """
    return ranked[:n]


def beam(code, by_code, boundary, bigram, addon_floor, keep=None,
         bigram_cap=1000, stats=None):
    """Approximate Engine.bestSentences (clean only): dp indexed by
    landing syllable, prune dp[i+1] to 40 clean paths after position
    i is expanded (32+8 with correction, see beam_corrected). Not the old
    bug of stuffing every length into one nxt and calling it dp[i+1].
    """
    syllables = len(code) // 2
    if syllables < 2:
        return []
    if keep is None:
        keep = {1: 8, 2: 8, 3: 8, 4: 8}
    chars = code
    # (score, text, last word, bonus already taken)
    dp = [[] for _ in range(syllables + 1)]
    dp[0] = [(0, "", "", 0)]
    expansions = 0
    for i in range(syllables):
        rows_by_len = {}
        for length in range(1, 5):
            if i + length > syllables:
                break
            seg = chars[i * 2:(i + length) * 2]
            rows = by_code.get(seg, [])[:40]
            ranked = []
            for word, score in rows:
                freq = addon_floor.get((seg, word), score)
                ranked.append((word, freq - boundary))
            ranked.sort(key=lambda r: -r[1])
            n = keep.get(length, 8)
            # fetch is 40 by stored score; keeping more than that
            # cannot see rows the fetch already dropped.
            rows_by_len[length] = keep_rows(ranked, min(n, 40))
        for sc, text, last, bonus_used in dp[i]:
            for length, rows in rows_by_len.items():
                j = i + length
                if j > syllables:
                    break
                for word, wsc in rows:
                    bonus = 0
                    if last:
                        pair = WORD_SCORE.get(last + word, 0)
                        if pair:
                            bonus += min(pair // 4, COLLOCATION_CAP)
                        # Character-successor table: only a single
                        # character to a single character has a key.
                        # Applied on that boundary, then clipped by
                        # the sentence cap, same shape as user bigram.
                        bg = bigram.get((last, word), 0)
                        if bg:
                            bonus += min(bg, bigram_cap)
                        bonus = min(bonus, max(0, SENTENCE_BONUS_CAP - bonus_used))
                    dp[j].append((sc + wsc + bonus, text + word, word,
                                  bonus_used + bonus))
                    expansions += 1
        if i + 1 <= syllables and dp[i + 1]:
            dp[i + 1].sort(key=lambda r: -r[0])
            dp[i + 1] = dp[i + 1][:40]
    if stats is not None:
        stats["expansions"] = stats.get("expansions", 0) + expansions
        stats["final_states"] = stats.get("final_states", 0) + len(dp[syllables])
        stats["calls"] = stats.get("calls", 0) + 1
    out, seen = [], set()
    for sc, text, _, _ in sorted(dp[syllables], key=lambda r: -r[0]):
        if text and text not in seen:
            seen.add(text)
            out.append(text)
        if len(out) == 5:
            break
    return out


def by_code_best(by_code, word):
    return WORD_SCORE.get(word, 0)


WORD_SCORE = {}


def top1(code, by_code, boundary, bigram, addon_floor, keep=None,
         bigram_cap=1000):
    exact = [w for w, _ in by_code.get(code, [])[:30]]
    syllables = len(code) // 2
    sentences = beam(code, by_code, boundary, bigram, addon_floor,
                     keep=keep, bigram_cap=bigram_cap) if syllables >= 2 else []
    # Lane order from computeCandidates, 3+ syllables: exact top 5,
    # then 5 beam sentences, then the rest of exact. 2 syllables:
    # all exact, then 1 sentence. Not simulated: userPhrases (100000),
    # userBoost, codeBoost, fuzzy rows. Offline eval has no learning
    # state, so those lanes are empty and cannot change top-1 here.
    if syllables >= 3:
        # exact 5 + beam 5. exact 10 + beam 3 put the expected text
        # in the first 5 for 203/234; this ratio does 215/234 with
        # top-1 unchanged at 171.
        head = exact[:5] + sentences[:5] + exact[5:]
    elif syllables == 2:
        head = exact + sentences[:1]
    else:
        head = exact
    return head[0] if head else ""



# QWERTY neighbours, same geometry as Engine.neighbours.
def _neighbours():
    rows = [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.0)]
    pos = {}
    for _, (row, off) in enumerate(rows):
        for col, ch in enumerate(row):
            pos[ch] = (col + off, _)
    out = {}
    for ch, (x, y) in pos.items():
        out[ch] = sorted(
            o for o, (ox, oy) in pos.items()
            if o != ch and ((oy == y and abs(ox - x) <= 1.01)
                            or (abs(oy - y) == 1 and abs(ox - x) <= 0.76)))
    return out


NEIGHBOURS = _neighbours()


def inject_error(code, index):
    """Deterministic one-letter adjacent substitution.
    Position is (index * 3 + 1) % len(code). Replacement is the
    lexicographically first QWERTY neighbour. Samples file is not
    modified; the noisy code exists only for the eval call.
    """
    pos = (index * 3 + 1) % len(code)
    ch = code[pos]
    nb = NEIGHBOURS[ch][0]
    return code[:pos] + nb + code[pos + 1:]


def corrected_rows(seg, by_code, boundary, penalty, addon_floor, n=4):
    """Single-segment adjacent-key rows, penalised. The caller
    decides which segment lengths may correct. Per variant only
    the top 3 stored rows, matching Engine.fuzzyVariantRows
    (LIMIT 3); keep 4 segment rows, matching
    Engine.correctedSegmentRows.
    """
    best = {}
    chars = list(seg)
    for i, ch in enumerate(chars):
        for nb in NEIGHBOURS.get(ch, []):
            variant = chars.copy()
            variant[i] = nb
            vcode = "".join(variant)
            for word, score in by_code.get(vcode, [])[:3]:
                freq = addon_floor.get((vcode, word), score)
                sc = freq - boundary - penalty
                if word not in best or sc > best[word]:
                    best[word] = sc
    return sorted(best.items(), key=lambda r: -r[1])[:n]


def beam_corrected(code, by_code, boundary, addon_floor, penalty,
                   correct_lengths, stats=None):
    """bestSentences plus one adjacent-key correction.
    State is (score, text, last, bonus, corrected). A path may
    correct once. dp[i+1] keeps 32 clean and 8 corrected, so a
    corrected path is not pruned away at an early position.
    Corrected rows are only fetched for lengths in correct_lengths.
    """
    syllables = len(code) // 2
    if syllables < 2:
        return [], []
    chars = code
    dp = [[] for _ in range(syllables + 1)]
    dp[0] = [(0, "", "", 0, False)]
    expansions = 0
    for i in range(syllables):
        rows_by_len = {}
        corr_by_len = {}
        for length in range(1, 5):
            if i + length > syllables:
                break
            seg = chars[i * 2:(i + length) * 2]
            rows = by_code.get(seg, [])[:40]
            ranked = sorted(
                ((w, addon_floor.get((seg, w), s) - boundary) for w, s in rows),
                key=lambda r: -r[1])[:8]
            rows_by_len[length] = ranked
            if length in correct_lengths:
                corr_by_len[length] = corrected_rows(
                    seg, by_code, boundary, penalty, addon_floor)
        for sc, text, last, bonus_used, corrected in dp[i]:
            for length, rows in rows_by_len.items():
                j = i + length
                # Explicit flag per row, same as the engine pool:
                # clean rows (word, score, False), corrected rows
                # (word, score, True) minus words already clean in
                # this segment. No score/membership guessing.
                pool = [(w, s, False) for w, s in rows]
                if not corrected:
                    clean_words = {w for w, _ in rows}
                    pool += [(w, s, True)
                             for w, s in corr_by_len.get(length, [])
                             if w not in clean_words]
                for word, wsc, is_corr_row in pool:
                    now = corrected or is_corr_row
                    bonus = 0
                    if last:
                        pair = WORD_SCORE.get(last + word, 0)
                        if pair:
                            bonus += min(pair // 4, COLLOCATION_CAP)
                        bonus = min(bonus, max(0, SENTENCE_BONUS_CAP - bonus_used))
                    dp[j].append((sc + wsc + bonus, text + word, word,
                                  bonus_used + bonus, now))
                    expansions += 1
        if i + 1 <= syllables and dp[i + 1]:
            clean = [s for s in dp[i + 1] if not s[4]]
            corr = [s for s in dp[i + 1] if s[4]]
            clean.sort(key=lambda r: -r[0])
            corr.sort(key=lambda r: -r[0])
            dp[i + 1] = clean[:32] + corr[:8]
    if stats is not None:
        stats["expansions"] = stats.get("expansions", 0) + expansions
        stats["calls"] = stats.get("calls", 0) + 1
    clean_out, corr_out, seen = [], [], set()
    for sc, text, _, _, corrected in sorted(dp[syllables], key=lambda r: -r[0]):
        if not text or text in seen:
            continue
        seen.add(text)
        (corr_out if corrected else clean_out).append((text, sc))
    return clean_out[:5], corr_out[:5]


def assemble(code, by_code, boundary, exact_n, beam_n, sentences):
    exact = [w for w, _ in by_code.get(code, [])[:30]]
    syllables = len(code) // 2
    if syllables >= 3:
        head = exact[:exact_n] + sentences[:beam_n] + exact[exact_n:]
    elif syllables == 2:
        head = exact + sentences[:1]
    else:
        head = exact
    # de-dup, keep order
    out, seen = [], set()
    for w in head:
        if w not in seen:
            seen.add(w)
            out.append(w)
    return out


# Position-5 reserve gate for the best corrected sentence.
# Measured on this eval set (--inject, penalty 2600, controls are
# literal: "none" never reserves, "unconditional" always
# overwrites position 5 with no gap/exact gate):
# unconditional puts a corrected sentence in the clean top 5
# for 218/234 and drops clean top5 hits 215 -> 210, recovering
# syl3 10/16. The shipped gate -- (clean_best - corrected_best)
# <= 1500 AND fewer than 5 exact rows AND a disposable
# (non-exact, non-learned, non-full-coverage) slot in the first
# five -- keeps clean top5 at 215, corrected-in-top5 15/234,
# syl3 9/16, same as no reserve in this simulator: every
# assembled row here is full-coverage, so no disposable slot
# exists offline. On device a partial row in the first five is
# disposable and the reserve can still fire there. Gap 2000
# (gated) measures identically to 1500 here (215, 15/234,
# syl3 9/16) for the same reason. Re-measure with --inject
# before changing this.
RESERVE_GAP = 1500


def assemble_full(code, by_code, boundary, addon_floor, penalty=None,
                  reserve_gap=RESERVE_GAP, stats=None,
                  reserve_mode="gated"):
    """Lane assembly matching computeCandidates for 3+ syllables:
    exact top 5, then clean+corrected sentences merged by score
    (best clean sentence never behind a corrected one), then the
    rest of exact, then the gated position-5 reserve. penalty=None
    disables correction. Returns (ordered_texts, info dict).
    Not simulated: learned phrases, mixed/English insert, partial
    and prefix lanes, whole-word fuzzy rows.
    """
    exact = [w for w, _ in by_code.get(code, [])[:30]]
    syllables = len(code) // 2
    info = {"exact_n": len(exact), "corr_in_top5": False,
            "reserved": False, "corr_gap": None}
    if syllables < 3:
        sents = beam(code, by_code, boundary, {}, addon_floor) \
            if syllables == 2 else []
        head = exact + sents[:1] if syllables == 2 else exact
        out, seen = [], set()
        for w in head:
            if w not in seen:
                seen.add(w)
                out.append(w)
        return out, info
    if penalty is None:
        clean = [(t, None) for t in
                 beam(code, by_code, boundary, {}, addon_floor,
                      stats=stats)]
        corr = []
    else:
        clean, corr = beam_corrected(
            code, by_code, boundary, addon_floor, penalty, {1, 2},
            stats=stats)
    if clean and corr:
        info["corr_gap"] = clean[0][1] - corr[0][1]
    merged = sorted([(t, s, False) for t, s in clean]
                    + [(t, s, True) for t, s in corr],
                    key=lambda r: -(r[1] or 0))
    # A corrected sentence never leads the beam lane while a clean
    # sentence exists: the clean best is placed first, the rest
    # merge by score. (Exact rows still lead the whole list.)
    placed, placed_corr = [], []
    if clean:
        placed.append(clean[0][0])
        merged = [r for r in merged if r[0] != clean[0][0]]
    for text, _sc, is_corr in merged:
        if len(placed) >= 5:
            break
        if text not in placed:
            placed.append(text)
            if is_corr:
                placed_corr.append(text)
    head = exact[:5] + placed + exact[5:]
    out, seen = [], set()
    for w in head:
        if w not in seen:
            seen.add(w)
            out.append(w)
    # Position-5 reserve for the best corrected sentence.
    # reserve_mode: "gated" ships (gap + exact<5 + disposable
    # slot); "none" never reserves; "unconditional" always
    # reserves (no gap/exact gate, overwrites position 5) -- the
    # control the gate is measured against. In this simulator
    # every assembled row is full-coverage (partial/prefix lanes
    # are not simulated), so the gated reserve's disposable-slot
    # rule (never displace exact/learned/full-coverage, insert
    # at the last non-full slot in 1..4 or give up) can only
    # fire when fewer than 5 rows precede it; on device a
    # partial row in the first five is also disposable.
    if corr and corr[0][0] not in out[:5] and reserve_mode != "none":
        # No clean sentence at all (typo killed the clean beam)
        # counts as gap_ok: there is no clean competitor to protect.
        gap_ok = (not clean or (info["corr_gap"] is not None
                                and info["corr_gap"] <= reserve_gap))
        if reserve_mode == "unconditional":
            if len(out) >= 5:
                out[4] = corr[0][0]
            else:
                out.append(corr[0][0])
            info["reserved"] = True
        elif gap_ok and len(exact) < 5 and len(out) < 5:
            out.append(corr[0][0])
            info["reserved"] = True
    info["corr_in_top5"] = any(
        t in out[:5] for t, _ in corr)
    return out, info


def generate(db_path, out_path):
    by_code, char_code = load_db(db_path)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    rows = []
    regression = [
        ("diyigekw", "第一", "regression"),
        ("diyipirf", "第一", "regression"),
        ("jibuvu", "记不住", "regression"),
        ("nihk", "你好", "regression"),
        ("nihj", "你好", "regression-fuzzy"),
        ("ne", "呢", "regression"),
        ("dmha", "点哈", "regression"),
        ("a", "啊", "regression"),
        ("n", "那", "regression-prefix"),
        ("ni", "你", "regression-prefix"),
        ("jib", "基本", "regression-prefix"),
    ]
    # Fuzzy and prefix are not fully simulated; those rows are markers
    # for the reviewer, scored only when the simulator covers them.
    for code, expect, source in regression:
        rows.append({"code": code, "expect": expect, "source": source,
                     "kind": "marker" if "fuzzy" in source or "prefix" in source or source == "regression" and code in ("a", "nihj") else "rank"})
    # Exact/beam markers we can score: diyigekw, diyipirf, jibuvu, nihk, ne, dmha
    for row in rows:
        if row["code"] in ("diyigekw", "diyipirf", "jibuvu", "nihk", "ne", "dmha"):
            row["kind"] = "rank"
    n = 0
    for text in SENTENCES:
        text = text.strip()
        if not text or any(ch not in char_code for ch in text):
            continue
        code = "".join(char_code[ch][0] for ch in text)
        rows.append({"code": code, "expect": text, "source": "sentence-list",
                     "kind": "rank"})
        n += 1
    with open(out_path, "w", encoding="utf-8") as f:
        for row in rows:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")
    print(f"wrote {len(rows)} samples ({n} sentences) to {out_path}")


def load_bigram(path):
    """JSON {prev: {next: score}}. Score is already the bonus to add,
    or a raw log score; the caller passes bigram_cap to clip it.
    """
    raw = json.load(open(path))
    out = {}
    for prev, nxts in raw.items():
        for nxt, sc in nxts.items():
            out[(prev, nxt)] = int(sc)
    return out


def run(by_code, samples, boundary, bigram, addon_floor, keep=None,
        bigram_cap=1000):
    ranked = [s for s in samples if s.get("kind") == "rank"]
    hit = top5 = 0
    detail = {}
    stats = {"expansions": 0, "final_states": 0, "calls": 0}
    for s in ranked:
        got = top1(s["code"], by_code, boundary, bigram, addon_floor,
                   keep=keep, bigram_cap=bigram_cap)
        ok = got == s["expect"] or (
            s["source"].startswith("regression") and got.startswith(s["expect"]))
        hit += int(ok)
        # top5 uses the same lane assembly as top1
        exact = [w for w, _ in by_code.get(s["code"], [])[:30]]
        syl = len(s["code"]) // 2
        sents = beam(s["code"], by_code, boundary, bigram, addon_floor,
                     keep=keep, bigram_cap=bigram_cap) if syl >= 2 else []
        if syl >= 3:
            head = exact[:5] + sents[:5] + exact[5:]
        elif syl == 2:
            head = exact + sents[:1]
        else:
            head = exact
        seen = set()
        ordered = []
        for w in head:
            if w not in seen:
                seen.add(w)
                ordered.append(w)
        in5 = any(
            w == s["expect"] or (
                s["source"].startswith("regression") and w.startswith(s["expect"]))
            for w in ordered[:5])
        top5 += int(in5)
        if s["code"] in ("diyigekw", "diyipirf", "jibuvu", "nihk", "ne", "dmha"):
            detail[s["code"]] = got
    # path stats on the sentence samples only, one pass
    for s in ranked:
        if s["source"] != "sentence-list":
            continue
        beam(s["code"], by_code, boundary, bigram, addon_floor,
             keep=keep, bigram_cap=bigram_cap, stats=stats)
    return hit, top5, len(ranked), detail, stats


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--db", required=True)
    p.add_argument("--samples", default="tools/eval/samples.jsonl")
    p.add_argument("--generate", metavar="OUT")
    p.add_argument("--boundary", type=int, default=9500)
    p.add_argument("--bigram")
    p.add_argument("--bigram-cap", type=int, default=1000)
    p.add_argument("--keep", default="8,8,8,8",
                   help="keep counts for length 1,2,3,4")
    p.add_argument("--addon-json", action="append", default=[])
    p.add_argument("--inject", action="store_true",
                   help="report one-typo recovery; see inject_error")
    args = p.parse_args()
    if args.generate:
        generate(args.db, args.generate)
        return
    by_code, _ = load_db(args.db)
    global WORD_SCORE
    WORD_SCORE = {}
    for rows in by_code.values():
        for word, score in rows:
            if score > WORD_SCORE.get(word, 0):
                WORD_SCORE[word] = score
    addon_floor = {}
    for path in args.addon_json:
        data = json.load(open(path))
        for code, word, score in data["upserts"]:
            if int(score) > 7000:
                addon_floor[(code, word)] = NEUTRAL
    bigram = load_bigram(args.bigram) if args.bigram else {}
    parts = [int(x) for x in args.keep.split(",")]
    keep = {i + 1: parts[i] for i in range(4)}
    samples = [json.loads(l) for l in open(args.samples, encoding="utf-8")]
    hit, top5, total, detail, stats = run(
        by_code, samples, args.boundary, bigram, addon_floor,
        keep=keep, bigram_cap=args.bigram_cap)
    print(f"boundary={args.boundary} keep={args.keep} "
          f"bigram_cap={args.bigram_cap if bigram else 0} "
          f"top1={hit}/{total} ({hit/total:.1%}) "
          f"top5={top5}/{total} ({top5/total:.1%})")
    for code in ("diyigekw", "diyipirf", "jibuvu", "nihk", "ne", "dmha"):
        print(f"  {code} -> {detail.get(code, '(not scored)')}")
    if stats["calls"]:
        print(f"  expansions/sentence={stats['expansions']/stats['calls']:.0f} "
              f"final_states/sentence={stats['final_states']/stats['calls']:.1f}")
    if args.inject:
        # One adjacent-key typo per sentence sample, position
        # (index*3+1) % len, first neighbour (inject_error).
        # Everything below is computed here, nothing hard-coded:
        # floor (no correction), penalty sweep with the gated
        # position-5 reserve, clean-input flips and top5
        # pollution, and unified-beam expansions vs clean beam.
        ranked = [s for s in samples if s.get("kind") == "rank"]
        sent = [s for s in samples
                if s.get("source") == "sentence-list"]

        def expect_hit(s, got, n):
            return any(
                w == s["expect"] or (
                    s["source"].startswith("regression")
                    and w.startswith(s["expect"]))
                for w in got[:n])

        def inject_buckets(penalty, reserve_gap=RESERVE_GAP,
                           reserve_mode="gated"):
            buckets = {3: [0, 0, 0], 4: [0, 0, 0]}
            for idx, s in enumerate(sent, 1):
                syl = len(s["code"]) // 2
                if syl not in (3, 4):
                    continue
                noisy = inject_error(s["code"], idx)
                got, _info = assemble_full(
                    noisy, by_code, args.boundary, addon_floor,
                    penalty=penalty, reserve_gap=reserve_gap,
                    reserve_mode=reserve_mode)
                buckets[syl][0] += 1
                buckets[syl][1] += int(
                    bool(got) and got[0] == s["expect"])
                buckets[syl][2] += int(s["expect"] in got[:5])
            return buckets

        def clean_stats(penalty, reserve_gap=RESERVE_GAP,
                        reserve_mode="gated"):
            flips = top1 = top5 = corr5 = reserved = 0
            for s in ranked:
                base, _ = assemble_full(
                    s["code"], by_code, args.boundary, addon_floor)
                got, info = assemble_full(
                    s["code"], by_code, args.boundary, addon_floor,
                    penalty=penalty, reserve_gap=reserve_gap,
                    reserve_mode=reserve_mode)
                flips += int(bool(base and got)
                             and base[0] != got[0])
                top1 += int(expect_hit(s, got, 1))
                top5 += int(expect_hit(s, got, 5))
                corr5 += int(info["corr_in_top5"])
                reserved += int(info["reserved"])
            return flips, top1, top5, corr5, reserved

        floor = inject_buckets(None)
        print("inject no-correction (floor):")
        for syl in (3, 4):
            n, a, b = floor[syl]
            print(f"  syl{syl} n={n} top1={a} top5={b}")
        for penalty in (1500, 2600, 4000):
            buckets = inject_buckets(penalty)
            flips, c1, c5, corr5, reserved = clean_stats(penalty)
            line = " ".join(
                f"syl{syl} top1={buckets[syl][1]}/{buckets[syl][0]}"
                f" top5={buckets[syl][2]}/{buckets[syl][0]}"
                for syl in (3, 4))
            print(f"inject penalty={penalty} gated-reserve"
                  f"(gap<={RESERVE_GAP}, exact<5): {line}; "
                  f"clean top1={c1} top5={c5} flips={flips} "
                  f"corr_in_top5={corr5}/{len(ranked)} "
                  f"reserved={reserved}")
        # Reserve gate evidence at the shipped penalty. Controls
        # are what their labels say: "none" never reserves,
        # "unconditional" always overwrites position 5 (no gap
        # or exact gate); gap=2000 is the wider gated variant.
        for label, gap, mode in (
                ("none", RESERVE_GAP, "none"),
                ("unconditional", RESERVE_GAP, "unconditional"),
                ("gated gap<=2000", 2000, "gated")):
            buckets = inject_buckets(2600, reserve_gap=gap,
                                     reserve_mode=mode)
            flips, c1, c5, corr5, reserved = clean_stats(
                2600, reserve_gap=gap, reserve_mode=mode)
            print(f"reserve {label}: syl3 top5={buckets[3][2]}"
                  f"/{buckets[3][0]} syl4 top5={buckets[4][2]}"
                  f"/{buckets[4][0]}; clean top5={c5} "
                  f"corr_in_top5={corr5}/{len(ranked)}")
        # Expansions: unified beam (clean+corrected, one dp) vs
        # clean-only beam, same sentence samples. The engine runs
        # correction only for 3+ syllables; report both subsets.
        for label, subset in (
                ("all", sent),
                ("syl>=3", [s for s in sent
                            if len(s["code"]) >= 6])):
            st_clean = {"expansions": 0, "calls": 0}
            st_uni = {"expansions": 0, "calls": 0}
            for s in subset:
                beam(s["code"], by_code, args.boundary, {},
                     addon_floor, stats=st_clean)
                beam_corrected(s["code"], by_code, args.boundary,
                               addon_floor, 2600, {1, 2},
                               stats=st_uni)
            c = st_clean["expansions"] / max(st_clean["calls"], 1)
            u = st_uni["expansions"] / max(st_uni["calls"], 1)
            print(f"expansions/sentence {label}: clean={c:.0f} "
                  f"unified={u:.0f} ratio={u / c:.2f}x")


if __name__ == "__main__":
    main()
