# MpvSettings 1.1.4 改动记录

> 1.1.4 收拢：播放结束不再留黑框（idle=once）、同目录播放列表（自研判据）、
> 右键菜单「打开播放列表」、窗口吸附开关。
> 文中 `<安装根>` / `<开发目录>` / `<测试目录>` / `<剧集清单>` 为本机路径的占位符；
> 案例里的片名均为公开影视作品，只用于说明命名形态。

# MpvSettings 1.1.4 改动记录（未发布 · 攒到下次一起发）

> **版本号已定为 1.1.4**（`MpvSettings.csproj` 的 Version / Assembly / File / Informational 四处已改）。
> 1.1.3 发布后（2026-12-06）单独修的 OSC 信息行窄窗问题，**不单独发版**，与下次改动合并发布。
> 原因：本次只动 `Assets/osc.lua` 与说明文案，EXE 内嵌资产是构建时打包的，必须重新
> `dotnet publish` 才生效；为一个纯显示层的小修单独走一遍发版流程（三处 EXE + tag + Release）不划算。

## 一、问题

4:3 窗口（`960×720`）下 OSC 信息行整行不显示，用户看不出这里还有内容，也没有悬浮提示。

根因在可见性判据，不在降级链：

```lua
ne.visible = user_opts.mediainfo and (osc_param.playresx >= 1000)
```

`vidscale=true`（默认）时 `playresy` 恒为 720，`playresx` 随窗口比例走：16:9 恒 1280、16:10 恒 1152、
4:3 恒 **960**。960 < 1000 → 所有 4:3 窗口一律整行消失。1.1.3 的测试全在 16:9 与 16:10 窗口做的，
这条阈值等于给 4:3 判了死刑，而当时的降级链（全量 → 去音频 → 编码+分辨率 → 单段）根本没被触发过。

## 二、改法（`Assets/osc.lua`）

| 位置 | 改动 |
|---|---|
| `osc_init()` 的 `mediainfo.visible` | `playresx >= 1000` → `media_info_maxwidth() >= 24`，改按**实际可用的像素宽度**判断，不再绑窗口比例 |
| `media_info_text()` 候选表 | 在「编码+分辨率」与「音频段」之间插入**仅分辨率**档（`2880×2160`），4:3 只放得下它 |
| 同上 降级回退 | 每个候选都补 `' …'` 提示还有内容，**省略号一起参与宽度判定**；全部塞不下时返回单个 `'…'` |
| 同上 首档 | `i == 1`（该文件全部可用信息的最完整形态）不加省略号，其余档一律加 |
| `mediainfo` 布局热区 | `w = 250` 固定 → `math.max(40, math.min(media_info_maxwidth() + 6, 620))`。固定值在窄窗会把悬浮热区压到中间按钮组（`pl_prev`）上 |
| `media_info_tooltip()` | 只拼 `g.video` / `g.audio` 短名 + 硬解；删掉 `视频 <codec-desc 全称> / 分辨率 / 帧率 / 音频 <全称>` 那套，原来那句 60+ 字符悬浮框再溢出一次。全称与逐项参数走右下角 i 按钮的「媒体属性」 |

省略号参与宽度判定是这次返工的点：第一版把 `' …'` 追加在判定之后，4:3 下判 `2880×2160` 放得下、
加上省略号就顶到 `pl_prev` 左边缘。改成「拼好再判」才对。

## 三、实测（2026-12-06，960×720 与 16:10/16:9 三档）

源：★NSYNC 4K，`HEVC 2880×2160 25fps`，`AAC 2→2`，硬解 `d3d11va`。

| 窗口比例 | 实际窗口 | 信息行 |
|---|---|---|
| 4:3 | 960×720 | `2880×2160 …` |
| 16:10 | 1152×720 | `HEVC 2880×2160 25fps …` |
| 16:9 | 1280×720 | `HEVC 2880×2160 25fps AAC 2→2`（无省略号，全量） |

悬浮三档统一：`HEVC 2880×2160 25fps · AAC 2→2 · 硬解 d3d11va`（短版全量，不再带编码全称）。

截图：`OSC_信息行_4比3_省略号.png`、`OSC_信息行_16比10_省略号.png`。
验证脚本：`MpvSettings/_verify/shot_osc.py`（DPI 感知 `SetProcessDpiAwareness(2)` + 按 playres 720
换算鼠标坐标 + IPC 抓 `window` 截图）。不感知 DPI 时 960 会被系统缩放算成别的值，抓出来的
鼠标落点全偏。

## 四、落点与生效条件

| 文件 | 改动 |
|---|---|
| `Assets/osc.lua` | 上述六处 |
| `Views/PlaybackView.xaml` | 「显示更多信息」说明改写：按窗口可用宽度自动分档、放不下补「…」、悬浮看短版全量、4:3 至少留「分辨率 + …」、再窄才隐藏；删掉「窗口窄于 1000px 时整行隐藏」（1.1.3 截图里那版是旧的） |
| `Views/PlaybackView.xaml` | 新增「同目录播放列表」开关（见第六节） |
| `docs/功能说明.md` | 同一句话的用户侧版本同步 |

三处 `osc.lua` 归一化（去 CR）md5 一致：`40c01fb3`
（`<开发目录>/MpvSettings\Assets\osc.lua`、`<开发目录>/12.mpv\portable_config\scripts\osc.lua`、
`<安装根>/MediaPlayer/mpv\portable_config\scripts\osc.lua`）。
裸 md5 不同是因为前两处 CRLF、生产目录 LF，内容一致。

**`Assets/` 已改 → EXE 必须重新 `dotnet publish`。** 不重编的后果不是「新功能不出现」，
是用户点一次「应用」就把旧版 `osc.lua` 写回生产环境，4:3 窗口的问题原地复发。
下次发版务必按「发版顺序」第 3 步重编并同步三处 EXE，验收 `grep -a "media_info_maxwidth" MpvSettings.exe` 有命中。

发布前按「四、脱敏」生成 `docs/development/MpvSettings_1.1.4_改动记录.md`（片名 → `<测试片名>`、
项目路径 → `<项目根>`、安装路径 → `<MPV配置目录>`），根目录这份不进仓库（`/*.md` 已被 gitignore）。

## 五、未做

- 目录拖入（不是双击单文件）仍按 `directory-filter-types` 默认全集走，图片、压缩包仍可能进列表。本次只解决双击单文件，没动这个键。
- 信息行不做多行、不做滚动，只做「截断 + 省略号 + 悬浮看短版」这一条路径。

## 六、追加：同目录播放列表（2026-12-06 晚）

目标：PotPlayer 式——双击单个媒体文件时，自动把同目录相关视频建成播放列表。

### 实测先把选项搞清

本机 mpv 构建（`D:\mpvbuild`）里 `autocreate-playlist` 的取值是 **`<no|filter|same>`**，
**没有 `same-dir`**（传 `same-dir` 直接 `Error parsing option` / Fatal error，别照网上旧文档写）。

| 选项 | 测试目录（3 个 mp4 + 1 个 m4a + 1 张 jpg） | 结论 |
|---|---|---|
| `filter`（默认 types） | cnt=5 | 按 `directory-filter-types` 整目录收，图片、音频全混进来 |
| `filter` + `directory-filter-types=video,audio` | cnt=4 | 音频也进来，仍不是「同类」 |
| `filter` + `directory-filter-types=video` | cnt=3 | 双击音频文件时会得到一份纯视频列表，当前音频不在其中 |
| **`same`** | **cnt=3**（双击 m4a 时 cnt=1） | 按当前文件扩展名类别只收同类，视频归视频、音频归音频 |

顺序是自然序 `v1 → v2 → v10`，不是字典序 `v1 → v10 → v2`。

### 落点

| 文件 | 改动 |
|---|---|
| 生产 `mpv.conf` + `12.mpv\portable_config\mpv.conf` | 加 `autocreate-playlist=same`（带注释，说明与 `loop-file` 的关系） |
| `Models/SettingsDraft.cs` | 新增 `AutoPlaylist`（默认 `true`）；反推 `m.Get("autocreate-playlist","same") != "no"`，老配置的 `filter` 也算开；`SetPlaybackDefaults` 加 `true` |
| `Models/WritePlan.cs` | `ManagedProps` 登记 `AutoPlaylist`（漏登记会被每次保存当成「改过」） |
| `Services/WritePlanBuilder.cs` | `PutOrFill(..., "autocreate-playlist", d.AutoPlaylist ? "same" : "no", "AutoPlaylist")` |
| `Views/PlaybackView.xaml` | 「单曲循环」下方新增「同目录播放列表」一行 |
| `00.Core/setting.ahk` | 只改提示文案，不改逻辑（播放列表归 MpvSettings 管）：Button10 两句话尾部分别补「有播放列表时仅末集播完生效」「有播放列表时播到末集再停」 |

用 `PutOrFill` 而不是 `Put`：老配置盘上根本没有这个键，界面却按默认显示「开」。
不用 PutOrFill 的话，用户不碰开关就永远不会写盘，出现「UI 说开、mpv 实际不建列表」。

出厂默认开是安全的：上游默认单曲循环（`loop-file=inf`），列表建了也不推进，行为与升级前一致；
关掉单曲循环立刻变成连播。这就是「单曲循环与播放列表互不干扰」的两个正交开关。

### 实测

- `loop-file=inf`（单曲循环开）：6 秒内只有 `Playing: v1.mp4`，名单不推进、进程不退出。
- `loop-file=no`（关）：`v1 → v2 → v10` 连播，末集 `video EOF` 后 `Exiting... (End of file)`（`idle=once` 生效）。
- MpvSettings UI：新行三行说明完整、无重叠；点开关 `same → no`、再点 `no → same`，盘上同步；
  把 conf 改成 `no` 重启，开关正确显示为关（反推无误）。
- `setting.ahk` 直接运行驻留、窗口标题为「MyMPC 简单设置工具」（语法通过）。

### 已知边界

- `idle=once` 在有播放列表时**只在末集生效**，中间集播完接下一集，不会退出。setting.ahk 里已用提示文案说明，未改逻辑。
- `single_instance` 转发走 `MyMPC_ui.lua` 的 `loadfile`，每次双击都会**按新文件重建列表**（不是追加），与 PotPlayer 行为一致。

## 七、追加：播放列表入口与浮层（2026-12-06 深夜）

### 入口

`menu.conf` 第 2 行，紧跟「打开本地文件」：

```
打开播放列表	script-message-to MyMPC_playlist playlist		hidden=playlist_count == 0
```

菜单是 mpv 的 **Win32 原生菜单**（`video/out/w32_common.c` 读 `menu-data` 渲染，不是 Lua 画的），
`script-binding select/menu` 打开的是 select.lua 那份英文内置菜单，别拿它当验收对象。
`menu.conf` 的 `checked=` / `hidden=` 是 Lua 表达式，属性名用下划线（`playlist_count`），由 select.lua 用
`magic_get()` 转成 `playlist-count` 后求值。

### 浮层

新建 `scripts/MyMPC_playlist.lua`（约 60 行），不自己画 OSD：

- 直接调 `mp.input.select`（console.lua 渲染），自带滚动、上下键、PgUp/PgDn、鼠标点击、Esc 关闭，
  外观与右键菜单同源，不用再维护一套 ass-events 布局。
- 标题中文：`播放列表（57 项 · 当前第 41 项）`。
- 每项 `▶ 41  ★NSYNC - ...`：当前项用 ▶ 标记，序号按总数补零对齐（≥10 项时补），只留文件名不带目录。
- `default_item = playlist-pos + 1`，打开即定位到正在播的那一项。
- `submit` 里点当前项不重载（避免画面闪），点别的项走 `playlist-play-index`。

实测（`/d/Video`，57 项）：标题、序号、▶、当前项高亮（白底）、自动滚动到第 41 项全部正常。

### 资产接入（否则恢复默认就丢）

| 文件 | 改动 |
|---|---|
| `Assets/MyMPC_playlist.lua` | 出厂副本 |
| `MpvSettings.csproj` | `EmbeddedResource` → `MpvSettings.MyMPC_playlist.lua` |
| `Services/ConfigLocator.cs` | 新增 `PlaylistLua` 路径（`scripts\MyMPC_playlist.lua`） |
| `Services/WritePlanBuilder.cs` | **无条件**写回（缺文件或内容不同才写）。与「同目录播放列表」开关无关：开关关掉只是不自动建表，单文件列表照样要能看 |

验收：把生产脚本尾部加一行垃圾注释 → 启动 EXE 点「确定」→ 文件被写回出厂内容（md5 一致），已实测 pass。

### 语义澄清（用户当场提出的疑问）

`same` 是「同目录 + 同扩展名类别」，**不判断内容相关性**。`<测试目录>` 这种杂物间里有 57 个视频
（MV、广告、AVS 测试片、webm 全在），所以列表 57 项是正确结果；16 个 wav/flac/m4a 没有被收进来，
这恰好证明走的是 `same` 而不是 `filter`（`filter` 会到 73 项）。

真实剧集目录（同一部剧）用 `same` 就是想要的效果。若要「只收同名前缀」，mpv 没有现成开关，
得自研：扫描目录 + 按文件名共性（共同前缀 / SxxExx）重建列表，命名不规范时会误杀，暂不做。

### EXE

版本 1.1.4，`664,278` 字节，md5 `589dedc3`，三处已同步（`publish`、`12.mpv`、`MyMPC\MediaPlayer\mpv`）。

## 八、播放列表两个边界问题（2026-12-06 深夜二次修正）

两处都是 mpv 自身的实现细节，不是配置写错。

### 1. 子目录混进列表

`demux/demux_playlist.c:505`：

```c
if (dir_entries[n].is_dir || test_path(p, file, autocreate))
    playlist_append_file(p->pl, dir_entries[n].path);
```

扫目录时**子目录无条件入列表**（`directory-mode` 默认 `auto`→lazy，子目录作为条目保留，
播放时才展开）。所以 `<测试目录>` 里的 `LUTs`、`VirtualDub2`、`AVS备份`、`教程` 全部变成列表项。

修：`directory-mode=ignore` —— 不收录也不递归子目录。

代价：拖入 BD 结构目录（文件全在 `BDMV` / `VIDEO_TS` 子目录里）不再自动展开。
MPC-BE 的 `SearchFiles()` 对这两个名字有特判递归，mpv 没有对应开关。

### 2. 双击 VOB 只有 1 项

`options/options.c:1098` 的默认 `video_exts` 是
`3g2,3gp,avi,flv,ivf,m2ts,m4v,mj2,mkv,mov,mp4,mpeg,mpg,mxf,ogv,rmvb,ts,webm,wmv,y4m`，
**没有 vob**（也没有 mts）。`same` 模式用这张白名单判断「当前文件属于哪一类」
（`demux_playlist.c:545`），vob 匹配不上 → `autocreate = AUTO_NONE` → 不建列表，
只剩当前文件（`test_path()` 427 行对当前文件有短路，所以自己总在）。

修：`video-exts-append=vob` 与 `video-exts-append=mts`。

**坑**：写成一行 `video-exts-append=vob,mts` **不生效**。conf 里的 list 操作把整串当成
**一个元素** `"vob,mts"`，`${options/video-exts}` 打印出来是 `...,vob,mts`，肉眼看不出区别，
但 `bstr_in_list0()` 匹配不到 `vob`。必须拆成两行。

实测：一行 → vob 列表 1 项；拆两行 → 53 项。

### 3. 实测汇总（生产配置，`--config-dir` 直跑）

| 场景 | 改前 | 改后 |
|---|---|---|
| 双击 mp4（`MV1.mp4`） | 57 项（含 8 个目录） | **49 项**，无目录 |
| 双击 VOB（`N'Sync - Tearin' Up My Heart.vob`） | 1 项 | **53 项**（49 视频 + 4 vob） |
| 拖入目录（`<测试目录>`） | 82 项 | **74 项**，子目录不再递归（音频/图片仍收，目录播放不限类型） |

### 4. MPC-HC / MPC-BE 源码调研（用户提问：有没有播放列表相关正则）

**MPC-BE**（`src/apps/mplayerc/PlayerPlaylistBar.cpp`）：

- `CPlaylistItem::AutoLoadFiles()`：自动加载**同名**音频 / 字幕 / cue，靠
  `FindFirstFileW(name + L".*")` 通配 + `fn[name.GetLength()] != L'.'` 判断，**不是正则**。
- `SearchFiles()`：打开目录 / 打开文件时扫同目录 `*.*` —— **跳过子目录**（仅 `VIDEO_TS` /
  `BDMV` 在单选模式下递归进去）、只收 `m_Formats` 里已注册的扩展名（排除 playlist 类型）、
  `StrCmpLogicalW` 自然排序、`sl.size() > 1` 才当列表。
- 全仓 `std::regex` 命中 10 处，**没有一处参与选文件**，全部用于解析播放列表文件：
  ASX/RSS 的 `<Entry>` / `<REF HREF>`，以及 mpcpl 的 `(\d+)\*([a-z]+)\*(.+)`。

**MPC-HC**：`SearchFiles`、`FindFirstFile` + playlist 在仓库里都是 0 命中，
它**没有**「打开文件自动把同目录加入播放列表」这个功能。

结论（**已被第九节推翻，保留作对照**）：MPC-HC / MPC-BE 都不按名字选文件，
MPC-BE 的 `SearchFiles()` 等价于 mpv `filter` + `directory-filter-types=video` 再去掉目录。
当时判断「名字相关性必然误判、不做正则」——这条错了：PotPlayer 实测就是按名字收的，
见下一节。

**改后行为**：`<测试目录>` 这种杂物间目录 53 项是正确结果；正常剧集 / 单曲目录里
同目录同类文件就是相关的，不需要额外过滤。

## 九、按文件名建表（推翻第八节结论）

用户给出 PotPlayer 截图：双击 `★NSYNC - Tearin' Up My Heart (Promo).mp4`，
列表只有 8 项，全是 `★NSYNC - Tearin' Up My Heart` 的各种版本（含 `Tearing` 少一个字母的那版），
同目录另外 45 个视频一个没进。**POT 确实按名字判相关性**，第八节的「不做正则」结论作废。

### 判据

不做正则，做「归一化 + 首段相同 + 相似度」：

1. 归一化：去容器扩展名 → 剥 `(...)` `[...]` `{...}` → 删**第一个点之后**的版本段
   （`.4K.HEVC` / `.1080P`）→ 去尾部 `_slp` / `_new` / `_new_new` 等标记 → 压空白 → 小写。
   **保留 `★`、`'` 这类符号**：它们是区分不同版本的关键，去掉会让 `★NSYNC` 和 `N'Sync` 撞车。
2. 首个 token（按空白 / `-` / `_` 切）必须完全相同 —— 用来区分不同作品。
3. 归一化名的最长公共子序列比例 ≥ **0.72**。

样本校准（`<测试目录>`，当前文件 `★NSYNC - Tearin' Up My Heart (Promo).mp4`）：

| 候选 | LCS | 结果 |
|---|---|---|
| 6 个 `★NSYNC ... Tearin'` 变体 | 1.000 | 收 |
| `★NSYNC ... Tearing Up My Heart (Power Vision…)` | 0.964 | 收 |
| `N'Sync - Tearin' Up My Heart.vob` | 0.964 | **不收**（首 token `n'sync` ≠ `★nsync`） |
| 其它 45 个视频 | ≤ 0.43 | 不收 |

关键点：`N'Sync` 那两版 vob 相似度也是 0.964，只靠**首 token 不同**排除 —— 纯相似度做不到
POT 的结果，必须加这一条。

### 实现

`scripts/MyMPC_autolist.lua`（约 180 行）：

- 监听 `file-loaded`，只在 `playlist-count == 1` 时介入 —— 拖入多个文件、拖入目录、
  命令行传多文件都不会被改写。
- `utils.readdir(dir, "files")` 扫同目录，按上面的判据筛，自然序排序
  （数字段补零后比较，`E1 < E2 < E10`）。
- 逐个 `loadfile <path> append` 追加，最后 `playlist-move 0 <target>` 把当前项挪到位。

**两个 Lua 坑**：

1. `loadlist <path> append` 会把普通 mp4 当**播放列表文件**解析，日志报
   `Unable to load playlist`，条目直接丢弃。追加单文件必须用 `loadfile <path> append`。
2. `playlist-move 0 N` 移动当前项**不会重载播放**，`playlist-pos` 会跟着走。
   所以不需要「重建列表再跳转」，也就不会二次打开文件、不会丢记忆进度。
   ⚠ 参数含义有坑：`N` 不是绝对下标，`playlist-move 0 <target>` 会原地不动，
   必须传 `target+1` —— 见**第十节**。

### 实测

| 当前文件 | 结果 |
|---|---|
| `★NSYNC - Tearin' Up My Heart (Promo).mp4` | **8 项**，当前第 3 项（与 POT 截图逐项一致） |
| `Westlife - Fly Me To The Moon.4K.HEVC.mp4` | 4 项（含 `(Karaoke)` mkv、`_new`、`_new_new`） |
| `三星4K电视宣传片 驶向新世界.mp4` | 3 项（含 `SDR转HDR 对比`、`RTX VIDEO HDR`） |
| `N'Sync - Tearin' Up My Heart.vob` | 2 项（两个 vob 版本，不含 ★NSYNC 那 8 个） |
| `MV1.mp4` | 1 项（`MV1_nyx3.mov` 首 token 不同，不收） |
| `Earth Final Conflict S02…mkv` | 1 项（目录里没有同剧其它集） |

### 接线

| 位置 | 改动 |
|---|---|
| `mpv.conf`（生产 + 12.mpv） | `autocreate-playlist=no` 恒定。留着 `same` 会让 mpv 先建整目录列表，脚本看到 `count > 1` 就不介入 |
| `script-opts/MyMPC_autolist.conf` | 只有 `enabled=yes/no`，由「同目录播放列表」开关写 |
| `Assets/MyMPC_autolist.lua` | 出厂副本 |
| `MpvSettings.csproj` | `EmbeddedResource` → `MpvSettings.MyMPC_autolist.lua` |
| `Services/ConfigLocator.cs` | 新增 `AutoListLua` / `AutoListConf` |
| `Services/WritePlanBuilder.cs` | 脚本**无条件**写回；conf 按开关写；`autocreate-playlist` 恒 `no` |
| `Models/SettingsDraft.cs` | 反推改读 `MyMPC_autolist.conf` 的 `enabled`；文件不存在时回退 `autocreate-playlist != no` |

`directory-mode=ignore` 与 `video-exts-append` 仍留在 conf 里：脚本关掉时不再建表，
但它们对「拖入目录」和 mpv 自己的文件类型判断还有用，删了反而多一处要维护。

### 验收

- 开关闭环：`enabled`（缺文件）→ 点一次 `yes` → 再点 `no`，`autocreate-playlist` 始终保持 `no`。
- 脚本资产：把生产 Lua 尾部加垃圾注释 → 启动 EXE 点「确定」→ md5 回到出厂值（`63a307dd`）。
- 两态实测：`enabled=yes` → 8 项；`enabled=no` → 1 项。

### 已知边界

- 阈值 0.72 偏保守：`MV1.mp4` 与 `MV1_nyx3.mov` 首 token 不同，不会互收。
- 只比较同目录、同类型（视频/音频/图片分组，`vob` / `mts` 归视频），跨目录不处理。
- 命名差异过大（中文标题被改写、集号格式不统一）会漏收，宁漏不误收。

### EXE

版本 1.1.4，`672,470` 字节，md5 `90dc3854`，三处已同步（`publish`、`12.mpv`、`MyMPC\MediaPlayer\mpv`）。
（已被第十节的修正 EXE 取代，见那里的新数字。）

---

## 十、当前项落位错误：`playlist-move` 不是绝对下标

### 症状

双击 `H:\剧集\NCIS Los Angeles S03.720P\NCIS Los Angeles S03E02.720P.mkv`，
列表 23 项，但当前项被钉在**第 1 项**，第 2 项才是 `E01`，点「下一集」跳回去播 E01。

### 根因

`playlist-move <index1> <index2>` 的语义是「**把 index1 挪到 index2 那一项原本占据的位置**」，
不是「把 index1 挪到绝对下标 index2」。源码 `common/playlist.c:144`：

```c
int index = at ? at->pl_index : pl->num_entries;
MP_TARRAY_INSERT_AT(pl, pl->entries, pl->num_entries, index, entry);
int old_index = entry->pl_index;
if (old_index >= index) old_index += 1;
MP_TARRAY_REMOVE_AT(pl->entries, pl->num_entries, old_index);
```

先插入、再删原位，所以当 `index1 < index2` 时：
插到 index2 处让目标项(含自己)整体后移一位，接着删掉 index1 又让后面的全部前移一位 ——
两步正好抵消，**列表一行不变**。`playlist-move 0 1` 于是成了「返回 `true` 的空操作」。
向后挪（`index1 > index2`）不受这个抵消影响，这就是之前测 8 项版时没暴露的原因。

第九节写的「`playlist-move 0 <target>` 把当前项挪到位」是**错的**：当时核对的
`autolist: N 项，当前第 X 项` 是脚本自己算出的 `target+1`，不是列表实际 `playlist-pos`。

### 改法（`Assets/MyMPC_autolist.lua`）

```lua
if target > 0 then
    mp.commandv('playlist-move', '0', tostring(target + 1))
end
```

要让当前项落到绝对下标 `target`，必须传 `target+1`（按上面的推导，`p < q` 时最终落点是 `q-1`）。
`target+1` 越界时 `playlist_entry_from_index()` 返回 NULL，`playlist_move()` 走「挪到末尾」分支，
最终落在 `count-1`，正好是最后一集需要的落点，不必单独判边界。

### 实测（2026-12-07 凌晨，生产 conf）

| 当前文件 | 项数 | `playlist-pos` | 列表首两项 |
|---|---|---|---|
| `NCIS Los Angeles S03E02.720P.mkv` | 23 | **1**（修前 0） | `E01`, `E02`(播) |
| `NCIS Los Angeles S03E23-24.720P.mkv` | 23 | 22（末位） | 末项为当前文件 |
| `★NSYNC - Tearin' Up My Heart (Promo).mp4` | 8 | 2 | `(PAL).4K`, `(Promo).4K` |
| `N'Sync - Tearin' Up My Heart.vob` | 2 | 1 | — |
| `MV1.mp4` | 1 | 0 | — |
| 拖入 `D:\Video` | 74 | 1 | 未介入（`count > 1` 守卫） |

移动对播放无副作用：`playback-time` 1.00 → 1.21 → 3.00 s 连续，`path` 不变，
不重载、不丢进度；「上一集」也随之前进。

### EXE

版本 1.1.4（未发布，仍攒到下次一起发），`672,982` 字节，md5 `fa3b1bd0`，
四处已同步：`publish`、`12.mpv`、`<安装根>/MediaPlayer/mpv`（真实生产安装）、
`Assets`（出厂源）。生产脚本 `portable_config/scripts/MyMPC_autolist.lua` md5 `11586c81`。

> ⚠ 第一次只同步了 `12.mpv` 模板，漏掉真实生产目录 `<安装根>/MediaPlayer/mpv`，
> 用户实测仍是旧行为。三个 `MyMPC_autolist.lua` 副本全盘只有这三处，以后改脚本要一起写：
> `Assets`（源）→ `12.mpv`（打包模板）→ `MyMPC\MediaPlayer\mpv`（在用）。


---

## 十一、判据换成「标题核心」（v4）

用户拿 `<剧集清单>` 的剧集表 B 列（267 条真实 release 名）压测第九节的老判据，
暴露出它只适合「歌手 - 歌名.版本」这种命名，撑不住标准场景命名。

### 老判据的成绩（266 条去重样本，两两配对，真值按剧名+季集解析）

| 指标 | 结果 |
|---|---|
| 同剧对（应互收） | 1183 / 2151 = **55.0%** |
| 同集不同发布（必须互收） | 27 / 52 = **51.9%** |
| 不同剧对（不该互收） | 误收 **21 对** |

三种失效形态：

1. **`norm()` 删「第一个点之后」**：`Daredevil.Born.Again.S01E09.Straight.to.Hell...`
   归一化后只剩 `daredevil`，与空格命名的同一集（`daredevil born again s01e09 ...`）
   相似度 0.189。越是标准 release 命名，信息丢得越干净。
2. **尾部标签稀释**：`9-1-1 Nashville S01E08 1080p WEB h264-ETHEL` 与
   `… All Hands 1080p AMZN WEB-DL DDP5 1 H 264-NTb` 相似度 0.709，差 0.011 过不了阈值；
   文件名大半是分辨率/编码/组名，阈值怎么调都两头不讨好。
3. **首 token 撞车**：`The Sandman` 与 `The Boys` 的 norm 都被截成 `the`，相似度 1.000，
   21 对误收基本都出自这一类。

### 新判据

抽「标题核心」再比核心，`Assets/MyMPC_autolist.lua` 里 `core_of()` / `same_show()`：

```
剥扩展名 → 剥 () [] {} → 从 S01E02 / S01 / EP03 / 第3集 处切断
→ 丢发布标签（分辨率/编码/来源/音频/HDR/语言/REPACK/平台，含 WEB-DL、H 265、
   DDP5 1、DTS-HD MA 这些多词组合）→ 丢年份与尾部 _slp / _new / _v3
→ 分隔符 . _ - 统一成空格，压空白，小写
```

判定：核心完全相等 → 收；核心 token 数相同且只有一个 token 不同时，只容忍
「两个 token 都是单字符（`HDR10.A` / `.B` 版本号）」和「长度都 ≥ 4 且编辑距离 = 1
（`tearin` / `tearing`）」；其余一律不收。

| 指标 | 老判据 | v4 |
|---|---|---|
| 同剧召回 | 55.0% | **100%（2151/2151）** |
| 同集不同发布 | 51.9% | **100%（52/52）** |
| 不同剧误收 | 21 对 | **0 对** |

`Planet Earth II` / `III` 靠「差异 token 长度 < 4 不收」挡住，`The Sandman` / `The Boys`
靠「差异 token 两个」挡住，`n'sync` / `★nsync`（编辑距离 2）也挡得住。

### 真实目录回归（生产 conf，mpv 实跑，读 `playlist` 与 `playlist-pos`）

| 当前文件 | 视频数 | 老判据 | v4 |
|---|---|---|---|
| NCIS Los Angeles S03E02 | 24 | 23 | **24**（补回 `S03E21 Part 1 Hawaii Five-0 S02E21` 交叉集） |
| NCIS Los Angeles S03E21 交叉集 | 24 | **2** | **24** |
| NCIS Los Angeles S01E13 | 27 | 24 | 24（都正确排除 `NCIS S06E22/23`、`Callen & Gibbs.mkv`） |
| Agents of S.H.I.E.L.D S05E12 | 22 | 22 | 22 |
| Agents of S.H.I.E.L.D S07E07 | 13 | 13 | 13 |
| Arrow S08E06 | 11 | 10 | 10（正确排除 `Legends of Tomorrow S05E01`） |
| Daredevil Born Again S01E05 | 9 | 9 | 9 |
| Lois And Clark TNAOS S01E04 | 43 | 21 | 21（补回 `S01E01E02` 双集文件） |
| Hunting Season S01E05 | 8 | 8 | 8 |
| Men At Work S02E05 | 29 | 21 | 21 |
| Marvels The Defenders S01E05 | 8 | 8 | 8 |
| ★NSYNC (Promo).mp4 | 53 | 8 | 8（`tearin`/`tearing` 靠编辑距离 1 保住） |
| N'Sync ... .vob | 53 | 2 | 2（`n'sync` ≠ `★nsync`） |
| Échame La Culpa `.A.mkv` | 53 | 2 | 2（单字母版本号） |
| MV1.mp4 | 53 | 1 | 1 |
| 拖入 `<测试目录>` | 74 | 74 | 74（`count > 1` 守卫，未介入） |

### 实现细节

- `script-opts` 里的 `threshold` 已删，只剩 `enabled`（老 conf 里若还留着 `threshold`
  也不会有影响，`read_options` 会忽略未声明的键）。
- `core_of()` 对每个候选只算一次，`build()` 先把当前文件的核准备一份再逐个比，
  目录 74 个文件也只算 74 次核心，没有 O(n²) 的字符串运算。
- 脚本末尾 `return { core_of = ..., same_show = ... }` 只供离线校验脚本 `dofile` 后
  比对用，mpv 会忽略脚本的返回值。

### 验证脚本

`<验证脚本目录>/`：
`names.txt`（266 条 B 列原文）、`harness.py`（Lua 判据的 Python 复刻 + 真值 + 指标）、
`realdir.py`（真实目录取表对比）、`REPORT.md`（结论表）。

### EXE

版本 1.1.4，md5 `1c9a724e`，三处已同步（`publish`、`12.mpv`、`MyMPC\MediaPlayer\mpv`）；
生产脚本 `MyMPC_autolist.lua` md5 `abfc2b05`（`Assets` / `12.mpv` / 生产三处一致）。

---

## 十二、中文 / 动漫命名（v5）

用户又给了 18 个中文与动漫剧集目录，暴露出 v4 的盲区：`[组名][片名][01][BDRIP][1440x1080]`
这种竖线命名，`s = s:gsub('%b[]','')` 会把片名一起删掉，核心为空 → 只播当前文件。

### 命名形态与对策

| 形态 | 例子 | 对策 |
|---|---|---|
| 竖线番剧 | `[A.I.R.nesSub][Gundam_W][01][BDRIP][1440x1080][HEVC_FLACx2][CHS][8737DA62]` | 括号组 ≥ 3 时按内容判断：纯数字→`EP` 标记；含 BDRIP/分辨率/编码/语言/哈希等→丢；其余（片名、字幕组）保留 |
| MV 单括号 | `Five - If Ya Gettin' Down (…) [Tn3i9nvZYNo].webm` | 括号组 < 3 → 沿用老规矩，整段丢（避免 `[Official Video]` 拆散同曲多版本） |
| `EP` 后缀 | `东游记.EP01` / `雷霆第一关.2000.EP01` | 已有 `EP%d` 标记 |
| `第N話` | `[EMTP-Raws]天空戦記シュラト 第24話 「…」` | 原来只认 `第N集/第N话`，补上繁体 **話**（这是 38 项 vs 1 项的区别） |
| 空格数字 | `花木兰 01` / `铠传 01.HEVC` / `烈火雄心Ⅱ 18` | 中文后跟的数字 token 直接丢 |
| 紧贴数字 | `huangjinhun01` / `郑板桥01` / `追魂交易01 国粤双语` | 新增：token 尾部两位数字，前缀 ≥ 3 字节且含字母/中文 → 剥掉 |
| 纯数字文件名 | `01.m2ts` / `02.m2ts`（天龙八部） | 核心就是 `"01"`：两个纯数字核心视为同一部作品 |
| 2 字中文核心 | `铠传` | 长度判据按**字节**（`#core`）：中文 2 字 = 6 字节通过，拉丁仍要 3 字符 |

顺带修了一个 CJK 编辑距离的坑：`冥界篇前章` / `后章` 差一个汉字，按字节比距离是 3
（`后` = E5 90 8E、`前` = E5 89 8D），旧 `near()` 直接判否，导致前章/后章被拆成两张表。
改成「差异区段是 1 个 ASCII 字节，或 2~4 个非 ASCII 字节」才算改了一个字符。

### 实测（生产 conf，mpv 实跑，读 `playlist` / `playlist-pos`，期望值来自判据侧）

| 目录 | 视频数 | 入表 | 当前项 | 说明 |
|---|---|---|---|---|
| 东游记 | 30 | 30 | 16 | `EP01…` |
| 高达W.1080P | 70 | 50 | 35 | 排除 DramaCD / NCOP / PV / Trailer |
| 花木兰 | 20 | 20 | 11 | |
| 黄金魂 | 13 | 13 | 7 | `huangjinhun07` 紧贴数字 |
| 机动武斗传G高达.1080P | 66 | 49 | 34 | 排除 Logo / Vol SP |
| 铠传 | 50 | 39 | 26 | 排除 OVA1/2/3（不同作品） |
| 铠传.1080P | 74 | 39 | 14 | 同上 |
| 雷霆第一关 | 32 | 32 | 17 | `…2000.EP17.双语中字.DVDRip` |
| 烈火雄心Ⅱ | 35 | 35 | 18 | 罗马数字 Ⅱ |
| 魔神英雄传 | 40 | 37 | 26 | 排除 Logo、`Shin Mashin…`（续作） |
| 魔神英雄传2 | 55 | 46 | 28 | 排除 Vol SP |
| 圣斗士 极乐净土篇 | 8 | 6 | 5 | 排除 OP1/OP2 |
| 圣斗士 冥界篇 | 14 | 12 | 7 | **前章 + 后章合并**（CJK 距离修复） |
| 圣斗士 十二宫篇 | 16 | 13 | 9 | 排除 OP/ED |
| 天空战记 | 46 | 38 | 24 | `第24話`（繁体） |
| 天龙八部 | 46 | 45 | 24 | `01.m2ts`…`45.m2ts` + 1 个 `EP01.*.mkv` 未收 |
| 郑板桥(粤语) | 28 | 28 | 16 | `郑板桥16` |
| 追魂交易 | 20 | 20 | 11 | `追魂交易11 国粤双语` |
| NCIS S03.720P | 24 | 24 | E02 | 英文回归 |
| <测试目录> ★NSYNC (Promo) | 53 | 8 | 3 | 英文回归，仍是 8 项 |
| N'Sync vob | 53 | 2 | 2 | `n'sync` ≠ `★nsync` |
| Échame La Culpa `.A.mkv` | 53 | 2 | 1 | A/B 版本 |
| MV1.mp4 | 53 | 1 | 1 | |
| 拖入 <测试目录> | 74 | 74 | — | `count > 1` 守卫，未介入 |

266 条英文 release 样本用 Lua 版判据复算仍是 **100% 召回 / 0 误收**。

### EXE

版本 1.1.4，md5 `63de2f8f`，三处同步；脚本 md5 `f796cc84`（`Assets` / `12.mpv` / 生产一致）。

---

## 十三、窗口吸附开关（snap-window）

客户要求补一个「窗口贴边」开关，与 MPC-HC / MPC-BE / PotPlayer 的同类选项对齐。

### 源码行为（不是按名字猜的）

`video/out/w32_common.c:850`（`snap_window`）——只在 Windows 生效，处理 `WM_MOVING`：

- 只吸附**屏幕工作区四边**（`get_working_area`，含任务栏边界），**不吸附其它程序的窗口**；
- 阈值 `(dpi * 16) / 96`，96 DPI 下就是 16 px；左右互斥、上下互斥；
- 吸附后记 `snap_dx/dy`，拖离时按光标相对偏移自动解开，不会「粘住不放」；
- 选项默认 `no`（mpv 出厂值，`--snap-window` 文档未列默认即为关）。

### 接入

| 文件 | 改动 |
|---|---|
| `Models/SettingsDraft.cs` | 新增字段 `_snapWindow` + 属性 `SnapWindow`；`LoadFrom` 读 `snap-window`（缺键按 `no`）；`SetVideoDefaults()` 置 `false` |
| `Models/WritePlan.cs` | `ManagedProps` 登记 `SnapWindow`（漏登记会让每次保存都当成「改过」，整文件重写） |
| `Services/WritePlanBuilder.cs` | 紧跟 `keepaspect-window` 之后 `Put(..., "snap-window", YesNo(d.SnapWindow), "SnapWindow")` |
| `Views/VideoView.xaml` | 画面页「窗口」卡片新增一行「拖动窗口时吸附屏幕边缘」 |
| 生产 / 模板 `mpv.conf` | `keepaspect-window=no` 后补三行注释 + `snap-window=no` |

默认值按要求设为**关**；`ResetAll` / `--default` / 导入都会把它写回 `no`。

### 验证

- `dotnet build` 0 警告 0 错误。
- `--plan-only` 两组：
  - 不传 patch（盘上已是 `no`，默认也是 `no`）→ 计划里**没有** `snap-window`，
    说明 `ManagedProps` 登记正确，不会每次保存都重写；
  - `--apply-patch={"SnapWindow":true}` → `snap-window  no → yes`，`Append=false`
    （原位替换已有的行，不会在文件尾重复追加）。
- mpv 实读（生产 conf，`--idle=yes` + Lua 读 `options/snap-window`）：
  `snap-window=no`、`keepaspect-window=no`，日志中两条 `Setting option ... (flags = 4)`，
  无 `option requires parameter` 之类的解析错误。
- 生产 conf 保持 CRLF、模板保持 LF（两者原本就不同），UTF-8 完好。

### EXE

版本 1.1.4，`682,198` 字节，md5 `806da3eb`，`publish` / `12.mpv` / `MyMPC\MediaPlayer\mpv` 三处一致。
