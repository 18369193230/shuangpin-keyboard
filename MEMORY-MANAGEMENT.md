# 统一内存管理方案

2026-12-14 立。背景：长句打字真机日志 mem 35.7→61.8MB、peak 37.0→64.1、
frag 64.5→83.8、avail 141→115。根源不是某个缓存涨了，而是没有统一预算：
各子系统各自决定常驻与上限，叠加后靠 malloc arena 碎片兜底。本文是唯一口径，
新代码的常驻分配先对预算，再写代码；不许再「哪里出问题堵哪里」。

## 1. 内存来源盘点（2026-12-14 真机日志 + 代码）

| 来源 | 常驻形态 | 量级 | 备注 |
|---|---|---|---|
| 本地模型 small 档（score+prefix+step） | ANE 模型 + KV prefill 缓存 | 基线 mem 35.7MB 的主要部分 | 懒加载，只驻留一档 |
| 本地模型 large 档 | 同上，更宽 prefix/suffix | 升级后 mem +26MB、frag +19 | 粘性不降档；加载 5–9s 尖峰。**碎片第一来源** |
| 词库 entries | SQLite mmap + page cache | 文件 12MB，不计 heap | 只读 |
| wordFreq 索引 / overlay 索引 | mmap 二进制（overlay 1494KB mapped） | clean 页可回收 | 不计 heap footprint |
| gram 语法模型 | mmap | 同上 | 查询 3.81ms |
| 引擎缓存 seg/corr/cand/fuzzy/fuzzyV/pair/assoc/shortPrefix | HalfEvictingCache ×8 | 日志实占合计约 0.4MB（fuzzyV 2972 条/239KB 最大） | 旧字节上限合计 8MB，远超实占，上限形同虚设 |
| 学习数据 learn/bigram/context | 字典常驻 | bigram 1830 组 | 随使用增长，persist 逐表编码 |
| 候选全集 + beam dp | 每键临时分配 | yi 全集 155 条；beam dp 状态池 | 临时分配 churn 是 frag 第二来源 |
| 面板与按钮池 | views 444、candBtn 池 70 | 池只增不减（压力时才清） | 展开全集后池可涨到 155+ |
| 剪贴板 | items 0、text 82KB、loaded 0 | hide 时 unload | 已有生命周期 |
| 云端大模型/云端词库缓存 | llm/sentence/cloud 字典 | 日志 0KB | trimMemory 统一清 |

结论：压内存的顺序是 ①不触发 large 档 ②临时分配与池的上限 ③缓存配额。
缓存本身不是大头，但没有统一配额时每个子系统都按「我这点不算什么」扩容。

## 2. 总预算与子系统配额

目标：长句打字稳态 mem ≤ 40MB、peak ≤ 45MB（17 Pro Max 基线 35.7/37.0），
13 Pro Max 同口径（avail 更紧，靠压力分级提前动作）。

| 子系统 | 配额 | 规则 |
|---|---|---|
| 模型档位 | small 常驻；large 仅 suffix>8 token 时升级 | prefix 长只截断到 small 宽度，不升级（2026-12-14 落地）。升级须 avail>56MB。粘性不降档，避免反复加载尖峰 |
| 引擎缓存合计 | 字节上限总和 ≤ 4.5MB | seg 1.0 / corr 0.75 / shortPrefix 0.5 / cand 1.0 / fuzzy 0.25 / fuzzyV 0.5 / pair 0.25 / assoc 0.25（MB）。条数上限不变。cost 估算须含结构体与字符串堆开销，不许只算 utf8 |
| 候选全集 | 单次 ≤ 约 800 条（1 字母补全峰值 726） | 生成层有界（exact/partial fetch 512、fuzzy 20、beam 剪枝）；候选条窗口 20、rerank 头部 16，不为展示截断生成 |
| 展开按钮池 | hide 后保留 ≤96 按钮 / 32 行 / 32 分隔 / 16 侧栏 | 压力时全清。池是复用不是常驻仓库 |
| 面板 | letters 常驻；numbers 压力可拆；clipboard hide unload | 新面板须声明常驻/可拆与重建成本 |
| 学习/bigram | 随使用增长，persist 后台逐表 | 增长须有衰减/剪枝（codeBoost 已有），新表先报预算 |

## 3. 池化与临时分配规则

- 每键路径（computeCandidates/beam/fuzzy）禁止无界临时集合：每个 lane 有
  fetch/keep 上界，写在代码注释并注明审计依据，不许拍脑袋数字。
- 大块临时分配（ANE buffer、KV、模型加载）释放后必须
  `malloc_zone_pressure_relief`，且不在持有旧块时分配新块（prefill 已如此）。
- 视图一律池化复用（候选条/展开格/行/分隔），池有上限（见配额），
  超限部分在 hide/压力时释放，不等系统警告。
- 缓存统一 HalfEvictingCache：条数+字节双上限、淘汰最旧一半、
  hide trimHalf、压力全清。禁止新造无界字典缓存。

## 4. 内存压力分级（avail = os_proc_available_memory）

| 级别 | 触发 | 动作 |
|---|---|---|
| 正常 | avail > 56MB | 全部功能照常；large 档仅 suffix>8 可升级 |
| 紧张 | avail ≤ 56MB | 不升级 large（suffix>8 的行不评分、保引擎序）；不触发新模型加载 |
| 警告/压力事件 | 系统警告或 pressure source | trimMemory(full)：清全部引擎缓存、释放模型（60s 冷却）、拆 numbers 面板、清展开池、拆闲置 VC、剪贴板 unload、arena relief |
| hide | viewWillDisappear | trimMemory(非 full)：缓存 trimHalf、清 prefill、展开池裁到配额、剪贴板 unload、arena relief；模型与温缓存保留保 reappear 手感 |

功能保留原则：压力动作只降常驻与缓存，不砍联想/rerank/候选全集功能本身；
紧张级 rerank 仍跑（small 档截断上下文），联想仍跑（28 字上下文 small 档）。

## 5. 生命周期规则

- VC：viewWillAppear 建树、viewWillDisappear 拆树（1.1.14/15 已落地），
  系统预创建 VC 不建树；闲置 VC 压力时拆。
- 面板：声明常驻或可拆；可拆面板压力时释放、按需重建。
- 模型：懒加载、单档常驻、释放带冷却防加载峰叠压力峰。
- 缓存：随词库切换/学习失效定向清理，不全清（全清冷启动卡顿）。

## 6. 度量与日志

每份真机日志必看：mem/peak/avail/frag、vc/keys/candBtn/views、
caches 各条数与 KB、tier 与 loadMs、key/strip/compute p95。
验收线：长句场景 mem 回到 40MB 内、frag 不再随句长爬升、
key p95 ≤1.5ms、strip p95 ≤4ms。超线先查档位（tier 行）与池（candBtn），
再查缓存，不许先砍功能。

## 7. 落地顺序

已落地（2026-12-14）：
1. large 档只由 suffix 宽度触发，prefix 长截断 small 宽度。
2. 候选全集统一（生成不按展示窗口截断），lane 上界有审计依据。
3. 缓存字节配额总和 8MB→4.5MB，candidateCache cost 含结构体开销。
4. hide 时展开池裁到配额上限。
5. 候选生成分头部/全集两档（1.1.22 真机复盘）：每键只生成
   头部（exact keep 32、partial keep 24/长度、单字母 keep 32，
   头部前 20 与全集前 20 一致），展开层打开才取全集。
   离线 lane 行数/buffer：全集 avg 24.4、p95 47、max 155，
   头部 avg 20.6、p95 29、max 44；单字母 y 补全 726→32。
   去重键改值类型（不再每行拼字符串），protectedTexts 不再
   并入全部 exact 文本。
6. beam/fuzzy 临时集合复用第一批：pairMemo scratch 跨调用
   保留容量、rows/pool 改长度索引数组、dp 剪枝单次排序
   分区、fuzzy variants 预留容量、缓存成本插入时存好
   （淘汰不再重算 costOf）。

待落地（按序，单独轮次验证）：
1. beam dp 状态字符串拼接的分配（每扩张一次拼整句文本；
   改回指针需单独评测，不与本轮混）。
2. 学习/bigram 表的增长上限与剪枝审计。
3. 13 Pro Max 真机内存基线复测后校准 avail 分级阈值。
