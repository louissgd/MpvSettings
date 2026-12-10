# MpvSettings 1.1.6 改动记录（脱敏版）

> 1.1.6 包含三项新功能：全屏系统时间、切集沿用当前窗口大小、非 UTF-8 中文文本字幕编码兜底；
> 另含多项本机实测反馈后的修复与改版脚本调整。文中 `<项目根>` / `<安装根>` / `<MPV配置目录>` /
> `<测试片名>` / `<备份目录>` / `<工作目录>` / `<测试截图目录>` 为路径与片名占位符。

## 一、三项新功能

### 1. 全屏系统时间（开关 + 位置）

全屏时在左上角或右上角显示**很小的系统时间**（`HH:MM`，操作系统本地时间，不是视频时间），窗口模式不显示。出厂默认**开 + 左上角**。

| 落点 | 改动 |
|---|---|
| `Views/PlaybackView.xaml` | 播放页加开关 + 位置下拉（关闭 / 左上角 / 右上角） |
| `Models/SettingsDraft.cs` | `FsClock` / `FsClockPosIndex`；`ResetDefaults()` 为开 + 左上角 |
| `Models/WritePlan.cs` | `ManagedProps` 登记；`uiChanged` 登记 |
| `Services/WritePlanBuilder.cs` | 写 `script-opts/MyMPC.conf` 的 `fs_clock=off\|left\|right` |
| `Assets/MyMPC_ui.lua` | 独立 `ass-events` overlay，`os.date("%H:%M")`，只认 `fullscreen`；退出全屏 / `end-file` 时 `remove()` |

样式最终定版：`\fs24` + `\fnArial\b1`（Arial 粗体）+ `\bord0\shad0`（无描边无阴影）+ `\alpha&H80&`（50% 透明）。
早期版本用 `\fs16` 白字黑描边，用户反馈太小太实后改。overlay 必须显式设 `res_x/res_y = osd-dimensions`，否则黑屏（老坑）。

### 2. 切集时沿用当前窗口大小（开关）

单曲循环关闭时，`playlist-next` / `playlist-prev` 沿用用户手动调过的窗口尺寸，不再按新视频 100% 重开。出厂默认关（开启后才启用该行为）。

根因（本机实测）：mpv 默认 `auto-window-resize=yes`，切到不同分辨率视频会重开窗；直接设 `no` 又破坏首次开窗
（首次停在默认空窗尺寸而非视频 100%）；且 `audio-info.conf` 的 `[no-art]` profile 在切集瞬间命中
（`current-tracks/video` 短暂为 nil），`profile-restore=copy` 会把窗口拉成 640×180 再还原，冲掉手动尺寸。

| 落点 | 改动 |
|---|---|
| `Models/SettingsDraft.cs` / `WritePlan.cs` / `Services/WritePlanBuilder.cs` | `KeepWindowSize` 开关，写 `keep_window_size`，`mpv.conf` 恒写 `auto-window-resize=yes` |
| `Assets/MyMPC_ui.lua` | 首集后延迟翻转 `auto-window-resize=no`；稳定态轮询记录 `osd-dimensions`；新集加载后按需 `set geometry=<w>x<h>`（只给 wh，不动窗口左上角） |

### 3. 非 UTF-8 中文文本字幕编码兜底（开关）

出厂默认开，写 `mpv.conf` 的 `sub-codepage=gb18030`（关 = `auto`，交回 mpv 自动检测）。
根因：测试片的无 BOM GBK 外挂字幕被 mpv 自带 uchardet 误判成 BIG5，iconv 转换失败后回落 `UTF-8-BROKEN`，显示乱码。
实现只加一层兜底，不改 mpv 原有优先级：**BOM → 合法 UTF-8 → sub-codepage → uchardet**。
`SubCodepageCustom` 保护：用户手工写其它 codepage（如 `+latin2`）时 UI 置灰不覆盖。

**误伤边界（已实测）**：`gb18030` 是中文专用兜底。UTF-8（有/无 BOM）、GBK、CP1252 拉丁均正确；
**繁体 Big5 / 日文 Shift-JIS 会被误伤成乱码**，遇到时关掉本开关交回 mpv。未做自动嗅探（时机早于脚本、复杂度高）。
设置页说明按此误伤要点撰写，不写版本号 / SSA。

## 二、本机实测反馈后的修复

| 轮次 | 问题 | 修法 |
|---|---|---|
| 二次 | 首次切集两段跳变 | 手动拖窗口时 `osd-dimensions` observe 不触发；`remember()` 改为 0.2s 轮询并同步写 `geometry` |
| 二次 | `Alt+4` 下限 50% 太高 | 四处同步改 20：`PlaybackView.xaml` 滑块、`SettingsDraft` LoadFrom clamp、`WritePlanBuilder` 校验、两处 `scripts/fit90.lua` clamp |
| 二次 | OSC 鼠标滑过画面就显示 | `osc.lua` 的 `showhide` 热区由整屏改底部 140 高（后随标题栏按钮扩到 180），画面中央不再触发 |
| 三次 | 多次切集卡 640×180 | `remember()` 加尺寸下限硬过滤（`<320x200` 直接 return）；`end-file` 时提前 `settling=true` 并钉回 `geometry`，避免 profile 命中瞬间污染 |
| 四次 | 导航标题 / OSC 按钮 | 页标题「播放」→「常用选项」（key 不变）；OSC 标题行右端加「列表」「置顶」两按钮；「列表」发 `script-message-to MyMPC_playlist playlist`，与右键菜单同源的可交互浮层 |
| 四次 | 字幕兜底说明措辞 | 按误伤要点重写，不写版本 / SSA |
| 五次 | OSC 底栏 `AUD`/`SUB` | 硬编码标签（`ne.content`，与 `language` 选项无关）改「音频」「字幕」 |
| 六次 | OSC 悬浮说明首词 | 两处 `tooltipF` 的 `texts.audio`/`texts.subtitle` 拼接头改硬编码「音频 [」「字幕 [」；`get_tracklist` 的 nicetypes 保留 |
| 八次 | 全屏时钟 left/right 反了 | 加载把 left/right 都压成 index 1、写入又 `+1`，两处对称错；改为加载保真、写入直接用 index |
| 九次 | 页面大标题仍显示「播放」 | `ShowPage()` 里 `PageTitle.Text = key` 运行时覆盖 XAML 静态文案；改为显示层映射 `key == "播放" ? "常用选项" : key`，key 不动 |

状态提示：全屏时钟与「音频」「字幕」按钮在无对应轨道时置灰是 OSC 原有 `alpha=136` 逻辑，非 bug。

## 三、改动文件清单

| 文件 | 改动 |
|---|---|
| `MpvSettings.csproj` | 1.1.5 → 1.1.6 |
| `Models/SettingsDraft.cs` | 新增 5 个属性 + 反推 + 默认值；索引映射修复 |
| `Models/WritePlan.cs` | `ManagedProps` 登记 5 个新属性 |
| `Services/WritePlanBuilder.cs` | 写 `fs_clock` / `keep_window_size` / `sub-codepage` / `auto-window-resize`；索引与校验修复 |
| `Views/PlaybackView.xaml` | 播放页 2 个新开关 + 字幕页 1 个新开关 |
| `MainWindow.xaml` / `MainWindow.xaml.cs` | 导航 ToolTip 与页面标题显示名 |
| `Assets/MyMPC_ui.lua` | 全屏时钟 overlay + 切集窗口尺寸保存/恢复 |
| `Assets/osc.lua` | 标题栏两按钮、中文化、热区、右键菜单同源播放列表 |

## 四、验证

- `dotnet build -c Release`：0 警告 0 错误。
- `--default` 真实写盘（`--config-dir` 指向临时目录，不碰生产）：退出码 0，`fs_clock=left` / `keep_window_size=no` / `sub-codepage=gb18030`，与出厂默认一致。
- `--plan-only` + `--apply-patch`：验证位置下拉 index 1→`left` / 2→`right` 与界面一致。
- 真实 mpv：全屏时钟截图确认；切集慢速 6 next + 4 prev、快速 0.18s 连续切换均保持用户尺寸；GBK 字幕正确、Big5/Shift-JIS 误伤已确认；OSC 热区、按钮、tooltip 均已实测。
- 三处 EXE md5 一致；`grep -a` 确认内嵌资产含新脚本与中文标签。

## 五、EXE

旧 EXE 备份在 `<备份目录>`。最终 EXE md5：`57934577fce105faa4ceb644b7b5cbb8`，
`<工作目录>/publish/MpvSettings.exe`、`<项目根>/12.mpv/MpvSettings.exe`、`<MPV配置目录>/MpvSettings.exe` 三处一致。

## 六、发版后修复（字体探测一致性 + 文案）

1. **「全部重置」与 `--default` 字幕字体不一致**：字体探测原先只在 `DefaultProfile.DefaultDraft()` 里调，
   GUI 重置走 `SettingsDraft.ResetAll()` 会写回静态默认（微软雅黑 48）。现把
   `ApplyDetectedSubtitleFont` 改为 public，`MainWindow.ResetAll()` / `ResetPage()`（播放页）重置后补调，
   与 `--default` 同源；`SettingsDraft` 字段初值仍保持静态，避免 GUI 打开与盘上模板不一致。
   实测两条路径都写 `sub-font=STKaiti` / `sub-font-size=52`。
2. **界面说明残留**：播放页两处「1.1.6 新增」前缀去掉；「使用改版 OSC」「显示更多信息」里的
   `AUD / SUB` 改中文「音频」/「字幕」；用户文档同步。
   脚本与源码里的同类字样属代码注释，用户不可见，保留。

## 七、已知边界

- `sub-codepage=gb18030` 是中文兜底，繁体 Big5 / 日文 Shift-JIS 外挂字幕需关开关或手填对应 codepage。
- 全屏时钟 `os.date("%H:%M")` 跟系统时区走，不显示秒；stats 开着时左上角计时可能与时钟重叠（默认 stats 关）。
- 切集保留尺寸在 profile 命中瞬间仍有约 0.15s 的迷你窗闪现，随后立即还原，不影响最终尺寸。
- `Alt+4` 是屏幕比例，与切集窗口逻辑共存。
