# MpvSettings 1.2.3 改动记录（脱敏版）

> 1.2.3 围绕「保留播放进度」开关做完整：播放列表切集（OSC 上/下一集、播放列表窗口点选、音乐页列表点选、默认切集快捷键）前保存当前播放进度；
> 关闭开关时同时写读取侧 `resume-playback=no`，做到不存也不读；新增「清理已存进度」按钮。
> 另含两项界面功能：音频页声道输出支持 5.1 / 7.1 并新增「独占输出（原始多声道）」开关、播放页新增「窗口置顶」开关。

---

## 0. 起因与边界

- 用户反馈：mpv 只有点关闭才保留播放进度，在播放列表里上下切集不保留。要求先查源码确认，再在脚本层实现「切集保留进度」，对应设置页「保留播放进度」开关。
- 查实 mpv 源码（mpv `v0.42.0-275-g55de5f162`）后按用户要求只改脚本层，不动 mpv 源码。
- 交付：`Assets` 三个 Lua 脚本 + 重编 EXE。

## 1. mpv 源码事实（为什么原行为不保存）

全树只有 4 处调用 `mp_write_watch_later_conf()`：`cmd_quit()`（退出）、`cmd_loadfile()`（`loadfile ... replace`）、`cmd_stop()`、手动 `write-watch-later-config` 命令。切集路径 `cmd_playlist_next_prev()`、`cmd_playlist_play_index()` 与 EOF 自动下一集均**不写**。`DOCS/man/options.rst` 原文即写明下一集不保存。

另：`player/loadfile.c` 在 `mp_load_playback_resume()` 成功后立刻 `mp_delete_watch_later_conf()`，即「已恢复进度的条目在打开瞬间就被删」，之后切走/崩溃不会再补写。因此切集若不主动写入，已恢复的进度会彻底丢失，而非停在旧值。

实测（真 mpv，独立 `--watch-later-dir`，多集视频 `<测试片名>`）：第 1 集播 100s → `playlist-next` → 第 2 集播 50s → `playlist-next` → 第 3 集播 10s → `quit`，最终只有第 3 集条目 `start=10.469`；换 `playlist-play-index` 结果相同；`loadfile replace` 会写上一集；预置条目恢复后切走，原条目已不存在。

## 2. 实现（只改 `Assets/` 三个脚本）

统一 helper（各文件内本地函数，不注册新配置键）：

```lua
local function save_watch_later_before_switch()
    if mp.get_property_native("options/save-position-on-quit") then
        mp.commandv("write-watch-later-config")
    end
end
```

- `Assets/osc.lua`（CRLF）：`pl_prev` / `pl_next` 按钮的 `playlist-prev 'weak'` / `playlist-next 'weak'` 调用前各插一句；helper 定义在 `local loop = ...` 之后。
- `Assets/MyMPC_playlist.lua`（LF）：`local utils = require("mp.utils")` 之后定义 helper；列表点选 submit 的 `playlist-play-index` 前插入。
- `Assets/MyMPC_ui.lua`（LF）：`art_click` 前定义 helper；音乐页列表行点击的 `playlist-play-index` 前插入。
- **未加**到「播完自动下一集」/ EOF 路径：避免把片尾位置存成进度。
- 开关关闭时（`options/save-position-on-quit` 为假）不做任何额外操作，与原来一致。

## 3. 验证

- **自动实测（生产 mpv + 生产脚本 + 临时 `--watch-later-dir`）**：
  - 开关开：第 1 集 seek 100s → 真实播放列表窗口 → `↓` `Enter` 切到第 2 集：未退出时目录即出现第 1 集 `start=102.060`；`quit` 后补上第 2 集 `start=2.419`。
  - 开关关：同样操作，切集后与退出后目录均为空。
  - 日志无 Lua error（仅既有 `MyMPC.conf:9 unknown key 'music_size'` 告警，与本次无关）。
- **用户实测**：确认测试通过（生产 `watch_later` 目录出现切集保存的新进度条目）。
- 未做项：OSC 按钮与音乐页列表的点击级自动验证（窗口坐标自动化未成功）；补丁与已验证路径同型，由用户实机点击确认。

## 4. `--default` 写盘验证

- 生产 `portable_config` 副本 → 临时目录，`publish\MpvSettings.exe --config-dir=<临时配置目录> --default` 退出码 0。
- 写出 4 个文件：`scripts\osc.lua`（整文件重写）、`cover-art.conf`、`script-opts\MyMPC.conf`、`mpv.conf: save-position-on-quit yes→no`。
- 写出的 `osc.lua` 含 `save_watch_later_before_switch` 三处，LF 版 md5 `0c3ddbcb47b5672283dc16cbe5462693`，与 `Assets/osc.lua` 转 LF 后逐字节一致；`MyMPC_playlist.lua` / `MyMPC_ui.lua` md5 与 Assets 一致（`db1b6118…` / `db9bf294…`）。
- `HKCU\Software\BassMax\Enabled` 验证前置 0，被 --default 写成 1，已还原为 0；临时目录已删；生产配置未动。

## 5. 版本与本地同步产物

| 项 | 值 |
|---|---|
| `MpvSettings.csproj` | `Version` / `InformationalVersion` = 1.2.3，`AssemblyVersion` / `FileVersion` = 1.2.3.0 |
| `publish\MpvSettings.exe` | 809,686 B，md5 `27e4f9543a40a8763164ea7a283b2f90`（初版） |
| EXE 版本资源 | FileVersion 1.2.3.0，ProductVersion `1.2.3+<commit>`（SourceLink 追加 commit 后缀，`AppInfo.Version` 会剥掉 `+` 后显示 `· v1.2.3`） |
| EXE 内嵌校验 | `save_watch_later_before_switch` 命中 7 次（osc 定义+2 调用、playlist 定义+1 调用、ui 定义+1 调用） |
| `Assets\osc.lua` | 三处脚本一致（Assets / 12.mpv / 生产） |
| 旧 EXE 备份 | `<项目根>\_bak_exe_1.2.2_20261219_2224\`、`<项目根>\_bak_exe_1.2.3_pre_20261219_2240\` |
| 旧脚本备份 | `<项目根>\_bak_switchsave_20261219_2207\` |

## 6. 追加修复（1.2.3 未发版，2026-12-19 22:40）：开关漏洞 + 独立清理按钮

### 6.1 开关漏洞：关开关仍会读回旧进度

**根因**：「保留播放进度」只写 `save-position-on-quit`（只管写盘）。读回旧进度由 `resume-playback` 控制（默认 `yes`；`player/configfiles.c` 在 `position_resume=false` 时直接返回）。关掉开关后旧条目仍在盘上，仍会续播一次，且 `player/loadfile.c` 在恢复成功后立刻删除条目（实测：`--save-position-on-quit=no` + 预置条目 `start=100`，打开后 1.2s 时 `time-pos=101.226`，条目被删）。

**修法**（`Services/WritePlanBuilder.cs`）：`resume-playback` 与 `save-position-on-quit` 成对按开关写。不只在切换时写——盘上缺键或与开关不一致时也补齐/纠正，这样关开关的旧配置（如 `save-position-on-quit=no` 且无 `resume-playback`）在下次应用时自动补 `resume-playback=no`。不改 `SettingsDraft` 读取口径（仍由 `save-position-on-quit` 反推开关）、不动 `ManagedProps`。

**实测**：
- 生产配置副本 + `--apply-patch={"SavePosition":false}`：写入 2 键，`save-position-on-quit=no`、`resume-playback=no`。
- `12.mpv` 副本 + 不改控件直接 `--apply-only`：计划只多 `resume-playback` 空→`no`。
- 再从关态切回开：写入 `save-position-on-quit=yes`、`resume-playback=yes`。
- 真 mpv 语义：`resume-playback=no` 配置下打开预置 `start=100` 的条目，`time-pos=1.21`（从头播）、条目保留；`resume-playback=yes` 对照为 `time-pos=101.226` 且载入即删条目。
- `--default`（生产配置副本）：退出码 0，输出 `save-position-on-quit yes→no` 与「追加 resume-playback=no」，写后 `mpv.conf` 两处均为 `no`；注册表已还原。

### 6.2 独立「清理已存进度」按钮（`watch_later`）

- 位置：播放页「保留播放进度」行，开关左侧，GhostButton。「保留播放进度」副标题补「关闭 = 不存也不读」。
- 新增 `Services/WatchLaterService.cs`：`Stat(dir)` 统计 `watch_later` 顶层文件数与字节、`Purge(dir)` 删除全部文件（只扫一层、不删子目录与目录本身、被占用算失败不中断）。
- `Services/ConfigLocator.cs` 新增 `WatchLaterDir => Join("watch_later")`。
- `MainWindow.ClearWatchLater()`：空目录提示「没有已保存的播放进度」；非空弹 `NoticeWindow.Confirm`（文件数、大小、目录、三条说明）→ 确认后删除 → `NoticeWindow.Inform` 结果（含失败数）；大小 `<1024 B` 显示 `B`。按钮与开关解耦，不读写/不改变开关，不触发写盘。
- **实测**：临时控制台工程直调 `WatchLaterService`：空目录 `0/0`；3 文件 600 B → `Purge` 删 3 成功、子目录保留、目录不存在返回 0。真窗口 UI 自动化（UIAutomation Invoke，临时 `--config-dir`）：点按钮 → 确认框显示「确认删除 3 个进度文件？共 42 B …」→ 点「确认清理」→ 文件清零 → 结果框「清理完成 / 已删除 3 个文件，释放 42 B / 进度清理不改变任何设置；下次打开文件即从头播放。」
- 截图 `--shot --shot-page=播放` 确认按钮位于开关左侧、排版不挤压。

### 6.3 本轮产物

- `publish\MpvSettings.exe`：809,686 B，md5 `27e4f9543a40a8763164ea7a283b2f90`，三处一致；FileVersion 1.2.3.0；内嵌新文案命中（`清理已存进度`、`确认清理`、`WatchLaterService`、`resume-playback`）。
- 本地环境补同步：`12.mpv\portable_config\mpv.conf` 原为 `save-position-on-quit=no` 且缺 `resume-playback`，已在文件尾补 `resume-playback=no`；原文件备份 `<项目根>\_bak_exe_1.2.3_pre_20261219_2240\12mpv_mpv.conf.bak`。

## 7. 追加修复（1.2.3 未发版，2026-12-19 23:30）：默认切集快捷键也先存进度（仅脚本）

**漏洞**：mpv 内置默认绑定把 `>` `<` `ENTER` `NEXT` `PREV` 与鼠标侧键 `MBTN_FORWARD`/`MBTN_BACK` 直接绑到 `playlist-next`/`playlist-prev`（`input-bindings` 实测，section=default），不经过 Lua，切集不写 watch-later。之前只补了 OSC 按钮、播放列表浮层与音乐页列表点击。

**修法**（`Assets/MyMPC_playlist.lua`，不改 mpv 源码、不改 input.conf）：用 `mp.add_key_binding` 在脚本段 `input_MyMPC_playlist` 接管这 7 个键，回调先调既有 `save_watch_later_before_switch()`（仅 `save-position-on-quit=yes` 时写 `write-watch-later-config`），再执行与默认完全相同的 `playlist-next`/`playlist-prev`（不带 weak）。脚本段在 `default` 段之后启用、查找优先，故覆盖默认绑定（用户若在 input.conf 自定义这些键，也会被脚本段覆盖）。

**未覆盖**：同为默认切集键的 `Shift+HOME`（首集）/`Shift+END`（末集）未动；媒体键走 C 层不经输入表，Lua 接不到。`PGUP`/`PGDWN` 默认是章节切换，不是切集。

**实测**（`--config-dir` 临时副本 + 两集 8s 测试片 + IPC `keypress`）：
- 开态：ep1 播到 2.200 按 `>` → 切 ep2 并写入 `start=2.200000`；ep2 播到 0.600 按 `<` → 回 ep1 且续播到约 2.67，ep2 写入 `start=0.600000`；ep1 按 `ENTER` → 切 ep2 并写入 `start=2.666667`。
- 关态（`save-position-on-quit=no`）：`>` 仍正常切集，watch_later 0 个文件。
- 生产与 `12.mpv` 配置 `input-bindings`：7 个键均出现 `input_MyMPC_playlist` 脚本绑定（位于 default 之后，实际生效）；启动日志 0 报错，`MyMPC_playlist` 正常加载。

**产物**：`Assets/MyMPC_playlist.lua` md5 `c13b0c99184846cdadf2eb60110d75dd`（4131 B，LF），已同步 `12.mpv\portable_config\scripts\` 与生产 scripts（三处一致）；原版备份 `<项目根>\_bak_kbswitch_20261219_2330\MyMPC_playlist.lua`（`db1b6118…`）。仅脚本改动：EXE 未重编（仍 809,686 B / `27e4f954…`）。

## 8. 追加功能（1.2.3 未发版，2026-12-20）：原始多声道不再手写配置 + 窗口置顶独立开关

### 8.1 需求与口径

- 用户：音频页「需要原始声道时」那条只是提示文案，要用户自己手写 `audio-exclusive=yes` 与 `audio-channels=7.1`；改成界面选项。
- 用户实测：多声道测试文件 `<测试片名>`（TrueHD 8ch），系统默认输出设备，播放器底栏显示 `TrueHD 8→8`，正是手工在 `portable_config\mpv.conf` 写了 `audio-channels=7.1` + `audio-exclusive=yes` 的结果。
- 同时要求：「窗口置顶」给单独一个开关，默认关。

**落点**（只扩现有控件 + 两个新键，不引入新配置文件）：
1. `声道输出`（`audio-channels`）下拉在 `auto / auto-safe / stereo / mono` 后加 `5.1`（标签「5.1（6 声道）」）与 `7.1`（标签「7.1（8 声道）」）。
2. 删掉「需要原始声道时 / 按需设置」提示行，换成真开关 `独占输出（原始多声道）`（`audio-exclusive`，默认关）。
3. 播放页「播放」卡在「显示更多信息」下方加 `窗口置顶` 开关（`ontop`，默认关）；只控制启动时置顶，OSC 右上角图钉仍是运行时 `cycle ontop`、不写盘（两者互不覆盖）。

### 8.2 真 mpv 实测（默认输出设备）

`--config-dir` 临时目录（含 `sws-allow-zimg=no`）+ IPC 读 `audio-out-params`：

| audio-channels | audio-exclusive | 输出（audio-out-params） | 结论 |
|---|---|---|---|
| `7.1` | `yes` | 48000 Hz **8ch s32** | 与用户看到的一致 |
| `5.1` | `yes` | 48000 Hz **6ch s32** | 5.1 可用 |
| `auto` | `yes` | 48000 Hz **8ch s32** | 独占下 auto 也会按端点能力升到 8ch |
| `7.1` | `no`（共享） | 48000 Hz **2ch float** | 共享模式被系统混音器降成 2ch（写 7.1 也白写） |
| `auto` / `stereo` | 缺键 / `yes` | 2ch（float / s32） | 默认行为不变 |

`ontop` 配置键：`--config-dir` 临时配置写 `ontop=yes` → IPC `get_property ontop` = `true`；缺键 / `ontop=no` = `false`（mpv 原生默认 no）。

### 8.3 改法（文件清单）

| 文件 | 改动 |
|---|---|
| `Models/SettingsDraft.cs` | `ChannelsValues/Labels` 加 `5.1` / `7.1`；新增字段+属性 `AudioExclusive`（默认 false）、`AlwaysOnTop`（默认 false）；`LoadFrom` 反推 `audio-exclusive`（缺键按 no）、`ontop`（缺键按 no）；`SetAudioDefaults` / `SetPlaybackDefaults` 归零 |
| `Models/WritePlan.cs` | `DraftBaseline.ManagedProps` 登记 `AlwaysOnTop`、`AudioExclusive`（漏登记会导致每次保存都判成改过） |
| `Services/WritePlanBuilder.cs` | 页 A 写 `ontop`、页 C 写 `audio-exclusive`（各带 `m.Has(key) \|\| 草稿为开` 门控：**出厂态 = 没有这一行**，干净配置跑 `--default` 不会多追加 `ontop=no` / `audio-exclusive=no`；盘上已有该键则照常改回 no）；`audio-channels` 选 5.1/7.1 且独占关时给 Warnings 提示「共享模式会降混」；`wantDownmix` 仍只认 `stereo`，5.1/7.1 不插下混节 |
| `Views/AudioView.xaml` | 声道输出说明补 5.1/7.1 与独占联动；「需要原始声道时」提示行 → `独占输出（原始多声道）` 开关行（说明含实测结果、不支持独占的驱动提示、独占期间其它程序静音、需重启） |
| `Views/PlaybackView.xaml` | 新增 `窗口置顶` 开关行（默认关；说明图钉只改运行时状态） |
| `docs/功能说明.md` | 播放页表加「窗口置顶」行；音频页表「声道输出」补 5.1/7.1 并新增「独占输出」行 |

### 8.4 验证

- **反推**：生产配置临时副本 `--dump-only --dump-draft` → `AudioChannelsIndex=5`（7.1）、`AudioExclusive=true`、`AlwaysOnTop=false`、选项表 6 项——用户手工写进生产 mpv.conf 的两键已被新下拉/开关正确读回。
- **写盘计划（临时副本，`--apply-patch`）**：
  - `12.mpv` 副本 `{AudioChannelsIndex:5, AudioExclusive:true}` → `audio-channels auto→7.1` + 追加 `audio-exclusive=yes`，无下混节改动，无阻断。
  - `12.mpv` 副本 `{AudioChannelsIndex:4}`（5.1、独占关）→ `audio-channels auto→5.1`，Warnings 出现「声道输出选了 5.1 但「独占输出」关闭…」。
  - 生产副本 `{AlwaysOnTop:true}` → 只追加 `ontop=yes`；再 `{AudioChannelsIndex:0, AudioExclusive:false}` → `audio-channels 7.1→auto`、`audio-exclusive yes→no`。
- **publish EXE 实写**（生产配置副本）：`{AudioChannelsIndex:4, AudioExclusive:true, AlwaysOnTop:true}` → 实写 `audio-channels=5.1`、`audio-exclusive=yes`、文件尾 `ontop=yes`，退出码 0。
- **`--default`**（publish EXE + 生产配置副本）：退出码 0；写回 `audio-channels=auto`、`audio-exclusive=no`，未新增 `ontop` 行；`12.mpv` 干净副本 `--default` 不产生任何 `ontop` / `audio-exclusive` / `audio-channels` 行。生产配置未被测试改动。
- **UI 截图**（`--shot --shot-page=音频 --shot-scroll=650` / `--shot-page=播放 --shot-scroll=560`，生产配置只读）：音频页显示「声道输出：7.1（8 声道）」+「独占输出（原始多声道）」开关开，说明文字换行不挤；播放页「窗口置顶」开关关，排版正常。
- **EXE 三处同步**：`publish\MpvSettings.exe` **812,246 B**，md5 `51d084ecd53326eddfa36d2c7b69450f`（文案修正前），FileVersion `1.2.3.0`；`12.mpv\MpvSettings.exe` 与 `<MPV安装目录>\MpvSettings.exe` 同哈希。内嵌检索 `audio-exclusive` 1 处、`AlwaysOnTop` 3 处、`AudioExclusive` 3 处、`ontop` 10 处。
- **顺手补同步**：生产 `portable_config\scripts\MyMPC_playlist.lua` 仍是旧版 `db1b61185a2e31b6e481618dcca26a45`（第 7 节声称已同步，实际未落盘；`12.mpv` 与 Assets 已是 `c13b0c99…`），已用 Assets 版覆盖，三处一致；旧文件备份 `<项目根>\_bak_exe_1.2.3_pre_20261220_0032\prod_MyMPC_playlist.lua`。

## 9. 文案修正（1.2.3 未发版，2026-12-20 00:37）：去掉「本机实测」改成通用说明

- 音频页「独占输出（原始多声道）」说明改为：`默认关闭。打开后写 audio-exclusive=yes，配合声道输出 5.1（6 声道）/ 7.1（8 声道）绕过系统混音器把多声道原样送到声卡（独占 + 7.1 输出 8 声道，独占 + 5.1 输出 6 声道；关闭时这两种通常会被系统混音器降混到 2 声道）。部分驱动（如 NVIDIA HDMI）不支持独占，可能初始化失败或退回共享；独占期间其它程序会静音。立体声设备无需改动。改动需重启播放器生效`（`Views/AudioView.xaml`）。
- 同步删掉用户可见文案里的「本机」：`Services/WritePlanBuilder.cs` 的 5.1/7.1 未开独占警告改为「共享模式下系统混音器会按扬声器布局降混，多声道出不来」；`docs/功能说明.md` 独占输出行同样改为通用描述。代码注释与开发记录里的实测证据保留。
- 重新 `dotnet publish`：EXE **812,246 B**，md5 **`631c550c32254757b23cbb99355ad66d`**，三处一致（`publish`、`12.mpv`、`<MPV安装目录>`）；旧 `51d084ec…` 备份到 `<项目根>\_bak_exe_1.2.3_pre_20261220_0032\{12mpv,prod}_MpvSettings_51d084.exe`。

## 10. 发版记录（v1.2.3，2026-12-23）

- 提交内容：`Assets/osc.lua`、`Assets/MyMPC_playlist.lua`、`Assets/MyMPC_ui.lua`、`MainWindow.xaml.cs`、`Models/SettingsDraft.cs`、`Models/WritePlan.cs`、`MpvSettings.csproj`、`Services/ConfigLocator.cs`、`Services/WritePlanBuilder.cs`、`Services/WatchLaterService.cs`、`Views/AudioView.xaml`、`Views/PlaybackView.xaml`、`Views/PlaybackView.xaml.cs`、`docs/功能说明.md`、`docs/development/MpvSettings_1.2.3_改动记录.md`。
- 提交：`4dee965`「1.2.3：切集保留播放进度、清理已存进度按钮、声道 5.1/7.1 与独占输出、窗口置顶开关」，15 文件（+461 / −18），已推 `origin/main`。
- 版本：`csproj` 1.2.3 / 1.2.3.0；annotated tag `v1.2.3`（tag 对象 `70573d8`，指向 `4dee965`），已推远端。
- 发版前验收：脱敏扫描 0 命中；`dotnet build -c Release` 0 警告 0 错误；`dotnet publish` 三处 EXE 同哈希 `631c550c32254757b23cbb99355ad66d`（812,246 B）；临时配置副本跑 `--config-dir=<临时配置目录> --default --keep-registry` 退出码 0（写回 `save-position-on-quit=no`、`resume-playback=no`、`audio-exclusive=no`、`audio-channels=auto`，`osc.lua` 含 3 处 `save_watch_later_before_switch`）；生产配置未动。
- **Release**（REST API，未用 `gh`）：
  - Release id **`494709861`**，tag `v1.2.3`，正文 `_release_1.2.3.md` 回读逐字符一致（1322 字符）。
  - 资产 id **`928482019`**：`MpvSettings.exe`，**812,246 B**，md5 `631c550c32254757b23cbb99355ad66d`，sha256 `25a930b6e69c3d63c5e1e81aa0cef259d12e7ad8810d8dca58e4d70e54b01e4e`。
  - 下载回读：API 资产端点下载后 `cmp` 与 `publish/` 逐字节一致，md5 / sha256 全匹配。
