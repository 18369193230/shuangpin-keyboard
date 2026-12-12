#!/usr/bin/env python3
"""Offline eval for the full-pinyin engine against the cloud DB.

Mirrors Keyboard/Engine.swift candidate lanes: exact whole words,
beam sentences, abbreviation/mixed/tail token-pattern words.
Usage: eval_fullpinyin.py /path/to/fullpinyin-standard.db
"""
import sqlite3, sys

SYL = set("""a ai an ang ao ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo e ei en eng er fa fan fang fei fen feng fo fou fu ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lun luo lv lve ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nuo nv nve o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te tei teng ti tian tiao tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo""".split())
INITIALS = set("b p m f d t n l g k h j q x zh ch sh r z c s y w".split())
BOUNDARY = 9500

def parses(buf):
    found = []
    def walk(pos, toks):
        if len(found) >= 40: return
        if pos == len(buf):
            if toks: found.append(toks)
            return
        for ln in range(min(6, len(buf)-pos), 0, -1):
            t = buf[pos:pos+ln]
            if t in SYL: walk(pos+ln, toks+[(t, ln, 's')])
        for ln in (2, 1):
            if pos+ln <= len(buf):
                t = buf[pos:pos+ln]
                if t in INITIALS and pos+ln < len(buf):
                    walk(pos+ln, toks+[(t, ln, 'i')])
        rest = buf[pos:]
        if len(rest) <= 5 and any(s.startswith(rest) for s in SYL):
            found.append(toks+[(rest, len(rest), 't')])
    walk(0, [])
    def rank(toks):
        return (sum(1 for t in toks if t[2]=='i')*1000
                + (100 if any(t[2]=='t' for t in toks) else 0)
                + len(toks)*10
                + (sum(1 for t in toks if t[2]=='s' and len(t[0])==1)*50
                   if len(toks) > 1 else 0))
    return sorted(found, key=rank)

class Engine:
    def __init__(self, db):
        self.con = sqlite3.connect(db)
        self.cache = {}
    def exact(self, code, limit=40):
        k = ('e', code, limit)
        if k not in self.cache:
            self.cache[k] = self.con.execute(
                "SELECT word,score FROM entries WHERE code=? "
                "ORDER BY score DESC LIMIT ?", (code, limit)).fetchall()
        return self.cache[k]
    def pattern(self, toks, limit=60):
        pat = ' '.join(t[0] if t[2]=='s' else t[0]+'*' for t in toks)
        k = ('g', pat, limit)
        if k not in self.cache:
            self.cache[k] = self.con.execute(
                "SELECT word,score FROM entries WHERE code GLOB ? "
                "AND length(code)-length(replace(code,' ',''))=? "
                "ORDER BY score DESC LIMIT ?", (pat, len(toks)-1, limit)).fetchall()
        return self.cache[k]
    def beam(self, syls):
        n = len(syls)
        dp = [[] for _ in range(n+1)]
        dp[0] = [(0, '')]
        for i in range(n):
            rows = {}
            for ln in range(1, 5):
                if i+ln <= n:
                    code = ' '.join(syls[i:i+ln])
                    rows[ln] = [(w, s-BOUNDARY)
                                for w, s in self.exact(code)[:8]]
            for score, text in dp[i]:
                for ln, rs in rows.items():
                    for w, s in rs:
                        dp[i+ln].append((score+s, text+w))
            if i+1 <= n and dp[i+1]:
                dp[i+1] = sorted(dp[i+1], reverse=True)[:40]
        seen, out = set(), []
        for score, text in sorted(dp[n], reverse=True):
            if text and text not in seen:
                seen.add(text); out.append((text, score))
            if len(out) >= 5: break
        return out
    def candidates(self, buf):
        result, seen = [], set()
        def add(text, consumed, score):
            if (text, consumed) not in seen and text:
                seen.add((text, consumed))
                result.append((text, consumed, score))
        allp = parses(buf)
        full = [p for p in allp if all(t[2]=='s' for t in p)]
        exact_all = []
        for p in full[:6]:
            exact_all += self.exact(' '.join(t[0] for t in p), 90)
        exact_all.sort(key=lambda r: -r[1])
        for w, s in exact_all[:5]: add(w, len(buf), s)
        sents = []
        for p in full[:3]:
            if len(p) >= 2: sents += self.beam([t[0] for t in p])
        for w, s in sorted(sents, key=lambda r: -r[1])[:5]:
            add(w, len(buf), s)
        for p in allp:
            if any(t[2] != 's' for t in p):
                for w, s in self.pattern(p)[:20]: add(w, len(buf), s)
        for w, s in exact_all[5:30]: add(w, len(buf), s)
        parse = next((p for p in allp if len(p) >= 3
                      and any(t[2]=='i' for t in p)), None)
        if parse:
            n = len(parse)
            dp = [[] for _ in range(n+1)]
            dp[0] = [(0, '')]
            for i in range(n):
                rows = {}
                for ln in range(1, 5):
                    if i+ln <= n:
                        rows[ln] = [(w, sc-BOUNDARY) for w, sc
                                    in self.pattern(parse[i:i+ln], 40)[:8]]
                for score, text in dp[i]:
                    for ln, rs in rows.items():
                        for w, sc in rs:
                            dp[i+ln].append((score+sc, text+w))
                if i+1 <= n and dp[i+1]:
                    dp[i+1] = sorted(dp[i+1], reverse=True)[:40]
            for score, text in sorted(dp[n], reverse=True)[:5]:
                add(text, len(buf), score)
        if len(buf) == 1:
            for w, s in self.con.execute(
                    "SELECT word,score FROM entries WHERE initials=? "
                    "AND length(word)=1 ORDER BY score DESC LIMIT 60",
                    (buf,)):
                add(w, 1, s)
        return result[:60]

SAMPLES = [
    # 日常句/词 (full pinyin)
    ("nihao", "你好"), ("xiexie", "谢谢"), ("zhongguo", "中国"),
    ("beijing", "北京"), ("shouji", "手机"), ("diannao", "电脑"),
    ("mingtian", "明天"), ("jintian", "今天"), ("women", "我们"),
    ("ta", "他"), ("wo", "我"), ("ni", "你"), ("shi", "是"),
    ("woxiangqubeijing", "我想去北京"),
    ("jintiantianqibucuo", "今天天气不错"),
    ("woshizhongguoren", "我是中国人"),
    ("xuexizhongwen", "学习中文"),
    ("shishiganjue", "试试感觉"),
    ("douzhixing", "都直行"),
    ("xian", "西安"), ("xi'an".replace("'", ""), "西安"),
    ("gudonglun", "股东论"),
    # 简拼
    ("nh", "你好"), ("zg", "中国"), ("bj", "北京"),
    ("sj", "手机"), ("wm", "我们"), ("xx", "谢谢"),
    ("jttqbc", "今天天气不错"),
    # 混输
    ("nhao", "你好"), ("niha", "你好"), ("zguo", "中国"),
    ("bjin", "北京"), ("woxqu", "我想去"),
    # 单字母
    ("n", None), ("w", None), ("z", None), ("a", None),
]

if __name__ == '__main__':
    eng = Engine(sys.argv[1])
    top1 = top5 = total = 0
    for buf, expect in SAMPLES:
        cands = eng.candidates(buf)
        texts = [c[0] for c in cands]
        if expect is None:
            print(f"{buf:22} single-letter -> {texts[:5]}")
            continue
        total += 1
        rank = texts.index(expect)+1 if expect in texts else 0
        top1 += rank == 1
        top5 += 1 <= rank <= 5
        print(f"{buf:22} expect={expect} rank={rank or '-'} "
              f"top5={texts[:5]}")
    print(f"top1 {top1}/{total}  top5 {top5}/{total}")
