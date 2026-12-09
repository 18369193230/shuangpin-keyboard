# 回归清单（改候选/排序/布局前必查）

## 候选排序
- ne 首选「呢」，纠错「和」不得压精确候选
- dmha 首选「点哈」，纠错「电话」排精确整句之后
- nihk 首选「你好」
- a 只出单字（啊/按/爱…），不出「爱液」
- nihka 首选「你好啊」，单字母补全只拼单字
- wuanan 选过「午安安」后首选「午安安」（按编码记用户词组，整句无词库条目也要记住）
- jibuvu 首选「记不住」（词库精确整词），beam 拼的「级不住」不得压精确整词（三音节以上同样适用）
- bibi 逐字手选成「屄屄」后，再打 bibi 首选「屄屄」（同一组字串内多次手选要整词记用户词组，只记 bi→屄 不够）
- 中英文混输：英文原词必须在候选条可见（常用英文词如 hello/ok/app 排第2、其它≥3字母原词排第5，空格仍首选中文）；禁止把原词 append 到 exact+fuzzy+partial+prefix 之后（会被 prefix(60)/候选条20个截掉，等于没加）

## 候选条/展开层
- 未展开候选条可横滑，点选灵敏
- 粘贴候选长文本只显示截断预览＋省略号，字号与普通候选一致（20pt）不得缩字号塞进候选条；点击仍上屏完整原文
- 展开区：顶栏右侧 56×46 透明覆盖层（用户 2026-12-09 定：跟微信一样宽、不要更宽，但整块全区域可点击；ExpandTouchOverlay 仅作区域标记，触发靠根 view 上的 TouchDownGestureRecognizer（delegate 按 56×46 区域+可见性过滤、按下即触发、cancelsTouchesInView 防候选误上屏、不与 strip/gap pan 同时识别），绕开 hit-test 顺序——靠覆盖层自身赢 hit-test 在真机反复失效；触发时 flush 延后候选计算但禁止 flush 后再查 count>6（箭头按旧计数显示、flush 重算≤6 时守卫吞点击=难点）；展开时 expandOverlay 每次刷新都置最前，不得只在签名变化时置前；候选按钮 isExclusiveTouch=false+isMultipleTouchEnabled=true 与字母键一致），箭头图标 15pt 不放大且按钮只显示不接触摸；候选≤6 或无组字时覆盖层隐藏不拦截；覆盖层不得 isExclusiveTouch（另一指未抬起时触摸被饿死）；候选按钮自定义触摸上屏：按下记录窗口坐标并捕获当时 onTap/候选值（延后刷新在按下抬起间重建池按钮、读当前 tag 会选错/落空）、移动>14pt 取消、抬起上屏（touchDown 会横滑碰词即上屏 1.0.39 回归；touchUpInside 会被微移/滑动/延后重建取消不灵敏；长按0.5s 不上屏、长按手势 cancelsTouchesInView=false）；横滑抑制只压拖动本身那次触摸（suppressTapSetAt 之前按下者），滑动后立刻新点的候选不得被 0.25s 抑制吞掉；CandidateButton touches 须调 super 保展开层 touchUpInside。不得靠 UIButton touchDown+point(inside:) 左扩（左扩48与候选滚动区重叠会被抢、只剩箭头能点）；候选区填满无大片空白；候选条用 1.0.32 约束布局（手动 frame 版 1.0.36 仍卡顿已回退）；尾约束切换必须先关旧再开新、全 required，禁止 999 尾约束（1.0.35 卡死）和先开后关（瞬时冲突打断展开96宽、第一次大后来缩到箭头）
- 展开区 1.0.43 尝试：改为 TopBarView（topBar 子类）重写 hitTest，对可见展开区内的触摸直接返回 ExpandZoneView（topBar 内右侧 56×46，按下即触发），不再依赖根 view 手势识别器仲裁与 z-order 置前；ExpandTouchOverlay 仅作区域标记并设 isUserInteractionEnabled=false，根 view 的 TouchDownGestureRecognizer 仅作兜底，expandZoneTapped 0.25s 内去重防两次切换；展开层收起按钮高度 42→46 覆盖整条顶栏。若仍只在贴近屏幕右边缘处难点，考虑系统对键盘右边缘触摸的延迟
- 展开长词占宽格不降字号、不被压（如「不做舔」）
- 六字候选一排能放两个
- 左侧拼音侧栏可上下滑、音节不重叠
- 展开头部编码独占一行，词频/单字页签下一行居中不遮挡

## 性能
- 打字不卡、长打不变卡（缓存上限、写盘后台）
- 落叶打字不冻结
- 九宫格数字键按下即触发（touchDown），与字母键一样跟手；左列符号滑动时不误上屏（×、÷ 为左列直达键，不再靠 +上滑/-上滑）
- 九宫格微信布局：顶部标点条（。？！… . 、 “ ” ×收起）、左列灰键可上下滑动的符号列 @ % - + × ÷ = ( ) # *（透明返回固定左下不随滑动；不放 /，与 ÷ 重复，用户 2026-12-09 指出）、中间 1-9 与符号/0/.、右列灰键删除/空格/表情/换行、左下透明 ← 返回字母；有计算器候选时顶栏让候选条接管标点条
- 候选条横滑 1:1 跟手、按下就跟无死区：不得加 6pt/方向判断门槛（起步延迟），位移锚点为触摸起点；pan 位移/速度必须在不滚动的祖先坐标系（topBar）测量，在 candidateScroll 内测会半速跟随；惯性投影约 0.42、拖动/惯性中刷新不得重置 contentOffset
- beam 词对加分查询不得走 queryCache（词对条目冲爆 800 缓存、逐出精确编码行、每键重跑 SQL 打字卡顿），用独立 pairWordCache＋单次调用 pairMemo 去重
- 快速连打不漏词：touchesBegan 须处理集合内每个触摸（同键第二指也计数）；未蓄势光标拖动门槛 64pt+120ms（蓄势150ms后10pt），滚转打字滑向下一键不得误判拖动撤销字母；字母按下即进 buffer，候选计算合并延后到下一 runloop（空格/回车/commit 先 flush），不得在 touchesBegan 内同步算候选堵下一触摸；pendingTouchDownCount 在 viewWillAppear 重置，防丢失触摸卡住 marked text
