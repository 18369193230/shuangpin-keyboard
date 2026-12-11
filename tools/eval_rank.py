#!/usr/bin/env python3
"""Offline top-1 eval for the candidate ranker.

Does not ship in the app. Simulates the engine's lane order against a
local merged dictionary. Not a line-by-line port: exact-lane and beam
decisions match Engine.computeCandidates / bestSentences as of 1a404f3
plus the lane-recall and corpus-bigram changes in this branch.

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


def keep_segment(ranked):
    """8 slots. Both classes present: 2 single + 4 multi + 2 by score.
    Single chars (的 7886) would otherwise fill the page. Path count
    stays 8. One class only: that class fills all 8.
    """
    singles = [r for r in ranked if len(r[0]) == 1]
    multis = [r for r in ranked if len(r[0]) > 1]
    if not singles or not multis:
        return ranked[:8]
    kept = singles[:2] + multis[:4]
    used = {w for w, _ in kept}
    for row in ranked:
        if len(kept) >= 8:
            break
        if row[0] not in used:
            kept.append(row)
            used.add(row[0])
    return kept


def beam(code, by_code, boundary, bigram, addon_floor):
    syllables = len(code) // 2
    if syllables < 2:
        return []
    chars = code
    dp = [[(0, "", "", 0)]]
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
            rows_by_len[length] = keep_segment(ranked)
        nxt = []
        for sc, text, last, bonus_used in dp[i]:
            for length, rows in rows_by_len.items():
                if i + length > syllables:
                    continue
                for word, wsc in rows:
                    bonus = 0
                    if last:
                        pair = by_code_best(by_code, last + word)
                        if pair:
                            bonus += min(pair // 4, COLLOCATION_CAP)
                        bonus += bigram.get((last, word), 0)
                        bonus = min(bonus, max(0, SENTENCE_BONUS_CAP - bonus_used))
                    nxt.append((sc + wsc + bonus, text + word, word,
                                bonus_used + bonus))
        nxt.sort(key=lambda r: -r[0])
        dp.append(nxt[:40])
    out, seen = [], set()
    for sc, text, _, _ in dp[syllables]:
        if text and text not in seen:
            seen.add(text)
            out.append(text)
        if len(out) == 5:
            break
    return out


def by_code_best(by_code, word):
    # Collocation: pair exists as some code's entry. Approximate with
    # a word->score map built lazily by the caller via word_score.
    return WORD_SCORE.get(word, 0)


WORD_SCORE = {}


def top1(code, by_code, boundary, bigram, addon_floor):
    exact = [w for w, _ in by_code.get(code, [])[:30]]
    syllables = len(code) // 2
    sentences = beam(code, by_code, boundary, bigram, addon_floor) if syllables >= 2 else []
    if syllables >= 3:
        head = exact[:10] + sentences[:3] + exact[10:]
    elif syllables == 2:
        head = exact + sentences[:1]
    else:
        head = exact
    return head[0] if head else ""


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


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--db", required=True)
    p.add_argument("--samples", default="tools/eval/samples.jsonl")
    p.add_argument("--generate", metavar="OUT")
    p.add_argument("--boundary", type=int, default=9500)
    p.add_argument("--bigram")
    p.add_argument("--addon-json", action="append", default=[])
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
            # New addon rows (not already a high base word) get the floor
            # only if we are told; base db has no addon. For merged db the
            # stored score is already the overlay score. Mark floors for
            # rows whose stored score is > 7000 (adult/plus).
            if int(score) > 7000:
                addon_floor[(code, word)] = NEUTRAL
    bigram = {}
    if args.bigram and os.path.exists(args.bigram):
        bigram = json.load(open(args.bigram))
        bigram = {tuple(k.split("\t")): v for k, v in bigram.items()}
    samples = [json.loads(l) for l in open(args.samples, encoding="utf-8")]
    ranked = [s for s in samples if s.get("kind") == "rank"]
    hit = miss = 0
    misses = []
    for s in ranked:
        got = top1(s["code"], by_code, args.boundary, bigram, addon_floor)
        if got == s["expect"] or (s["source"].startswith("regression") and got.startswith(s["expect"])):
            hit += 1
        else:
            miss += 1
            if len(misses) < 12:
                misses.append((s["code"], s["expect"], got, s["source"]))
    total = hit + miss
    print(f"boundary={args.boundary} bigram={bool(bigram)} "
          f"top1={hit}/{total} ({hit/total:.1%})")
    for row in misses:
        print("  miss", row)


if __name__ == "__main__":
    main()
