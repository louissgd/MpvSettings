# MpvSettings 1.2.1 改动记录（本机开发版）

> 1.2.1 是「说明精简 + 播放/纯音频窗口语义升级」：单曲循环开关改成四态播放模式，
> 纯音频有封面合并成一张卡，恢复 1.2.0 删掉的两个封面开关，并给音乐卡片增加
> 加宽与大小档位。本轮当日先只做改码、编译、三处 EXE 同步与 `--default` 验证；22:2x 按用户要求补做提交 / tag / Release，见第 10 节。

---

## 0. 起因与边界

- 用户给出一整份「精简说明 / 功能变更」清单，要求界面文案按新口径重写；
- 交付范围：改码 + 编译 + 同步三处 EXE + `--default` 验证，**不 commit / push / tag / Release**；
- 版本号：用户指定 **1.2.1**（不是建议的 1.3.0）；
- 「本播放器支持自动切换 Windows HDR 开关」放在 NVIDIA RTX 视频增强卡，替换删掉的检测值行；
- 1.1.5 临时配置目录 `某 1.1.5 临时配置目录` 只读参考，用完删除。

## 1. 说明精简

| 位置 | 新口径 |
|---|---|
| 同目录播放列表 | 双击视频按文件名相关性加入，只含视频；双击音频自动加入同目录所有音频，只含音频 |
| 使用改版 OSC | 魔改 ModernX 控制条并隐藏标题栏，带窗口置顶按钮，默认开启 |
| 显示更多信息 | 在改版 OSC 空白处显示更多播放文件信息，不够显示时自动隐藏；用改版 OSC 时默认开启 |
| 无封面紧凑音乐页 | 无封面时只显示歌词和列表；无歌词只显示标题和一个假频谱动画 |
| 播放完成后关闭播放器 | 默认打开，只在顺序播放时生效 |
| HDR 模式 | 直通显示器 / HDR 转 SDR（SDR 屏默认且不可更改）/ SDR→HDR 原生逆映射（HDR 屏增强模式，兼容直通，与 RTX Video HDR 互斥） |
| RTX VSR / RTX VIDEO HDR | N 卡专属；前者需 NVIDIA App 开启，后者还需 Windows HDR 开；都默认开，互斥关系不变 |
| BassMax 音效开关 | 补托盘说明：左键单击显示主界面，右键单击快速切换开关 |
| 删除的条目 | 超分辨率当前状态、RTX Video HDR 当前状态、NVIDIA App/Windows 检测值、运行前提、吸附屏幕边缘说明、BassMax 参数状态、BassMax 生效时机 |

## 2. 四态播放模式

`单曲循环` 布尔开关 → `播放模式` 四态下拉，默认单曲循环。与 `Assets/osc.lua` 的循环按钮同一套语义：

| 索引 | 模式 | `loop-file` | `loop-playlist` | `shuffle` |
|---|---|---|---|---|
| 0 | 单曲循环（默认） | inf | no | no |
| 1 | 列表循环 | no | inf | no |
| 2 | 随机播放 | no | inf | yes |
| 3 | 顺序播放 | no | no | no |

- `idle` **不随循环模式变**，仍只按「播完关闭」开关写 `once` / `yes`。
  实测：单曲 / 列表 / 随机三态下 0.5s 短片跑满 8s 未退出（码 124），循环不结束 → mpv 不进入 idle → `idle=once` 自动忽略；顺序播放 0.67s 正常退出（码 0）。
- OSC 顺序按钮读 `script-opts/osc.conf: close_after_play`，不再把用户关掉的开关硬改回 `once`。
- **加宽时封面不跟着右移**（20:32 实测修复）：`video-pan-x` 的单位是「视频显示宽度」的比例而非像素，窗口从 1300→1500 / 2200→2560 加宽后封面中心随窗口右移 ΔW/2，把右侧固定在 `music_rx`（780 / 1320）的歌词压住。`art_pan()` 用 `music_rx/0.60` 反推未加宽基准宽，按 `-extra/(2*cover_w)` 把 pan 多让出的半幅补回去，封面绝对位置与未加宽时一致。
- 老配置只有 `loop-file`：反推时 `inf`→单曲，`shuffle=yes`+`loop-playlist=inf`→随机，`loop-playlist=inf`→列表，其余→顺序。

## 3. 纯音频卡片合并与窗口尺寸

- 两张卡（`纯音频封面` / `无封面音频`）合成一张 `纯音频`；
  删除「默认显示封面」与两处「配置接入状态」。
- `有封面` 二选一：`使用简约音乐卡片（默认）` / `只显示封面`，写 `script-opts/MyMPC.conf: cover_mode=card|cover`。
- 恢复 1.2.0 删除的 `CoverOriginal` / `CoverMax`，只在「只显示封面」下生效：
  `cover-art.conf` 重写回 `autofit-larger=<上限>x<上限>`（400–1600，按 100 取整；越界拦截）。
  该模式不写 `geometry`——两者共存时 geometry 恒胜出。
- 音乐卡片尺寸：

| 档位 | 基础 | 加宽后 |
|---|---|---|
| 默认 | 1300×700 | 1500×700（+200，兼容 1600×900） |
| 大 | 2200×1200 | 2560×1200（+360，封面约 1100×1100） |

- 加宽只向右扩：C# 写 `music_rx = 未加宽基准宽 × 0.60`，Lua 把右侧内容起点固定在该像素，
  封面与左侧区域不动。
- `大` 档由 `Services/DisplayInfo.cs` 用 `EnumDisplayMonitors` + `GetMonitorInfo` 检测主屏物理像素，
  低于 2560×1440 时下拉置灰、草稿强制回退默认档（不写盘）。
- Lua 侧：`music_should()` 在 cover 模式直接返回 false，`decide()` 不叠信息窗，
  `size_guard()` 不把封面窗当视频窗清 geometry；`art_zoom()` 按 `music_h` 反算，
  大档封面约 1100 高；`keep_window_size` 的特征尺寸过滤改用 `music_w/music_h`。
- 无封面紧凑窗**沿用 1.2.0 原版**（时间码 / 曲目 / 进度条 / 右上柱形装饰）；用户给的「无歌词只显示标题和一个假频谱动画」只是设置页的文字说明，描述突出内容，不是界面改动，故不改代码。

## 4. 文件清单

| 文件 | 改动 |
|---|---|
| `Models/SettingsDraft.cs` | 新增 `LoopModeIndex` / `CoverModeIndex` / `WidenMusicPanel` / `MusicSizeIndex` / `MusicSizeInteractive`，恢复 `CoverOriginal` / `CoverMax`；反推、默认值、`DeriveLoopMode` / `SnapCover` |
| `Models/WritePlan.cs` | `ManagedProps` 用 `LoopModeIndex` 替掉 `LoopFile`，登记 5 个新属性 |
| `Services/WritePlanBuilder.cs` | 三键循环写盘、idle 语义、封面整文件二选一、`MusicSizeFor()`、MyMPC.conf 新键、OSC `close_after_play` |
| `Services/DisplayInfo.cs` | 新增：主屏物理分辨率检测，供「大」档置灰 |
| `Views/PlaybackView.xaml` | 播放模式下拉、说明精简、纯音频合并卡、尺寸选项 |
| `Views/VideoView.xaml` | HDR/RTX 说明精简，删 4 个状态条目，加 Windows HDR 自动切换说明，吸附说明删除 |
| `Views/AudioView.xaml` | 托盘说明，删 2 个状态条目 |
| `Assets/osc.lua` | `close_after_play` 选项 + 顺序按钮按它决定 idle |
| `Assets/MyMPC_ui.lua` | 新选项、cover 模式、尺寸/加宽/RX/zoom（无封面界面未动） |
| `MpvSettings.csproj` | 版本 1.2.0 → 1.2.1 |
| `README.md` / `docs/功能说明.md` | 功能表与配置键说明同步 |
| `MyMPC_x64.iss` | 组件描述「MPV 简单设置 1.2.1」（GBK 字节替换，未整文件转码） |

## 5. 验证

- `dotnet build -c Release`：0 警告 / 0 错误。
- 用本机 mpv 以 `--no-config --vo=null --ao=null --frames=1` 分别加载两份 Lua：无语法错误。
- `dotnet publish` EXE：778,966 B / md5 `2f2f8eca71bbcedfa314fb4c7b7663f9` / `ProductVersion=1.2.1+7fa398387bb1a2d0bb615fb170a651d34550ead2`。
- 三处 EXE md5 一致：`publish/`、`12.mpv/`、`MediaPlayer/mpv/`；旧 EXE 备份 `_exe_backup_20261214-201506`（旧 md5 `193da0b596082ca1c976f5a5d71c1978`）；本轮实测后又按 idle 结论回退重发一次，三处 EXE 均已更新为最终 md5。
- `--default`：临时配置目录退出码 0，`mpv.conf` 写 `loop-file=inf` / `loop-playlist=no` / `shuffle=no` / `idle=once`（默认单曲 + 播完关闭开；`once` 在单曲循环下被 mpv 忽略），`MyMPC.conf` 17 行含 `cover_mode=card` / `music_w=1300` / `music_h=700` / `music_rx=780` / `music_widen=no`，`osc.conf` 含 `close_after_play=yes`；生产 `mpv.conf` md5 `97b94c19…` 未变。临时目录已删除；用户指定的 1.1.5 参考目录 `某 1.1.5 临时配置目录` 经用户确认后已移入回收站。

## 6. 未做（按用户边界）

- 不 commit / push / tag / Release（22:2x 已按用户要求补做，见第 10 节）。
- 不改生产 `portable_config`；`--default` 只在临时配置目录跑。
- 本机真实播放（音乐页 / 大档位 / HDR）留给用户实测。

## 7. 20:32 加宽封面补偿补发

- `Assets/MyMPC_ui.lua` 新增 `artwork_width()` / `art_pan()`，`art_position()` 改用 `art_pan()`；mpv `--no-config --vo=null --frames=1` 加载无语法错误。
- 生产配置 `MediaPlayer/mpv/portable_config/scripts/MyMPC_ui.lua` 已同步为同版（md5 `44bfdb3ac9198edaebb91bfb7991bda6`，1921 行 CRLF，与源码及 `--default` 输出一致）；diff 确认除本轮的尺寸 / cover 模式 / art_pan 改动外无手工改动被覆盖。`12.mpv/portable_config` 仍是 1.2.0 结构，未动。
- 三处 EXE 重发 md5 `2f2f8eca71bbcedfa314fb4c7b7663f9`（778,966 B）；`--default` 退出码 0，写回脚本内容一致（换行 LF vs CRLF 导致 md5 不同，属项目既有行为），生产 `mpv.conf` md5 `97b94c19…` 未变。
- 20:44 按用户更正回退（EXE 最终 md5 `bcf2e5c833c54e06633d567777be8e55`，脚本 `44bfdb3a…`）：删掉 `redraw()` 里的假频谱分支与配套的前置 `lyric` 声明，无封面无歌词恢复 1.2.0 的紧凑信息窗；XAML 文案按用户原话保留，尺寸 / cover 模式 / `art_pan()` 补偿不动。
- 20:51~21:04 循环模式按钮（顺序图标按用户指定用 E8FD 列表）由两个汉字（单曲/循环/随机/顺序）换成 **Segoe Fluent Icons 单字符图标**：单曲 `U+E8ED`（↻ 带1）、列表循环 `U+E8EE`（双箭头环）、随机 `U+E8B1`（交叉箭头）、顺序 `U+E8FD`（列表）。系统字体现成、与置顶图钉同一套；`osc.lua` 新增 `LoopIcon` 样式（Arial 18 → Segoe 22）与 `loop_mode_icons` 字节表（Lua 5.2 无 utf8.char，用 `\238\163\173` 这类 UTF-8 十进制转义）。tooltip 仍显示四态中文说明。EXE 最终 md5 `2f2f8eca71bbcedfa314fb4c7b7663f9`，生产 `scripts/osc.lua` 已同步（源码 md5 `a414267a…`）。

## 8. 21:06~21:40 OSC 循环按钮点不动（有封面 + 播放列表）

- **现象**：只有「有封面 + 播放列表 tab」（默认 1300×700 与大 2200×1200）点循环图标没反应；点上去实际会跳到某首歌，落在尾部空行则完全无动作。有封面 + 歌词 tab、无封面、视频都正常。
- **根因**：`MyMPC_ui.lua` 的列表覆盖层把「可交互矩形」`art_rect` 一路设到 `y0 + 6×row_h`（窗口 83% 高），并在 `art_sec_update()` 里每 0.15s 重新 `enable_key_bindings` 把自己压到活动段栈顶。这块热区正好盖住 OSC 标题行的循环/列表按钮（`refY-136`），`mbtn_left` 先被 `mympc-artlist` 段吃掉；`art_click()` 命中列表行就跳歌，命中 `ART_TAIL` 空行则什么都不做。歌词 tab 只把 `rect` 限在两个胶囊按钮上（`y0..y0+btn_h`），无封面只 2 行，所以都不越界。
- **修法**：不猜坐标，让 OSC 自己发布。
  - `Assets/osc.lua`：`layouts()` 末尾把标题行上沿换算成 osd 像素写 `user-data/osc-title-top`（`(refY-136-13)*oh/playresy - 6`，留 6px 给 tooltip）。
  - `Assets/MyMPC_ui.lua`：`art_redraw()` 写 `art_rect` 前读该值，`rect.y1 = math.min(rect.y1, osc_top)`。列表绘制与滚轮范围不变，只裁热区下沿。
- **验证**（真实文件 `真实带封面的 ALAC 音频`，强制列表 tab，`process_event` 走完整 down/up）：
  - 1300×700：裁前 `art_rect` 到 y=578，裁后 549；点击前 `idx=1 / loop-file=inf` → 点击后 `idx=2 / loop-file=no / loop-playlist=inf`。
  - 1500×700 加宽、2200×1200 大、2560×1200 大+加宽：四种尺寸均同样从单曲切到列表循环，`osc-title-top` 分别为 549 / 945。
- **同步**：`Assets/osc.lua` md5 `9e327805411d8d0c9b22970eaa02267c`、`Assets/MyMPC_ui.lua` md5 `f42c455b2c2154980a7ad8bf31e14470`，两处生产 `portable_config/scripts/` 同哈希。
- **产物**：`dotnet build -c Release` 0 警告 0 错误；`dotnet publish` EXE 778,966 B / md5 `15b4d6b39f425c0021401d8aaf60c6ea`，三处 EXE 已同步。`--default` 临时目录退出码 0，写出的 `scripts/osc.lua` / `MyMPC_ui.lua` 各含 1 处 `osc-title-top`；用写盘后的配置再跑一次点击验证仍 `idx 1→2`。

## 9. 21:52~22:15 mpv 第 8 补丁：随机播放从「洗一次牌」改成「每首重新随机」

- **现象**（用户实测）：OSC 切到「随机播放」后，一轮之内跟列表循环没区别，只有播完一整轮、列表被重排时才看得出是随机的。
- **根因**（mpv `55de5f162`）：`--shuffle` 是「洗一次牌 → 按这条固定序列走完一轮 → 绕回开头时再洗」。
  - `loadfile.c:1182` `prepare_playlist()`：`if (opts->shuffle) playlist_shuffle(pl);`（加载时洗一次）；
  - `common/playlist.c:179` `playlist_shuffle()`：Fisher–Yates，`mp_rand_seed(0)`（0 = 真随机字节，不是固定种子）；
  - `loadfile.c:2251` `mp_next_file()`：首行 `playlist_get_next(pl, +1)`，前进纯线性，与 shuffle 无关；
  - `loadfile.c:2254-2261`：只有 `next == NULL` 且 `loop_times != 1` 时才 `playlist_shuffle()` 并取 `entries[0]`。
  - 附带毛病：绕回时当前项也被一起洗，若刚播完那首落到 0 号位就会立刻重播（1/N）。
- **做法**：新增第 8 个源码补丁 `packages/shuffle-next.patch`（`player/loadfile.c` +84/−1）：
  - `mp_shuffle_pick_next()`：每次前进现掷骰子，排除当前项、排除 `init_failed`（`force` 放行）、跳过 `current_was_replaced`（m3u/目录展开的子列表要先重播），32 次不成退回线性；
  - `shuf_history[64]` 只存 entry id 不存指针（entry 删了查不到自动跳过，不悬垂），前进时 push、`direction < 0` 时 pop → **「上一首」回到上一次实际播放的那首**；
  - 生效条件 `direction > 0 && shuffle && loop_times < 0`，只在 `loop-playlist=inf/force` 下接管；有限次 `loop-playlist=N` 仍走上游（随机跳不绕回，轮次计数会死循环）；
  - **不打乱数组**：`playlist-pos` 只跳号，音乐页列表顺序不变（否则行会乱跳、`art_hit` 点击目标漂移）。
- **为什么不放 Lua**：无竞态的 Lua 方案只有 `playlist-move` 把下一首挪到当前位置后面，但音乐页直接读 `playlist` 画行，顺序每首变一次。
- **验证**（8 个 0.4s wav，`--ao=null`）：
  - 旧 exe：`05 07 06 03 01 02 04 08` / `07 01 08 02 04 05 03 06` … 每 8 个一轮，轮间重排；
  - 新 exe：1794 次采样，01–08 频次 209~244（期望 224），**相邻重复 0 次**；
  - 单文件 + inf 正常循环；2 首严格交替；8 首 + `loop-playlist=no` 正好 8 首后退出码 0；顺序模式 `01…08` 不变；
  - 历史：播 `06 07 04 06 01` → prev → `06` → prev → `04`，与播放历史一致。
- **产物**：`build.sh` 2m02s，EXE **99,826,717 B / md5 `98b12b6a19094221bce832eaf374fcf9`**（产物在嵌套层 `build64/mpv-x86_64-v3-20261214-git-55de5f1627/mpv-x86_64-v3-20261214/mpv.exe`，外层同名文件是 22:00 的旧件）。旧版 `09738bab…` 备份在 构建目录 `_bak_mpv_old_20261214\`。
- **同步**：`12.mpv\mpv.exe` 与 `MyMPC\MediaPlayer\mpv\mpv.exe` 均 `98b12b6a…`；生产配置冒烟测试无报错（`mpv v0.42.0-275-g55de5f162`，built 22:05:46）。
- **固化**：`apply-mpv-patches.sh` 第 8 条（判据 `grep -q "MyMPC shuffle-next"`）、`build.sh` §3.6 加守门（缺失即 `exit 1`）、`REBUILD-GUIDE.md` 新增 §4.8 / §13.4 并把参数改成「必打 3 + 条件 2」。
- **未改**：OSC 随机图标的 tooltip 仍是「随机播放：随机顺序循环，不关闭播放器」，语义仍然成立，没有为一行文案重发 MpvSettings.exe。

## 10. 22:20~22:30 提交 / tag / Release（按用户要求补做）

- **提交**：`c7bfb11` 1.2.1：播放模式四态下拉、纯音频卡片合并与窗口档位、说明精简（13 个文件，+347/−111；新增 `Services/DisplayInfo.cs`、`docs/development/MpvSettings_1.2.1_改动记录.md`）。
- **tag**：`v1.2.1`（附注 tag，msg `1.2.1`），与 `main` 一起推送；远端 `refs/tags/v1.2.1` = `b62d4bbe…`。
- **Release**：https://github.com/louissgd/MpvSettings/releases/tag/v1.2.1 ，正文取自 `_release_1.2.1.md`，资产只有 `MpvSettings.exe`（778,966 B / md5 `15b4d6b39f425c0021401d8aaf60c6ea`）。下载回读校验：字节数与 md5 均与本地 `publish/` 产物一致。
- **检查清单**（`docs/发布说明.md`）：
  1. `csproj` 1.2.1 / `v1.2.1` / 本记录三处一致 ✓
  2. `dotnet build -c Release` 0 错误（21:40 那次，之后只有文档改动，源码 mtime 均早于 EXE）✓
  3. 三处 EXE 同哈希 `15b4d6b3…`（`publish/`、`12.mpv`、`MediaPlayer/mpv`）✓
  4. `--default` 临时目录退出码 0，写出的脚本含 `osc-title-top` 修复 ✓
  5. 用户文档（`docs/功能说明.md` / `README.md`）已随本次提交同步 ✓
  6. 本记录已脱敏（无本机绝对路径、无测试片名）✓
  7. Release 正文的整包网盘链接未动，附件只有单 EXE ✓
- **本次没随 Release 的**：随机播放的内核补丁（`shuffle-next.patch`，见第 9 节）在 `mpv.exe` 里，不在本仓库资产内，随下一次 MyMPC 整包发布；本机两处播放器目录已换新内核（`98b12b6a…`）。
- **回滚**：`git revert c7bfb11`；Release 与 tag 在网页端删除即可，资产无其他依赖。

## 11. 封面左边界钉死 64px（BUG 修复，不升版）

**现象**：默认档 1300×700 音乐卡片，用户用鼠标把窗口拉宽后，封面继续往右跑，压住右侧歌词/列表（用户截图）。
第 2 节 20:32 那次补偿只覆盖了设置页的「加宽」开关（`music_w` 1300→1500 / 2200→2560），**没覆盖手拖窗口**。

**根因**（`video/out/aspect.c:90` `src_dst_split_scaling`）：

```c
*dst_start = (dst_size - scaled_src_size) * align + pan * scaled_src_size;
```

封面中心 = `W/2 + pan * scaled_w`，`scaled_w` 是**缩放后的封面宽**（本机 602px），
所以 pan 的单位是「缩放后封面宽」而不是像素 —— 窗口一变宽，同一个 pan 就让封面跟着右移 ΔW/2。
1.2.1 的 `art_pan()` 用 `extra = max(0, music_w - base_w)` 推补偿量，手拖窗口时 `music_w` 不变 → `extra` 恒 0 → 补偿恒 0。

**本机实测**（1500×1500 内嵌封面；`osd-dimensions` 的 `ml`/`mr` 就是视频 dst 到窗口边的距离，不用截图）：

| 窗口 | 改前 ml | 改前中心 | 改后 ml | 改后中心 | 改后 pan |
|---|---|---|---|---|---|
| 1300×700 | 96 | 397 | 64 | 365 | -0.4734 |
| 1900×700 | 396 | 697 | 64 | 365 | -0.9718 |
| 2560×700 | 726 | 1027 | 64 | 365 | -1.5199 |
| 900×700 | — | — | 64 | 365 | -0.1412 |
| 2200×1200（大） | 88 | 638 | 64 | 614 | -0.4418 |
| 2560×1200（大+加宽） | 88 | 638 | 64 | 614 | -0.6055 |
| 1300×900（手拖高度） | — | — | 142（右边缘 967 ≤ 975-8） | 554 | -0.1158 |
| 3840×2160 全屏 | 211 | 1139 | 211 | 1139 | -0.42（不钉） |

**改法**（只动 `Assets/MyMPC_ui.lua`，+86/−13）：

| 函数 | 作用 |
|---|---|
| `ART_LEFT = 64` | 封面左边界目标像素（用户指定，原 96 偏宽），与窗口宽度无关 |
| `art_anchor_cx()` | 封面中心目标 = `ART_LEFT + 设计封面宽/2` |
| `scaled_cover_w(W,H)` | 按 keepaspect 的 fit 实时算封面实际宽 `dw * min(W/dw, H/dh) * 2^zoom`（手拖高度时封面会变大，用设计值会算错） |
| `art_pan(W,H)` | `pan = (anchor_cx - W/2) / 实际封面宽`；全屏返回比例 `ART_PAN`；末尾越界夹取 |
| `art_pin(W,H)` | 只在变化 >1e-4 时写 `video-pan-x`，避免 0.15s 定时器反复刷 VO |
| `art_redraw()` | 算完 W/H 后调 `art_pin(W,H)` —— 手拖窗口不触发 `art_decide`，必须在重画里兜底 |
| `art_position()` | 开=调 `art_pin()`；关=写 pan 0 并清 `art_pan_applied` |
| `art_rx(W)` | 右侧内容起点算式抽成函数，`art_redraw` 与越界夹取共用 |

越界夹取（1300×900 实测封面被撑到 825、压住文字）：`max_left = art_rx(w) - cover_w - 8`，
夹在 `[4, max_left]`；两约束互斥（封面比左栏还宽）时不夹取，宁可保持原比例。
`ART_PAN = -0.42` 现在只做全屏/拿不到尺寸时的兜底，窗口态一律按 `ART_LEFT` 重算。

**产物**：`dotnet build` 0 警告 0 错误；`dotnet publish` **781,526 B / md5 `9a3c287f854d5758e81615be0b6d825c` / sha256 `cd2724cc…` / `ProductVersion=1.2.1+edf9f86`**；
三处 EXE 同哈希（发布目录 / `12.mpv` / `<MPV安装目录>`），旧 EXE（`15b4d6b3…`）备份 `<备份目录>`；
`Assets/MyMPC_ui.lua` = 生产 = `12.mpv` = `087910dcbf1d3b8ef15fe4d6fc185cf1`；`grep -a "ART_LEFT = 64" MpvSettings.exe` = 1。
`--default` 用完整配置副本跑，退出码 0，写回脚本同哈希（空目录会因缺 `script-opts/hdr-autoswitch.conf` 的 BOM 保护被拒）；
副作用 `HKCU\Software\BassMax\Enabled` 0→1 已手工还原为 0。

**发版**：按用户要求「BUG 修复不升版」——版本保持 **1.2.1**，回退掉了途中一度升到 1.2.2 的版本号与 v1.2.2 Release，
改为**替换 v1.2.1 Release 的资产**。commit `edf9f86`（Assets + `docs/功能说明.md`）。

**未做**：全屏音乐卡片布局仍是老样子（封面按 `ART_PAN` 比例摆位，不做像素钉位）。

## 12. 「音乐卡片锁窗口比例」联动：试过、实测无效、已整体删除（同 1.2.1）

曾新增 `script-opts/MyMPC.conf: music_lock_aspect`（默认 `yes`）+ 播放页一行「使用简约音乐卡片时锁住窗口比例」，
意图是切到卡片模式时把画面页「拖动边框时锁住窗口比例」（mpv `keepaspect-window`）一起打开并置灰接管。

**放弃原因（关键结论，别再试）**：在 `MyMPC_ui.lua` 里运行时 `set_property_bool("keepaspect-window", ...)`
在 mpv 0.42 + Windows 150% DPI 下会让窗口自己一路变大，切回 `no` 也停不住：

| 时刻 | osd | 备注 |
|---|---|---|
| 0~3s | 2200×1200 | 稳定 |
| 3.3s | 2505×1366 | 第一次 set 之后 |
| 4.8s | 2690×1467 | |
| 8.3s | 2987×1629 | |
| 9.8s | 3268×1782 | |
| 11.8s | 3352×1828 | 回落再涨，循环自持 |

直接用探针 `set` 更狠——窗口跳到 **3840×2160**（整屏）再回落。
同一份值写在 `mpv.conf`（启动时读）则 14s 稳定在 2200×1200、pan 不变 → **只能落配置键，运行时切换不可用**。

**且「切到无封面会不会自动关」= 不会**：`keepaspect-window` 是 mpv 全局选项，
`video/out/w32_common.c:1292 handle_sizing` 只按「当前窗口比例」锁 `WM_SIZING`，不随文件变。
对真实窗口发 `WM_SIZING / WMSZ_RIGHT`（右拉 400px）实测：

| 场景 | 拖前 | mpv 回 | 高度变化 | 结论 |
|---|---|---|---|---|
| 真实视频 16:9 | 2489×1400 (1.778) | 2889×1625 | +225 | 锁 = 视频比例 |
| 音乐卡·有封面 | 1467×800 (1.834) | 1867×1018 | +218 | 锁 = 卡片比例 |
| 音乐卡·无封面 | 800×300 (2.667) | 1200×450 | +150 | 仍锁，比例换成无封面页 8:3 |

**处理**：`MusicLockAspect` / `KeepAspectLinkedByCard` / `KeepWindowAspectEditable`、`CoverModeIndex` setter 联动、
`LoadFrom` 读键与末尾收尾、`SetVideoDefaults` 同步、播放页整行、`WritePlan` 登记、写盘键与 `uiChanged`、
`docs/功能说明.md` 对应行 —— **全部回退**；三个 C#/XAML 文件相对上一提交净变化 0 行。
生产 `script-opts/MyMPC.conf` 的残留 `music_lock_aspect` 已删（否则每次启动一条 unknown key 警告）。
两处 `mpv.conf` 保持 `keepaspect-window=no`。

## 13. 改为「动态读封面实际宽度 → 右侧内容让位 / 放不下全隐」

真正要的只有两件事：**封面左边界钉 64px**、**右侧内容左边界锁在封面右边缘外**。与窗口比例无关。

**判据一律取 mpv 渲染结果**，不自己推：`osd-dimensions` 的 `ml` / `mr` 就是左右黑边，
封面左边界 = `ml`、右边界 = `W - mr`、宽度 = `W - ml - mr`（含 keepaspect 补边、pan、zoom、par、crop）。
实测默认档 1300×700 + 内嵌封面：`ml=64 mr=634` → 封面 602 宽、右边界 666，与 `dw×min(W/dw,H/dh)×2^zoom` 一致；
自己推只要漏一项（par / crop / zoom 取错档）就差几像素 → 就是「轻微重叠」的来源。

| 函数 | 作用 |
|---|---|
| `cover_visible(W)` | 读 `osd-dimensions` 得封面可见宽 / 右边界 |
| `art_rx(W, cover_w, cover_right)` | 右侧内容起点：推算值与实测右边界**取大** + `ART_GAP` |
| `hide_right` | 放不下时整块不画右侧内容 |

间距 `ART_GAP` 由 8 → 16；列表 hover / 当前行左边界改成 `max(RX - 0.008W, ART_LEFT + cover_w + 4)`，
不再吃进封面。整隐时 `aov.data=""`、`art_hit={}`、`art_btn={}`、`mouse_area` 归零（不抢 OSC 滚轮），只留封面；
胶囊按钮宽度夹到 `W*0.97 - bx` 并截断文字；`RW` 下限 24 防负数。

## 14. 右侧间距改成恒定 64px（用户实测「初始空隙很大、随便拉一下就归 0」）

**根因：起点有两套口径。** 旧逻辑先取 `min(0.75W, music_rx)`，再与「封面右 + GAP」取大：

- 1300×700：`music_rx=780`、封面右 666 → 间隙 **114**（初始「空隙很大」）
- 窗口一拉高，封面变宽，`music_rx` 不再是较大者 → 起点切到「封面右 + 16」→ 视觉上「归 0」

**改法：单一口径。** 有封面时 `RX ≡ cover_right + ART_GAP`，`ART_GAP` 16 → **64**；
`music_rx` 只留作无封面兜底（配置键仍由 EXE 写，不再参与有封面布局）。封面左边界仍 `ART_LEFT = 64`。
隐藏规则：`cover_right + 64 ≥ W`（放不下 64px 空隙）或右侧可用宽度 `< 180px` → 右侧整体隐藏。

实测（`ml` 恒 64，`gap = RX − cover_right`）：

| 窗口 | 封面右 | RX | RW | gap | 右侧 |
|---|---|---|---|---|---|
| 1300×700 | 666 | 730 | 531 | 64 | 显示 |
| 1300×900 | 838 | 902 | 359 | 64 | 显示 |
| 1500×700（加宽） | 666 | 730 | 725 | 64 | 显示 |
| 2200×1200（大档） | 1096 | 1160 | 974 | 64 | 显示 |
| 1300×1200 | 1096 | 1160 | 101 | 64 | **全隐** |
| 760×700 | 666 | 730 | 24 | 64 | **全隐** |
| 640×1200 | 614 | 678 | 24 | 64 | **全隐** |

真实拖动（`MoveWindow` 1400×900 → 1800×1100 → 1200×800 → 2200×1300 → 1500×900 物理像素）
全程 `gap=64 / ml=64`，无跳变；截图逐档确认间隙一致、全隐档没有残条。

**产物**：`dotnet build -c Release` 0 警告 0 错误；`publish` **786,646 B / md5 `09412a8643f1ee1b00a84a9c8372b44e`**，
三处一致（发布目录 / 开发包 / `<MPV安装目录>`）；`Assets/MyMPC_ui.lua` md5 **`e96e12d4dace02cb4400f3a7aed75ce5`**，三处一致。
`--default` 用完整配置副本跑，退出码 0：内嵌脚本含 `ART_GAP  = 64`、`keepaspect-window=no`、无 `music_lock_aspect`；
副作用 `HKCU\Software\BassMax\Enabled` 0→1 已手工还原为 0。生产配置实跑 12s：`ml=64` 稳定、无 Lua 报错。

## 15. 2026-12-15 00:51~00:56 强制更新 v1.2.1（用户：终于修好了，强制更新 1.2.1 + 同步仓库 + 发 EXE + 更新 KB）

### 15.1 提交与 tag

- commit **`70d7023`**「1.2.1 bugfix：封面页右侧内容动态读封面宽度，间距恒 64px，放不下整块隐藏」，4 文件：
  `Assets/MyMPC_ui.lua`、`Models/SettingsDraft.cs`（仅一条注释）、`docs/功能说明.md`、`docs/development/MpvSettings_1.2.1_改动记录.md`（第 12~14 节）。
- annotated tag `v1.2.1` **强制移动**：`c865634`（指向 `4f66b4f`）→ **`b857fc3`**（指向 `70d7023`），`git push -f refs/tags/v1.2.1`。
  远端 `refs/tags/v1.2.1` = `b857fc3fcdb2ae04c0432aad91f0022e384c7336`。

### 15.2 Release 资产强制替换（id `481761649`）

| 项 | 旧 | 新 |
|---|---|---|
| 资产 | id `880376986`（781,526 B / sha256 `cd2724cc…`） | id **`880707242`** |
| 大小 / md5 / sha256 | — | **786,646 B / `09412a8643f1ee1b00a84a9c8372b44e` / `bfc149ee6304dda8a598d7e208895367257c9cad17ca382f9af2ba3b8b064560`** |

- 流程：`PATCH /releases/481761649` 改正文 → `DELETE /releases/assets/880376986` → `POST uploads.github.com/.../assets?name=MpvSettings.exe`（201）。
- 正文「本次改动」最后一条重写为「封面左 64px / 右侧起点 = 封面右 + 64px / 放不下整块隐藏」，
  并注明删掉了试做的「卡片模式锁窗口比例」；本地 `_release_1.2.1.md` 已按远端正文整体同步。
- **下载回读校验**：`releases/download/v1.2.1/MpvSettings.exe` 786,646 B、sha256 `bfc149ee…`，与本地 `publish/` 逐字节一致。
- 三处 EXE / Lua 仍同哈希（`publish`、`12.mpv`、`<MPV安装目录>`；Lua `e96e12d4…`）。
- 未升版：`csproj` 仍 1.2.1 / 1.2.1.0。
