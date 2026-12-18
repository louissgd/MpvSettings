# MpvSettings 1.2.2 改动记录（本机开发版）

> 1.2.2 是两个 bugfix：① 1.2.1 新加的「使用简约音乐卡片增加分辨率选项」设置后生效但重开设置程序不回读；
> ② 关闭 MPV（音频、视频都复现）窗口先缩回默认小窗一闪才退出。
> 本轮按用户要求：升版 1.2.2 + 记录改动 + 同步本地环境（三处 EXE / 本地配置），**不 commit / push / tag / Release**。

---

## 0. 起因与边界

- 用户报 ①：截图里红框选项选「大（2200×1200）」后 mpv 按 2560×1200 开窗、生效正常，但重开设置程序又显示「默认（1300×700）」。
- 用户追加 ②：每次关闭 MPV，播音频/视频都会先看到一闪而过的小窗口再退出，要求一并修。
- 交付：源码 + 本地配置同步 + `--default` 验证；仓库不动。
- 版本：csproj 四处 `1.2.2` / `1.2.2.0`。

## 1. bugfix ① — music_size 从不写盘导致回读失败

**根因**：`Models/SettingsDraft.cs:930` 从 `script-opts/MyMPC.conf` 读 `music_size` 反推下拉索引，
但 `Services/WritePlanBuilder.cs` 的 `BuildMyMpcConf()` 从 1.2.1 起只写 `music_w / music_h / music_rx / music_widen`，
**没有写 `music_size`**。全仓 grep 该键只有读侧一处。每次 LoadFrom 都拿到缺省 `"default"` → 索引 0 →
界面恒显「默认（1300×700）」。现场生产配置也是 `music_w=2560 / music_h=1200 / music_widen=yes` 且无 `music_size`，与现象一致。

**修法**：`BuildMyMpcConf()` 在 `cover_mode` 之后写一行
`music_size=default|large`，值取 `baseSize`（= `MusicSizeIndex==1 && MusicSizeInteractive ? 1 : 0`，
与 `music_w/h/rx` 同源，受同一显示分辨率门控）。不注册新键、不动读侧、不动 Lua。
`MusicSizeIndex` 1.2.1 已在 `WritePlan.ManagedProps` 与 `uiChanged` 登记表里，diff 链路不用补。

**其它选项审计**：逐项比对读键/写键，无第二个孤儿键。
`loop-file / loop-playlist / shuffle` 经 `LoopModeKeys[]` 写、`sub-codepage` 经内联 `KeyChange` 写，
字面 grep 看不到但不是 bug；`fit_ratio` 是老配置兜底读、现值写 `fit90.conf: ratio`；
`audio-spdif` 只读作提示不写。`deinterlace` 写 `auto/no`、读按 bool，`auto` 落回默认 true 恰好等于「开」，
属巧合但当前无错。

## 2. bugfix ② — 关闭播放器闪小窗

**实测**：临时配置目录（含 `sws-allow-zimg=no`）跑真 mpv 0.42，msg-level 开 `cplayer=v`，
记录时间戳 + `osd-dimensions` + profile 事件：

```
[2.012] QUIT-CMD        path=... dim=1280x720 geo=[]
[2.016] core-idle=true  path=... dim=1280x720 geo=[]
[2.016] Applying profile 'no-art'        （[no-art] 条件在退出瞬间重新命中）
[2.117] Setting option 'geometry' = '1200x450'
[2.120] Window size changed to: 1200:450 ← 肉眼可见的闪一下
[2.123] end-file path=[nil]
```

音频侧是另一条：`[cover-art] profile-restore=copy` 在退出时还原 geometry，
2560×1200 → 202×180 → 再回 2560×1200，闪得更明显。

**根因**：`quit` 后 core-idle 先翻 true、文件轨被摘，两条条件 profile 在进程退出前的几毫秒里重新求值：
- `audio-info.conf [no-art]`：`p["current-tracks/video"] == nil and p["idle-active"] == false` 重新成立 → 写 1200x450；
- `cover-art.conf [cover-art]`：`profile-restore=copy` 还原命中前 geometry。
两者都让 VO 真的改一次窗口尺寸。

**修法（两处）**：
1. `WritePlanBuilder.BuildAudioInfo()` 给 `[no-art]` 的 profile-cond 加退出门：
   `... and (p["playlist-pos"] < 0 or (p["path"] ~= nil and p["core-idle"] == false))`
   - 冷启动（playlist-pos < 0）：照常命中，初始 1200x450 窗口不变；
   - 播放中（path 非 nil 且 core-idle=false）：照常命中；
   - 退出（core-idle=true 且 path 仍在）：不命中；
   - end-file 之后（path=nil、playlist-pos>=0）：不命中。
2. `Assets/MyMPC_ui.lua` 加 `core-idle` 观察器：记住最后一次有效窗口尺寸（w/h > 100），
   core-idle 翻 true 时把该尺寸写回 `geometry`，压住 `[cover-art]` 还原与切集竞态。
   正常播放中不碰 geometry，用户手拖窗口照常。

**本机实测**（临时目录，真 mpv）：

| 场景 | 关闭时 profile 事件 | 关闭时 VO 尺寸 |
|---|---|---|
| 视频 `<测试片名>`（1280×720） | 无 Applying/Restoring | 1280×720 保持 → 退出 |
| 有封面音频 MP3（2560×1200 + 加宽） | 仅 `[cover-art]` 还原，随即被冻结覆盖 | 2560×1200 保持 → 退出 |
| 两首 MP3 播放列表切集 | 第二首正常 2560×1200 | 切集尺寸不变 |

修复前同样场景下视频 1280×720 → 1200×450、音频 2560×1200 → 202×180。

## 3. 同步的文件（源码 / 仓库侧）

| 文件 | 改动 |
|---|---|
| `MpvSettings.csproj` | 版本 1.2.2 / 1.2.2.0 |
| `Models/SettingsDraft.cs` | 不动（读侧 1.2.1 已正确） |
| `Services/WritePlanBuilder.cs` | `BuildMyMpcConf` 加 `music_size`；`BuildAudioInfo` 的 `[no-art]` profile-cond 加退出门 |
| `Assets/MyMPC_ui.lua` | 加 core-idle 冻结窗口尺寸 |
| `docs/功能说明.md` | 音乐卡片档位行的落点补 `music_size`；保留用户已有的 MP3 标签段落本次不动 |
| 本记录 + `docs/development/` 脱敏版 | 新建 |

## 4. 本地环境同步（不进仓库）

- 三处 EXE：publish → `<项目根>\12.mpv\MpvSettings.exe`、生产目录，备份旧 EXE 后再覆盖。
- 本地配置：`12.mpv\portable_config\audio-info.conf` 与生产同文件按新 profile-cond 更新；
  `script-opts/MyMPC.conf` 补 `music_size=large`（生产当前是 2200×1200 + 加宽 = 2560×1200）；
  `scripts/MyMPC_ui.lua` 用新 Assets 覆盖（旧版本就落后于 Assets）。

## 5. 验证

- 临时目录 `--default` 写盘核对 `music_size=default`、新 `[no-art]` profile-cond、Lua 冻结段存在；生产配置不被污染。
- 真 mpv 关闭实测见第 2 节三行表格。
- 三处 EXE md5 一致。
- 未 commit / push / tag / Release。

## 6. 补充修复（同版）：音乐卡片模式 启动/关闭 闪「仅封面」

用户验证 1.2.2 初版：视频、有封面「仅封面」、无封面均正常；仅「音频卡片」双击播放先显示一瞬「仅封面」再切到卡片，关闭反过来（先还原成仅封面再关窗）。

**实测时序（生产配置副本，真 mpv）**：
- 启动：`file-loaded` 后 Lua 拿核心锁晚约 20ms，VO 先按 `geometry=2200x1200` 渲染封面居中帧（zoom=0/pan=0 或旧 pan），30~40ms 后才被 Lua 改成 `video-zoom=-0.1255 / video-pan-x=-0.4418` 并画卡片 overlay → 肉眼看到「仅封面 → 卡片」。
- 关闭：`quit` 时文件轨被摘 → `[cover-art]` 条件转 false → `profile-restore=copy` 把 geometry 还原成自动适配的 202x180、zoom/pan 归 0 → VO 渲染缩小居中封面帧；随后 Lua `end-file` 的 `art_stop()` 又还原一次 zoom/pan 并摘 overlay → 末帧变成「仅封面」才关闭。

**修法（3 处）**：
1. `WritePlanBuilder.BuildCoverArt()` 卡片模式（mode=0）：`geometry` 后追加静态初始 `video-zoom` / `video-pan-x`（与 Lua `art_zoom()/art_pan()` 同源：ART_LEFT=64，artwork = h>=1000?1100:0.86h；pan 按正方形封面计算并把 left 夹在 [4,64]）。profile 应用同刻就带 zoom/pan，首帧直接是卡片位置；非方封面/手动改窗口后由 Lua `art_pin` 按实测修正。
   - 1300x700 → `video-zoom=-0.217591`、`video-pan-x=-0.473422`
   - 2200x1200 → `video-zoom=-0.125531`、`video-pan-x=-0.441818`
2. `Assets/MyMPC_ui.lua`：
   - `art_decide()` 在卡片+有封面激活时置 `user-data/mympc-cover-card=true`；非退出 `art_stop()` 清 false；退出时保留。
   - 新增 `art_size_pending_until` 目标尺寸兜底：激活后 1s 内 `osd-dimensions` 仍是旧窗口（202x180）时，art_pin/art_redraw 先按 `music_w x music_h`（无封面 1200x450）排版，真实尺寸到位即交回；避免用旧尺寸算 pan 与 overlay 分辨率。
   - `file-loaded` 回调把 `art_decide()` 提到最前，减少排队延迟。
   - `end-file` 读事件 `reason`：`quit` 时 `art_stop(true)` 跳过 `art_position(false)` / `aov:remove()` / `sid` 还原，`ov` 也不摘，末帧保持卡片原样；正常切集/结束仍走完整还原。
3. `WritePlanBuilder.BuildCoverArt()` 的 `profile-cond` 补 `or p["user-data/mympc-cover-card"] == true`：退出瞬间即使 track 被摘、image 条件转 false，profile 仍保持命中，不触发 `profile-restore=copy`；切视频/正常结束由 Lua art_stop 清 false，行为不变。
   （试过 `playback-abort == true` 当退出门：mpv 先清 track 触发 profile 重算、后置 playback-abort，晚一拍；实测仍先 restore 再 apply，弃用。）

**实测结果（生产配置副本）**：
| 场景 | 修复后 |
|---|---|
| 封面卡片启动 | profile 应用同刻带 `video-zoom=-0.125531`、`video-pan-x=-0.441818`，首帧 VO `(64,50) 1100x1100` |
| 封面卡片关闭 | 无 Restoring profile cover-art；窗口不再变 202x180；末帧仍 `(64,50) 1100x1100` |
| 无封面卡片 | 1200x450 正常 |
| 仅封面模式 | 行为不变（flag 不置，沿用 image 条件） |
| 卡片→视频切集 | cover-art 正常还原，视频按 1280x720 打开 |
| 两首封面歌切集 | 与基线一致（切集瞬间仍有 restore/reapply，不属本次范围） |

**同步**：三处 EXE md5 `1008a272ab762cf3bacdaa060e4e7349`；生产 `cover-art.conf`（2200x1200）与 `12.mpv`（1300x700）由新 EXE 生成；`scripts/MyMPC_ui.lua` md5 `7abaa1faabe423d90d8f90e7d4768a5e` 三处一致；旧 EXE/配置备份在 `<项目根>/_bak_exe_1.2.2_fix_20261216_221146`。

## 7. 补充修复（同版）：双击打开 / 切歌 仍有闪烁（检测文件后再定界面）

用户验证第 6 节后：「双击打开文件还是有闪烁（包括切歌），关闭已修好」。要求：双击时先检测文件、确定界面后再显示；切歌前 100ms 沿用原界面，确定新界面后再一次性切换。

**根因（真 mpv 实测时序）**：
- 冷启动：`current-tracks/video/image` 要等 `file-loaded`（≈0.18s）才更新；VO 在 ≈0.145s 就按未命中 profile 的默认尺寸开窗 → 先闪 1200x450 / 202x180 再跳到最终尺寸。`track-list` 在 ≈0.02s 就带 `image` 标记。
- 切歌：`end-file` 后旧 profile 条件抖动触发 `profile-restore=copy` 还原 geometry/zoom/pan；有封面音频 → 无封面音频时新文件暂无视频轨，`force-window=no` 使 VO 被销毁（窗口消失 ~130ms）再重建；且 copy 还原把 geometry 写成空值，重建先按默认 960x540 开窗再弹回 1200x450。

**修法**：
1. `Assets/MyMPC_ui.lua`：界面档位统一由 Lua 裁决，写 `user-data/mympc-ui`：`"cover"`（有封面纯音频：卡片/仅封面）、`"compact"`（无封面纯音频）、`false`（视频/idle）。`track-list` observer 一出现（冷启动 ≈0.02s）就定档，两个 profile 在 VO 创建前就位；`ui_kind_for()` 按 track-list 的 image/albumart/audio 判定，不再依赖晚到的 current-tracks。
   - 切集保持旧画面：`end-file`（还有下一项）停定时器、`hold_visual=true` 冻结 overlay/zoom/pan/窗口；`track-list` 出现时若档位不变等 `file-loaded` 重画，档位变了记 `pending_kind` 并保持旧画面到新文件 `playback-restart` 再一帧切换（`set_ui_kind` + `art_decide` + `decide` + 兜底尺寸守护）。
   - 切集时开 `force-window=yes`（只在 `end-file` continuing 时开，不在启动时开——启动常开 force-window 会先弹出默认 960x540 窗反而造成冷启动闪烁）：切到无封面音频时 mpv 不再拆窗重建。
   - 切到 compact 时紧跟 `user-data` 立刻写回 `geometry=1200x450`（不先做同步属性查询，`get_property_native` 会被初始化中的 VO 阻塞 ~100ms），再补 0.03/0.12/0.3s 兜底。
   - 移除 `user-data/mympc-cover-card` 机制（退出冻结改由 `user-data/mympc-ui` 档位 + `art_stop(true)` 负责）。
2. `WritePlanBuilder.BuildCoverArt()`：`profile-cond` 改为 `p["user-data/mympc-ui"] == "cover"`；`profile-restore=copy` → `copy-equal`（退出时只有值仍等于 profile 写入值才还原：切到 `[no-art]` 已写 1200x450 时不覆盖 geometry，zoom/pan 照常还原，避免 copy 还原成空值导致 960x540 中转帧）。
3. `WritePlanBuilder.BuildAudioInfo()`：`[no-art]` 的 `profile-cond` 改为 `p["user-data/mympc-ui"] == "compact"`；`[no-file]` 保持 `idle-active == true`。

**实测结果（生产配置副本 1300×700，真 mpv）**：
| 场景 | 修复后 |
|---|---|
| 冷启动有封面音频（卡片） | ≈0.15s 直接以 1300x700 开窗，无 202x180/小窗中间帧 |
| 冷启动无封面音频 | ≈0.16s 直接 1200x450 |
| 冷启动视频 | ≈0.19s 直接按视频 1280x720 开窗 |
| 冷启动「仅封面」模式 | ≈0.15s 直接按封面原始尺寸（测试封面 202x180），无中间帧 |
| 封面→封面切歌 | 窗口/zoom/pan 全程不变 |
| 封面→无封面切歌 | 旧画面保持到 1.220s，单步 1300x700→1200x450（无拆窗、无 960x540 帧） |
| 无封面→封面切歌 | 单步 1200x450→1300x700 |
| 封面→视频切歌 | 旧卡片保持到 playback-restart，单步 1300x700→1280x720，zoom/pan 归零 |
| 无封面→视频切歌 | 单步 1200x450→1280x720 |
| 视频→封面切歌 | 单步 1280x720→1300x700 |
| 手动 playlist-next（reason=stop） | 同上，切歌正常 |
| 确认 copy-equal 必要性 | 用 copy 时封面→无封面仍闪 960x540；用 copy-equal 后消失 |

**同步**：publish 新 EXE → `12.mpv\MpvSettings.exe`（md5 `9ae36e0ff31368caeb0913be019dd513`，与 `MpvSettings\publish\MpvSettings.exe` 一致）；`12.mpv\portable_config\cover-art.conf`、`audio-info.conf`、`scripts\MyMPC_ui.lua`（md5 `2d892bde04187dafa5c47737fb485b8d`，与 Assets 一致）由新 EXE 生成/覆盖；旧 EXE 与旧配置备份在 `<项目根>/_bak_exe_1.2.2_fix2_20261216_223700`。未 commit / push / tag / Release。
## 8. 补充修复（同版）：仅封面模式 + 无封面音频 界面全空（只剩 1200x450 黑框）

用户反馈：第 7 节修完后，配置为「只显示封面」时播放无封面的音频，界面被整个删掉，只有 1200×450 黑框，没有任何显示；要求从卡片模式补回来。

**根因**：`MyMPC_ui.lua` 的 `decide()` 里 `no_art = o.cover_mode ~= "cover" and ...` 把「仅封面」模式整体排除；`music_should()` 又在 `cover_mode == "cover"` 时无条件返回 false。结果仅封面模式下：
- 有封面音频：mpv 原生渲染封面，正常；
- 无封面音频：没有封面可铺，[no-art] profile 仍按 `mympc-ui=="compact"` 把窗口开成 1200×450，但 Lua 既不画音乐页也不画紧凑信息窗 → 纯黑框（1.2.1 起就存在，本轮才被用户遇到）。

**修法**（只改 `Assets/MyMPC_ui.lua`，两个 conf 与 EXE 其他逻辑不动）：
1. `decide()`：去掉 `o.cover_mode ~= "cover" and` 前置条件。`has_video` 已包含封面轨（image/albumart），所以有封面音频仍不会画紧凑窗；无封面音频且未进音乐页时走 `no_art` → 画卡片模式同款紧凑信息窗（时间/时长/标题/进度条/柱形/格式）。
2. `music_should()`：`if o.cover_mode == "cover" then return false end` 改为 `if o.cover_mode == "cover" and has_cover then return false end`；仅封面模式遇到无封面音频时退回卡片模式同一套：有歌词画歌词页，无歌词画紧凑信息窗。有封面音频仍只显示封面、不叠任何 Lua 画面。

**实测（真 mpv，`cover_mode=cover` + autofit-larger，窗口截图核对）**：
| 场景 | 修复后 |
|---|---|
| 仅封面 + 无封面音频（无歌词） | 1200×450，显示紧凑信息窗（进度条/柱形/格式），不再黑框 |
| 仅封面 + 无封面音频（有 .lrc 歌词） | 1200×450，显示歌词页（与卡片模式无封面分支一致） |
| 仅封面 + 有封面音频 | 按封面原始尺寸 240×240 只显示封面，不叠任何信息窗 |
| 仅封面 有封面↔无封面 切歌 | 240×240 ↔ 1200×450 单步切换，无拆窗 |
| 卡片模式 + 无封面音频 | 与修复前一致（1200×450 紧凑信息窗） |

**同步**：publish 新 EXE → `12.mpv\MpvSettings.exe`（md5 `f43db4228bc02b1552cd52afc758669a`，与 `publish` 一致）；`12.mpv\portable_config\scripts\MyMPC_ui.lua` md5 `adfb3a374b15841d6236e9b1707d4e54`（与 Assets 一致）。另外发现生产 `12.mpv\portable_config\script-opts\MyMPC.conf` 仍是 12-10 旧文件（缺 `cover_mode`/`music_size`/`music_*` 键），本次由新 EXE 重新生成并同步（`cover_mode=card`、`music_size=default`、`music_w=1300`）。旧 EXE 与旧配置备份在 `<项目根>/_bak_exe_1.2.2_fix3_20261216_225733`。未 commit / push / tag / Release。
## 9. 补充调整（同版）：紧凑信息窗 标题/时间对调、标题 2 行、放宽截断

用户要求：紧凑信息窗（无封面纯音频的 1200×450 信息窗）把时间和标题位置对调，标题允许 2 行、截断不要那么短。

**改动**（`Assets/MyMPC_ui.lua` 的 `redraw()`）：
1. 布局对调：标题移到顶部原「当前时间」位（`y=0.045H`，`F_TITLE=0.14H`），当前时间移到原标题位（`y=0.40H`，`F_TIME=0.155H` 粗体）；总时长+曲序保持 `0.27H`。
2. 标题 2 行 + 流式下移：用 `wrap2` 折行（最多 2 行，超出末行加省略号），按实际行数算 `title_bottom`，`meta_y = max(0.27H, title_bottom + 0.04H)`、`time_y = max(0.40H, meta_y + F_META + 0.06H)`，2 行标题时下面两项顺次下移不叠字（实测 2 行：meta≈0.39H、时间≈0.525H，未压到 0.85H 进度条）。
3. 放宽标题截断：标题已在上方（右侧柱形/格式文字在 0.5H 以下），横向不再让出右侧，折行宽度由 `0.60W - x0 - 0.8F_TITLE` 放宽到整窗宽 `W - 2*x0`；同一标题从「A Very Very Long / Example Audio…」变为「A Very Very Long Example Audio / Track Title With Many Words.wav」。
4. 顺手修 `wrap2()` 截断 bug：原来只置 `lines[3]=nil`，会留下 `lines[4..]` 的空洞，`#lines` 仍返回 4 → 按 `#lines` 算行数的排版会错位；改为从尾部删到只剩 2 行再加省略号。

**实测（真 mpv 窗口截图，1200×450）**：短标题（1 行）/ 长标题带空格（2 行不叠字、完整显示）/ 超长无空格（按字符折 2 行 + 省略号）均正常；卡片模式音乐页的 `wrap2` 调用不受影响。

**同步**：publish 新 EXE → `12.mpv\MpvSettings.exe`（md5 `02b70ae5a109c7c0ea7573892fe8f23c`，与 publish 一致）；`scripts\MyMPC_ui.lua` md5 `294516e3ca6d9e2744dcd158b7295c20`（与 Assets 一致、与 EXE 内嵌一致）；备份 `<项目根>/_bak_exe_1.2.2_fix4_20261216_230450`。未 commit / push / tag / Release。

## 10. 发版记录（2026-12-16 23:10）

- **提交**：commit `1ddd015`「1.2.2：修复 music_size 回读、启动/切歌/关闭窗口闪烁、仅封面无封面黑框，紧凑信息窗排版调整」，5 文件：`Assets/MyMPC_ui.lua`、`MpvSettings.csproj`、`Services/WritePlanBuilder.cs`、`docs/功能说明.md`、`docs/development/MpvSettings_1.2.2_改动记录.md`（第 1~9 节）。已推 `origin/main`（`1ddd015757344ceb6e87e35dce738b87051ae215`）。
- **tag**：annotated `v1.2.2` 指向 `1ddd015`（tag 对象 `474d64847d3d2f21241981d54d0e720dabfd2651`），已推远端。
- **发版前验收**：
  - `dotnet build -c Release` 零警告零错误；`dotnet publish -c Release -r win-x64 -o publish` 产物与 `12.mpv`、`<MPV安装目录>` 三处 EXE 同哈希。
  - 临时配置目录（完整副本）跑 `MpvSettings.exe --config-dir=<临时配置目录> --default` 退出码 0：`MyMPC.conf` 写出 `cover_mode=card / music_size=default / music_w=1300 / music_h=700 / music_rx=780 / music_widen=no` 等 18 行；`cover-art.conf` 为 `profile-cond=p["user-data/mympc-ui"] == "cover"` + `profile-restore=copy-equal` + `geometry=1300x700` + 静态 zoom/pan；`audio-info.conf` 为 `[no-art] mympc-ui == "compact"`；写回 Lua 与 `Assets/MyMPC_ui.lua` 逐字节一致；生产配置未动。
  - 脱敏自检：`docs/development/` 敏感模式 0 命中、内链无断链；公开文档 `docs/功能说明.md` 中新增的 MP3 标签段落已去掉本机路径与脚本路径（改为通用说明）。
- **Release**（REST API，未用 `gh`）：
  - Release id `484995318`，tag `v1.2.2`，正文 `_release_1.2.2.md` 回读逐字符一致。
  - 资产 id `891027749`，`MpvSettings.exe`，**800,470 B**，md5 `02b70ae5a109c7c0ea7573892fe8f23c`，sha256 `f393d3db73f852858dfe068d4fd834f340a7139177cce99f9a56b7e0bbdb4ead`。
  - 下载回读 `releases/download/v1.2.2/MpvSettings.exe`：800,470 B，md5 / sha256 与本地 `publish/` 一致。
- 三处 EXE（`publish`、`12.mpv`、`<MPV安装目录>`）同哈希 `02b70ae5…`；生产配置 `cover-art.conf` / `audio-info.conf` / `scripts/MyMPC_ui.lua` / `script-opts/MyMPC.conf` 已是本版；备份 `<项目根>/_bak_exe_1.2.2_fix4_20261216_230450`。
## 11. 补充修复（1.2.2 发版后）：切集冻结导致「切集时沿用当前窗口大小」开关失效

用户反馈：删掉 force-window 后播放器实际总是按「切集时沿用当前窗口大小」开启的行为走，无论设置里这个开关开还是关，都沿用上一集窗口尺寸 → 开关失效，询问兼容办法。

**根因**：第 7 节的切集冻结引入了两处把窗口钉死的副作用，对视频→视频同样生效：
1. `core-idle` 的关闭冻结 observer 在切集瞬间把上一集窗口尺寸写回 `geometry`；
2. `end-file` 切集时开 `force-window=yes`，VO 不再重建，mpv 的 `auto-window-resize` 因 `geometry` 已固定而不重新适配新视频。
结果：即使 `keep_window_size=no`（出厂默认，应为每集按新视频尺寸重开窗），窗口也一直停在上一集尺寸；`keep_window_size=yes` 的 ①d 机制反而看起来「正常」，开关失去区分度。

**修法**（只改 `Assets/MyMPC_ui.lua` 的 `playback-restart` 处理函数）：
- `pending_kind == nil`（同档位切集）分支中：当 `not o.keep_window_size` 且新文件 `track-list` 含真实视频轨（非 image/albumart 封面）时，写 `auto-window-resize=yes` 并清空 `geometry=""`，交回 mpv 按新视频尺寸重新适配窗口（与 mpv 原生「每集重开窗」一致，VO 不拆不闪）。
- `keep_window_size=yes` 时不动（沿用 ①d 记住的用户尺寸）；音频档位（cover/compact）与开关开启态均不走这里，保持第 7 节行为。

**实测（真 mpv，生产配置副本）**：
| 场景 | keep_window_size=no（默认） | keep_window_size=yes |
|---|---|---|
| 720p → 1080p 视频切集 | 新文件 `playback-restart` 单步 1280x720 → 1920x1080 | 保持 1280x720（沿用当前尺寸） |
| 封面 → 无封面 | 1300x700 → 1200x450 单步（不变） | 1300x700 → 1200x450（不变） |
| 无封面 → 封面 | 1200x450 → 1300x700 单步（不变） | — |
| 封面 → 封面 | 1300x700 全程不变 | — |
| 封面 ↔ 视频 | 1300x700 ↔ 1280x720 单步（不变） | 1300x700 ↔ 1280x720（不变） |

**同步**：publish 新 EXE → `12.mpv\\MpvSettings.exe` 与 `<MPV安装目录>\\MpvSettings.exe`（md5 `2ea90c52ae71fc7cfab06603db8a6932`，三处一致）；两份 `portable_config\\scripts\\MyMPC_ui.lua` 同步（md5 `acbce616f5ec572ea7f726633644c564`，与 Assets 及 EXE 内嵌一致）；`MyMPC.conf` 未改（12.mpv 为 keep_window_size=yes，生产为 no，均照常工作）。旧 EXE 与旧 Lua/配置备份在 `<项目根>\\_bak_exe_1.2.2_postfix1_20261216_233259`。未 commit / push / tag / Release（1.2.2 已发版，本修复待下个版本纳入）。

## 12. 强制更新 v1.2.2（2026-12-16 23:39，不升版）

用户确认第 11 节修复后要求「强制更新 1.2.2」：版本号保持 1.2.2 / 1.2.2.0，提交修复、强制移动 tag、替换已有 Release 正文与资产、更新 KB。

- **提交**：`38e27f7`「1.2.2 bugfix：修复切集冻结导致「切集时沿用当前窗口大小」开关失效」，2 文件：`Assets/MyMPC_ui.lua`、`docs/development/MpvSettings_1.2.2_改动记录.md`（第 11 节）。已推 `origin/main`。
- **tag**：annotated `v1.2.2` **强制移动**：对象 `474d648`（指向 `1ddd015`）→ **`805ab3e`**（指向 `38e27f7`），`git push -f origin refs/tags/v1.2.2`；远端 `refs/tags/v1.2.2` = `805ab3eeb158957131bd29046a6757c4947e3608`。
- **发版前验收**：脱敏扫描 0 命中；`dotnet build -c Release` 0 警告 0 错误；`dotnet publish` 产物与 `12.mpv`、`<MPV安装目录>` 三处 EXE 同哈希；临时完整配置副本跑 `MpvSettings.exe --config-dir=<临时目录> --default` 退出码 0（`keep_window_size=no`、`music_size=default`、`cover-art` cond `mympc-ui=="cover"` + `copy-equal`、`[no-art]` cond `mympc-ui=="compact"`，写回 Lua 与 Assets 逐字节一致；`HKCU\Software\BassMax\Enabled` 被置 1 已还原为 0；生产配置未动）。
- **Release**（id `484995318`，REST API）：
  - `PATCH /releases/484995318` 更新正文：在「本次改动」补一条「修复：切集冻结与『切集时沿用当前窗口大小』开关冲突」；本地 `_release_1.2.2.md` 已同步，回读正文与本地逐字符一致（1456 字符）。
  - 删除旧资产 id `891027749`（800,470 B）→ 新资产 id **`891151017`**：`MpvSettings.exe`，**801,494 B**，md5 `2ea90c52ae71fc7cfab06603db8a6932`，sha256 `4fdd20062b99b7db6fea88951c6f454eedbb430405b3d8fb234dd5ca97b3d187`。
  - 下载回读：直连 `releases/download/v1.2.2/MpvSettings.exe` 两次返回 curl 56/52（网络抖动），改用 API 资产端点 `Accept: application/octet-stream` 下载回读，`cmp` 与 `publish/` 逐字节一致、md5/sha256 一致。
- 三处 EXE 同哈希 `2ea90c52…`；两份 `MyMPC_ui.lua` 同哈希 `acbce616f5ec572ea7f726633644c564`；备份 `<项目根>\_bak_exe_1.2.2_postfix1_20261216_233259`。`csproj` 仍 1.2.2 / 1.2.2.0。

## 13. 补充功能（1.2.2 本地落地，2026-12-19，不升版）：改版 OSC 顶栏左侧显示文件名（含后缀）

- **需求**：用户发现底栏 title 走 `${media-title}`，显示的是文件属性里的标题（实测 `<测试片名>` 显示为片名而非文件名），和磁盘文件名不一致；要求在顶栏右侧四按钮左边显示真实文件名（含后缀）。
- **用户判断核对**：「MpvSettings 应该不用改，只改 MPV 配置就行吧?」——一半对。C# 源码（`Models/SettingsDraft.cs` / `WritePlan` / `WritePlanBuilder` / `Views`）确实不用动，本功能不加 GUI 开关、不写新配置键；但 `osc.lua` 是 EXE 内嵌资产，**必须重编 EXE** 替换三处，否则设置程序下次点「应用」会用 EXE 里的旧脚本覆盖生产目录的新脚本（2026-11-24 铁律）。
- **实现**（只改 `Assets/osc.lua`）：
  1. `osc_styles` 新增 `WinCtrlTitle`（白字黑边、`fs16`、跟随 `user_opts.font`），比窗口按钮 `fs20` 小一号。
  2. `window_controls()` 里 `maximize` 之后、`add_wc_bg` 之前加 `wc_filename` 元素：`content` 读 `mp.get_property('filename')`（mpv 的 `filename` 属性天然含后缀、不含路径，正好绕开 `media-title`），换行转空格、`{` 转义，再用现成的 `fit_text_px(n, maxw, 16)` 按 `titlebox_w - 24` 截断，超长出省略号；`tooltipF` 给完整文件名。
  3. 几何：`x = titlebox_left + 12`、`y = button_y`、`an = 4`（左中），只占 `titlebox`（`playresx - 184` 左侧那块），右侧四按钮位置不动；`maxw >= 80` 才显示（极窄窗不画）；`lo.alpha[3] = 0` 让黑边不透明（默认 255 会把描边抹掉，与窗口按钮同口径）。
  4. 显隐完全跟随 `window_controls()` 既有条件（`border=no` 或全屏才画，hover 唤出 OSC 时一起出现），不碰 idle 分支、不碰音乐页热区。
- **实测**：生产配置副本（含 `sws-allow-zimg=no`）跑真 mpv 0.42，`vo=gpu`（`gpu-next` 下 `screenshot window` 会崩，取证用 gpu）、`--geometry=1280x720`、`--pause` 打开上述测试片，抓屏确认：顶栏左侧显示完整文件名（含后缀），右侧四按钮未被挤占，底栏仍是文件属性标题（符合预期，用户就是要两处不一样）。日志 grep `Lua error` / `unknown key` / `[error]`：仅一条既有的 `script-opts/MyMPC.conf:9 unknown key 'music_size'`（与本次改动无关）。
- **`--default` 回归**：临时完整配置副本跑 `MpvSettings.exe --config-dir=<临时目录> --default`，退出码 0；写回的 `scripts\osc.lua` 含 `wc_filename` 且与 `Assets\osc.lua`（LF 口径）逐字节一致，md5 `72c7ca059fbd5a3daac7c7602d2dc19f`；生产配置未动。
- **同步产物**：三处 EXE md5 `a18f6883d53e7995b667b3f9c988d8ac`（803,030 B，含新内嵌资产，`grep -a wc_filename` 命中）；三处 `osc.lua` 写盘 LF 版 md5 `fca2be8d024e2ff4da832df0e4278ada`（`Assets` 仓库版是 CRLF，md5 `b0ed440cf459953fa65df4cdfb9e4969`，`WritePlanBuilder` 内嵌读取时统一转 LF）。旧 EXE / 旧 `osc.lua` 备份 `<项目根>\_bak_oscname_20261219_001749\`。
- **版本/仓库**：`csproj` 仍 1.2.2 / 1.2.2.0，不升版；强制更新发版见第 14 节。

## 14. 强制更新 v1.2.2（2026-12-19 00:25，不升版）

用户确认第 13 节功能（正常文件名 + 超长名两种实测）后要求「强制更新 1.2.2 的仓库，传新的 EXE」：版本号保持 1.2.2 / 1.2.2.0，提交改动、强制移动 tag、替换已有 Release 正文与资产、更新 KB。

- **提交**：`cbb0902`「1.2.2：改版 OSC 顶栏左侧显示当前文件名（含后缀）」，2 文件：`Assets/osc.lua`、`docs/development/MpvSettings_1.2.2_改动记录.md`（第 13 节）。已推 `origin/main`。
- **tag**：annotated `v1.2.2` **强制移动**：对象 `805ab3e`（指向 `38e27f7`）→ **`b237ff8`**（指向 `cbb0902`），`git push -f origin refs/tags/v1.2.2`；远端 `refs/tags/v1.2.2` = `b237ff8adfbc3b2c03da7ba927d1ac6e064daf5a`。
- **发版前验收**：第 13 节两项实测（正常名 + 超长名截断、按钮不遮挡）通过；脱敏扫描 0 命中；三处 EXE 同哈希 `a18f6883…`；临时完整配置副本 `--config-dir --default` 退出码 0、写回 `osc.lua` 与 Assets 逐字节一致（见第 13 节）；无 mpv 残留进程。
- **Release**（id `484995318`，REST API，未用 `gh`）：
  - `PATCH /releases/484995318` 更新正文：在「本次改动」补一条「改版 OSC 顶栏左侧显示当前文件名（含后缀）」；本地 `_release_1.2.2.md` 已同步，回读正文与本地逐字符一致（1560 字符）。
  - 删除旧资产 id `891151017` → 新资产 id **`901959236`**：`MpvSettings.exe`，**803,030 B**，md5 `a18f6883d53e7995b667b3f9c988d8ac`，sha256 `b95baa25f803dba853d8f71cabf33d1401f774d360d655d63d501e7c4ec1f47b`。
  - 下载回读：API 资产端点下载后 `cmp` 与 `publish/` 逐字节一致、md5/sha256 全匹配。
- **KB**：`KB\90-记忆\MEMORY.md` 同步一条强更结论。版本仍 1.2.2 / 1.2.2.0。
