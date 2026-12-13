# MpvSettings 1.2.0 改动记录（本机原始版）

> 1.2.0 是一次「纯音频窗口」重构：把只有封面/无封面的两个死尺寸窗口，做成三态音乐页
> （有封面有歌词 / 有封面无歌词 / 无封面紧凑页），补上歌词与播放列表交互，并顺手把
> 「无文件空窗」从 `[no-art]` 里解绑。仓库在 1.2.0 发版时一并提交。

---

## 0. 起因

- 用户要求 MyMPC 的纯音频窗口对齐 VisionMPV：列表能鼠标滚轮滚动、点击选曲；
  歌词与播放列表用两个按钮随时切换；无封面时不要留左半空白，内容占满窗口。
- 1.1.8 的窗口尺寸只有两条死路：`[no-art]` 1200x450、`[cover-art]` 1300x700，
  且**「没载入文件」也满足 `[no-art]` 的 `current-tracks/video == nil`**，
  于是空窗跟无封面窗口吃同一个尺寸，改一个就动到另一个。

## 1. 三态音乐页

| 场景 | 窗口 | 布局 |
|---|---|---|
| 有封面 + 有歌词 | 1300x700 | 左侧封面（`video-zoom/-pan` 定位、留边距），右侧标题/艺人·专辑/格式行/双按钮/歌词或列表 |
| 有封面 + 无歌词 | 1300x700 | 同上，内容区换成播放列表 |
| 无封面（有无歌词都走这条） | **1200x450** | 不画左半占位块，`RX = W*0.035` 全宽；紧凑流式布局 |

- 激活条件 `music_should()`：纯音频 且（有封面 或 有歌词）。
- 「歌词 / 播放列表 N」两个胶囊按钮切换 tab，默认有歌词进歌词页。
- 无封面紧凑页改**流式布局**：`cur_y` 游标依次排 标题（可 2 行）→ 艺人·专辑 → 格式行 →
  按钮 → 内容区（`ctop = btn_y + btn_h + H*0.022`），标题折行时下方元素自动下移。
- 字号一律按窗口高 H 取比例：紧凑页 `F_CUR = H*0.100`、`F_OTH = H*0.058`、
  `F_TITLE = H*0.100`；有封面页 `F_CUR = H*0.052`、`F_OTH = H*0.034`。
  「LRC 字大、SRT 字小」只是 cap-height 与 x-height 的字形差，与格式无关。
- 配色对齐右键菜单：`\bord0\shad0\blur0`，常态 `#F0F7F0`、高亮 `#A3F6BE`（ASS 是 BGR，写过一次）。

## 2. 歌词

- 自解析 `.lrc / .srt / .vtt / .ass / .ssa`（VisionMPV 只认 LRC）；同目录按扩展名顺序找同名文件；
  解析不到但有字幕轨 → `lyric.fallback = true` 改读 `sub-text`（保留 sid，`sub-margin-y` 推 99999 防重复绘制）。
- **LuaJIT 坑**：`%[(%d+):(%d+)([%.:,]%d+)?%]` 这种「捕获组 + `?`」后接 `%]` 会整体匹配失败，
  LRC 解析必须拆成两次 `find`。
- **绝不截断**：`one_line()` 先逐级缩字号（×0.94）争取一行，下限当前句 0.066H / 上下句 0.046H；
  仍放不下就整句换行（`wrapN` 给足 maxlines=3）。
  **坑**：`wrapN` 的省略号只在 `#lines > maxlines` 时出现，判断宽度必须传 `cap >= 2`；
  传 `cap = 1` 会直接截断，实测表现为当前句被「…」吃掉。
- 紧凑页三行模式：上一句 / 当前句（居中高亮）/ 下一句，常量 `ART_COMPACT_NEXT = 1`（0 = 单行）。
  **坑**：`draw_lyric` 在 compact 分支之前已按居中画过一次当前句，进分支又画一次会两句叠在一起，
  紧凑页必须只走 compact 分支。

## 3. 播放列表（无封面紧凑页 / 有封面页共用）

- 具名分区 `mympc-artlist` + `set_mouse_area`，**鼠标进入列表矩形才 enable**。
  不能照抄 VisionMPV 的 `add_forced_key_binding`：那会抢走 OSC 底栏的滚轮。
- **mpv 源码约束**：`MP_KEY_DEPENDS_ON_MOUSE_POS` 只含 click 与 mouse_move、**不含 wheel**，
  wheel 不受 `mouse_area` 约束，分区一启用即全局生效，只能靠分区开关规避。
- **分区栈坑**：`enable_section` 插到栈顶、`find_any_bind_for_key` 从栈顶往下找；OSC 底栏一显形就压在上面，
  而列表第 5/6 行正落在底栏区域 → `art_sec_update()` 每次都重新 enable，并挂进 0.15s 定时器。
- 鼠标从窗外进入时 `mouse_section` 会被 OSC 抢走 → 补 `mp.commandv("keypress", "MOUSE_MOVE")` 强制重算。
- 尾部空行 `ART_TAIL = 3`：`maxf = #pl - rows + ART_TAIL`，最后一项能滚到中部，避开与 OSC 的重叠区。
- 坐标空间：overlay `res_x/res_y`、`mouse-pos`、`mouse_area` 同源（真实 OSD 像素），不需要换算。

## 4. 窗口尺寸：profile 与守护

```conf
# audio-info.conf（EXE 独占生成）
[no-art]
profile-cond=p["current-tracks/video"] == nil and p["idle-active"] == false
profile-restore=copy
force-window=yes
geometry=1200x450
osd-scale-by-window=no

[no-file]
profile-cond=p["idle-active"] == true
profile-restore=copy
force-window=yes
geometry=640x360
```

- **解绑根因**：原 `[no-art]` 条件只有「没有视频轨」，而 idle（没载入文件）同样没有视频轨，
  于是空窗一起吃 1200x450（实测 idle 时 `idle-active=true`、`path=nil`，osd 1200x450，
  还带 `ml/mr=200` 侧黑边 —— 1200x450 不是 16:9）。现在拆成互斥的一对。
- **判据用 `idle-active` 不用 `path == nil`**：loadfile / 换集间隙 `path` 会短暂为空会跟着抖，
  和 1.1.9 里 `audio-params` 那个坑同源；`idle-active` 只在真 idle 时为真。两条互斥，
  `profile-restore=copy` 的还原栈也不会互相打架。
- `size_guard()` 仍在 `file-loaded` 后 0.35 / 0.9 / 1.6s 三次校正，兜 `profile-restore=copy` 的还原时机；
  `remember()` 硬过滤三个特征尺寸（1200x450 / 1300x700 / 小于 320x200），
  封面 profile 命中期间与无视频轨时不记，避免把窗口特征尺寸写成「用户尺寸」。

## 5. GUI 文案与版本

`Views/PlaybackView.xaml`「常用选项 → 纯音频封面 / 无封面音频」整段同步到新行为：

| 位置 | 旧 | 新 |
|---|---|---|
| 默认显示封面 | 纯音频文件带内嵌封面时自动显示 | …自动开音乐页：左侧封面，右侧标题、音轨格式与播放列表，有歌词时显示歌词（「歌词 / 播放列表」可随时切换）|
| 无封面时显示… | 紧凑**信息窗**；显示时间码、曲目信息与进度条；右上柱形为装饰动画… | 无封面时显示**紧凑音乐页**：标题、艺人·专辑、格式行、双按钮、三行歌词或可滚动的列表；**没有柱形频谱、时间码与进度条**，进度交给 OSC 底栏 |
| 窗口尺寸 | 640 × 180 | **1200 × 450** |
| 空窗尺寸（新增行） | — | **640 × 360**（还没载入文件时的空白窗口）|
| 底部进度条 | 纯音频无封面时由信息窗自己显示进度 | 纯音频无封面时这条线**不画**，进度看 OSC 底栏（`MyMPC_ui.lua` 的 `pg_draw` 见 `no_art` 直接 return）|
| 倍率键不生效的情况 | 纯音频**信息窗**没有画面 | 纯音频**紧凑页**没有画面 |
| 页面副标题 | 常规播放、纯音频封面 / 信息窗、Alt+4 屏幕缩放与单实例（长期被省略号截断）| 常规播放、纯音频音乐页与空窗 |

- `mpv.conf` 的 idle 注释同步：idle 期间的窗口由 `[no-file]`（640x360）接管，
  旧注释写的 `[no-art]` 640×180 已作废（生产与 `12.mpv` 两份都改了）。
- 版本号：`MpvSettings.csproj` 的 `Version / AssemblyVersion / FileVersion / InformationalVersion`
  全部 1.1.9 → **1.2.0**；`<安装脚本>` 第 85 行组件描述
  `MPV播放器 <mpv 版本> + MPV 简单设置 1.1.9` → `… 1.2.0`（GBK 存储，按字节替换，避免整文件转码）。

## 6. 验证

| 项 | 结果 |
|---|---|
| 无文件空窗 | 640x360（`ml/mr = 0`，正好 16:9）；外框 662x416 含 osc.lua 的 idle 标题栏（既有特性）|
| 无封面音频 | 1200x450 |
| 有封面音频 | 1300x700 |
| 真视频 | 按视频 100% 开窗，尺寸不受 640x360 影响 |
| idle → 载入文件 | 窗口句柄不重建（逐秒追踪 HWND 一致）|
| 列表回归 | 滚回顶部点第 6/5 行（OSC 重叠区）、不滚动点第 2/3 行，4 用例全过 |
| `--default` 写盘 | 临时配置目录，退出码 0；写出的 `audio-info.conf` 与生产逐字节一致 |

## 7. 同步范围

| 产物 | 位置 |
|---|---|
| `MyMPC_ui.lua` | 生产 `portable_config\scripts\`、`12.mpv\portable_config\scripts\`、`MpvSettings\Assets\`（三处同 md5 `f8225fae…`，LF，1851 行）|
| `MpvSettings.exe` | `publish\`、`12.mpv\`、生产 `MediaPlayer\mpv\`（三处同 md5 `5c765d1b309cfbe6cb42194797bdb8b3`）|
| `audio-info.conf` | 生产与 `12.mpv` 两份（13 行，md5 `2423bb21e7af88c8ffa7624d8aba64e9`，等于 EXE `--default` 输出）|
| `mpv.conf` | 生产与 `12.mpv` 两份（只改 idle 注释，受管键未动）|

## 8. 已知边界

- 紧凑页里 OSC 底栏自带半透明黑底，显示时会把下方歌词压灰；隐藏后正常。用户明确不规避
  （「不用改了 就这样 不然下面太空了」）。
- 底部细横线进度条（`osd_progress`）在无封面紧凑页**不画**（`pg_draw` 里 `no_art` 直接 return，
  沿用「信息窗自己画进度」时代的判据）。现在紧凑页没有自绘进度，这条线其实可以放开，
  但会与 OSC 底栏的进度条并排出现，暂按原样保留。
- 「无文件空窗」只在启动后未载入文件、或单实例转发期间出现；`idle=once` 下播完即退出，不会停在空窗。

## 9. 删除「按封面原始大小 / 封面窗口上限」两个无效开关（00:40）

- **为什么无效**：1.0.8 时代靠 `autofit-larger=上限` 让窗口按封面原始尺寸开，
  但 1.2.0 的音乐页是固定 `geometry=1300x700`（左侧封面 + 右侧信息/歌词/列表），
  **mpv 实测 geometry 恒优先于 autofit-larger**，于是「原始大小」开关与「上限」滑块写了也不生效，
  只是往 `cover-art.conf` 里塞一行没人读的键。
- **删除范围**（一处不能在另一处留半截）：
  - `Views/PlaybackView.xaml`：两张 `OptionRow` 整行删掉，「配置接入状态」的说明改成「需要相关配置就绪才能生效」；
  - `Models/SettingsDraft.cs`：`CoverOriginal` / `CoverMax` 属性、字段、`LoadFrom` 反推、出厂默认、`SnapCover()` 全部删除；
  - `Models/WritePlan.cs`：`ManagedProps` 里去掉这两个名字（漏删会让备份 manifest 与 diff 对不上）；
  - `Services/WritePlanBuilder.cs`：`coverChanged` 判据、`CoverMax` 的 400–1600 校验与 100 步长吸附、
    `BuildCoverArt()` 的 `autofit-larger` 输出全部删除，函数签名改成 `BuildCoverArt(string nl)`。
- **旧文件会被纠正**：盘上已存在的 `cover-art.conf` 如果还带 `autofit-larger`（生产与 `12.mpv` 两份都是），
  新增 `coverStale` 判据——内容与生成结果不一致时，**在这次确实有其它改动要落盘的前提下**整文件重写，
  单纯打开设置程序不写盘。实测：临时目录跑 `--default` → 6 行纯结构文件、
  提示「cover-art.conf 内容已过时（旧版 autofit-larger 等）」；再跑一次 → 「磁盘上的值已经与草稿一致，未重写文件」。
- **`cover-art.conf` 现在只有 6 行**：段落头注释 + `[cover-art]` + `profile-cond` + `profile-restore=copy`
  + `video-unscaled=no` + `geometry=1300x700`。
- **设置窗口尺寸**：这一轮**没有改动**。实测 `--shot` 输出 `actual=800x666.67 dpi=1.5 px=1200x1000`，
  与 1.1.7 / 1.1.8 / 1.1.9 完全一致（1.1.7 记录第 3 节：默认打开 1200 × 1000 物理、最小 1050 × 800 物理）；
  用户确认「保持 1200×1000 物理」。1.1.6 及更早的 1000×680 DIP（150% 下 1500×1020）已不再使用。
- 产物：EXE **768,726 B / md5 `6b622673092a101fc841c2b07389bc2f`**，publish / `12.mpv` / 生产三处一致；
  `cover-art.conf` 生产与 `12.mpv` 两份同 md5 `cbefa5fb0895b07d69d4f020b4b7c72b`。

## 10. 发版结果（2026-12-14 00:52）

- 提交 `7a7476f`（`1bfe57b..7a7476f`，13 个文件 +1240/−104），annotated tag `v1.2.0` 已推。
- Release https://github.com/louissgd/MpvSettings/releases/tag/v1.2.0 （release id **480608262**），
  资产 `MpvSettings.exe` **768,726 B / md5 `f2104158e3b73ea49959d35e2bd0ba49` / sha256 `5fd73bda8bf2917e55d8ca5e300a31027dfdd9ba0574c786b954ad1cefb09a43`**。
  回读下载链接哈希一致（md5 与 sha256 都对上），GitHub 侧 digest 亦为 `sha256:5fd73bda…`。
- `FileVersion=1.2.0.0`、`ProductVersion=1.2.0+7a7476f9…`（`AppInfo` 会剥掉 `+` 后缀，界面显示 v1.2.0）。
- **EXE 在提交后重编**，因此 md5 与第 9 节记录的 `6b622673…`（提交前产物）不同：一是
  SourceLink 把 commit 短哈希写进 `InformationalVersion`，二是 `BuildAudioInfo()` 的头注释改成
  「无封面音频紧凑音乐页 / 空窗」（`audio-info.conf` 现 md5 `add21676f4b78d235fd718383566a500`，生产与 `12.mpv` 两份一致）。
  这是正常差异，不是拿错文件——三处 md5 一致即可。
- `--default` 写盘验证（临时配置目录，退出码 0）：`audio-info.conf` 13 行、`[no-art]` 带 `idle-active == false`、
  `[no-file]` 640x360、`cover-art.conf` 6 行无 `autofit-larger`；生产配置未被污染（临时目录副本操作）。
- 真实播放器冒烟（生产配置 + `--log-file`）：idle **640x360** / 无封面音频 **1200x450** / 有封面 **1300x700**；
  日志 `unknown key` 0 行、`[error]` 0 行。
- 用户文档同步：`docs/功能说明.md`（删掉「按封面原始大小 / 封面窗口上限」两行、窗口尺寸行改成音乐页三档、
  底部进度条说明改成「这条线不画，进度看 OSC 底栏」、循环播放行补 OSC 循环模式按钮）、
  `README.md` 播放页能力行改成「纯音频音乐页（封面 / 无封面紧凑页）与空窗尺寸」。
- 旧 EXE 备份 `<开发包根>\_bak_exe_1.2.0_20261214_0045`（publish / 12mpv / prod 三份 `6b622673…`）。

## 11. 修复：从音频切到视频沿用音频窗口（2026-12-14 01:05–01:20）

**现象**：播着纯音频时双击视频文件，窗口沿用音频页尺寸，没有按视频 100% 重新开窗。
实测 4K 视频被开成 **960x540**（1200x450 音频页的 16:9 内切），且之后 `remember()` 把 960x540
写回 `geometry` 自锁，窗口再也长不回来。

**根因**：`audio-info.conf` 的两个 profile 用 `geometry` 控窗口，而 `profile-restore=copy`
会把「profile 命中前的 geometry」存进还原栈。加载音频时 `[no-file]` 的 `640x360` 被
`[no-art]` 当成旧值保存；切到视频时 `[no-art]` 失效，把这 640x360 还原回来 ——
**还原路径上的 geometry 按 DIP 解释**（本机 150%），640x360 变 960x540 物理像素，
`geometry` 非空 → mpv 的 autofit 不再介入，窗口就锁在小尺寸。

**修复**（只改 `MyMPC_ui.lua`，不动 profile / 不重编配置）：
- 新增 `last_kind`（idle / music / video）记录上一文件的判定类型；`①f size_guard` 的
  真视频分支在 `last_kind ~= "video"` 时执行一次**跨界复位**：
  `keep_forget()`（清掉 ①d 记住的用户尺寸）→ `auto-window-resize=yes` → `geometry=""`，
  让 mpv 重新走 autofit；0.45s 后若 `keep_window_size` 开着再设回 `no`。
- **视频 → 视频切集不做复位**，仍由 ①d 维护「切集沿用当前窗口」的用户尺寸。
- 音乐页分支顺手把 `last_kind` 置 `music`。`①d` 新增 `keep_forget` 对外接口。

**实测**（生产配置，`--input-ipc-server` 逐场景采样 `osd-dimensions`）：

`keep_window_size=yes`（本机配置）：

| 场景 | 结果 |
|---|---|
| idle → 无封面音频 | 640x360 → **1200x450** |
| 音频 → 4K 视频 | **3733x2100**（= 直接双击视频，视频 100%），`geometry=""` |
| 4K → 无封面音频（反向） | **1200x450** ✔ |
| 无封面音频 → 有封面音频 | **1300x700** ✔ |
| 有封面音频 → 4K 视频 | **3733x2100** ✔ |
| 4K → 4K 视频（切集） | 保持 **3733x2100**，不重置 ✔ |
| 4K → 1080p 视频（切集） | 保持 **3733x2100**（沿用窗口）✔ |
| 1080p → 音频 → 4K | 1200x450 → **3733x2100** ✔ |

`keep_window_size=no`（脚本默认值，临时配置目录）：音频→4K = 3733x2100；4K→1080p 按默认
语义重置为 **1440x1080**；封面音频→4K = 3733x2100；4K→音频 = 1200x450，`geometry` 全程
留空（由 mpv 自己按视频开窗）。两组都不依赖 ①d。

**回归**：列表点击 / 滚轮 4 用例 `ALL OK`；`--default` 临时目录退出码 0，
`audio-info.conf` / `cover-art.conf` 与生产逐字节一致；带 `--log-file` 复测无 Lua 报错，
`Set property: geometry=""` 后紧接 autofit 到 3733x2100。

**产物**：`MyMPC_ui.lua` **md5 `162f118e333d1d04505fc5ee9f922791`**（1882 行，LF，+31 行），
生产 / `12.mpv` / `Assets` 三处一致；EXE 重编 **770,774 B / md5 `cc886b08ff53e9dee6de5a1ced369a59`**，
publish / `12.mpv` / 生产三处一致。改动前备份 `<开发包根>\_bak_crosskind_20261214_0110`。
**按用户要求不升版，直接强制更新 1.2.0（01:17–01:20）**：提交 `033ae55` 快进到 `main`；
annotated tag `v1.2.0` 强制指向 `033ae55`（推送输出 `f77b57c...36b5f30 v1.2.0 -> v1.2.0 (forced update)`）。
**提交后重编 EXE**（SourceLink 写入新 commit）**770,774 B / md5 `193da0b596082ca1c976f5a5d71c1978` /
sha256 `2cfffdb4dbbe21e7233d7062df88582d50ba74450615f739eb1958bdd28b7a62` /
`ProductVersion=1.2.0+033ae55…`**，publish / `12.mpv` / 生产三处同步。
Release **480608262** 先删旧资产（768,726 B）再重传（asset id **875575193**），GitHub digest 与本地一致；
`releases/download/v1.2.0/MpvSettings.exe` 回读 **字节完全相同**。发版正文补「音频 ↔ 视频切换不再沿用音频窗口」一条。
新 EXE 跑 `--default` 退出码 0、`audio-info.conf` 与生产逐字节一致。
