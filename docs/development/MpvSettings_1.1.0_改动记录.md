# MpvSettings 1.1.0 改动记录

> 1.0.9 → 1.1.0。两件事：**撤回 BD-J 便携 JRE**（+143 MB 不值），
> **新增「跳过 DVD/蓝光原盘菜单」开关**（默认关 = 进菜单）。
>
> 附带的结构调整：盘菜单不再靠 `mpv.conf` 的两个 `profile-cond` 段，
> 合并成单一全局键 `disc-menu`，所以一个复选框就能覆盖
> IFO / `index.bdmv` / `dvd://` / ISO 四种入口。
>
> 记录日期：2026-12-02

---

## 一、为什么撤回 BD-J

先做到了 BD-J 菜单：`jre/`（Temurin 21 裁剪版，313 文件 / 143 MB）
+ `libbluray-j2se-1.5.1.jar` / `libbluray-awt-j2se-1.5.1.jar` 放 `mpv.exe` 同目录，
加源码补丁在 `bd_open()` 前 `_putenv_s("JAVA_HOME", …)`。实测菜单起得来、
方向键与 ENTER 都能用。

但随后决定不做，理由是**体积账不成立**：

| 项 | 数 |
|---|---|
| `jre/` | 144 MB（×2 份：发布包 + 安装目录） |
| 两个 jar | 760 KB |
| 受益范围 | 只有"带 JAR 的蓝光"这一种盘 |
| 附加问题 | 这类盘多数没实现鼠标（见五、3），只能键盘操作 |

`JAR` 目录确实是 BD-J 时代（2006 年后）的产物，老盘多为纯 HDMV；
为一个边缘场景把安装包撑大 143 MB 不划算。**体积无法避免 → 不要这个功能。**

## 二、新行为：一个开关 + 一条硬规则

| 场景 | 行为 |
|---|---|
| DVD（IFO / `dvd://` / ISO） | 开关关（默认）→ 进菜单；开关开 → 直接播正片 |
| 蓝光 HDMV（无 JAR） | 同上 |
| 蓝光 BD-J（有 JAR） | **永远直接播正片**，与开关无关（源码强制） |

含 JAR 的盘不再"看机器上有没有装 Java"碰运气：原来 mpv 只在
`bdj_detected && !bdj_handled` 时回退，装了 Java 的机器会进一个半残的 BD-J 菜单。
现在判据放宽成只看 `bdj_detected`，行为确定。

## 三、改动清单

| 文件 | 改动 |
|---|---|
| `MpvSettings.csproj` | 版本 1.0.9 → 1.1.0（`Version` / `AssemblyVersion` / `FileVersion` / `InformationalVersion`） |
| `Views/AboutView.xaml` | `MPV 简单设置 1.1.0` |
| `Models/SettingsDraft.cs` | 新增 `_skipDiscMenu` 字段 / `SkipDiscMenu` 属性；`LoadFrom()` 反推（`disc-menu` 缺键按 `yes` = 不跳过）；`SetPlaybackDefaults()` 归 `false` |
| `Models/WritePlan.cs` | `DraftBaseline.ManagedProps` 登记 `SkipDiscMenu`（漏登记会让每次保存都判成"改过"） |
| `Services/WritePlanBuilder.cs` | 页 A 写 `disc-menu=yes/no`，用 `PutOrFill`（缺键补齐，保证界面显示 = 实际生效）；检测到旧版 `[ifo-menu]` / `[bd-menu]` 段时在结果窗提示「会让开关失效」 |
| `Views/PlaybackView.xaml` | 「播放」卡片新增「跳过 DVD/蓝光原盘菜单」开关 + 说明（含 JAR 例外） |
| `docs/功能说明.md` | 播放页配置表新增 `disc-menu` 一行 |
| `<发布包>\portable_config\mpv.conf` | 删 `[ifo-menu]` / `[bd-menu]` 两个 profile，改为全局 `disc-menu=yes` |
| `<MPV配置目录>\mpv.conf` | 同上（该文件是 CRLF + BOM，按字节处理，未改动换行风格） |
| `<发布包>\jre\`、`<MPV安装目录>\jre\`、两处 `libbluray-*-j2se-1.5.1.jar` | 全部删除（−288 MB） |

mpv 源码侧（不在本仓库）：

| 文件 | 改动 |
|---|---|
| `packages/bdj-portable-jre.patch` | 删除 |
| `packages/bdj-skip-menu.patch` | 新增：`bdj_detected` 即跳菜单（第 7 个源码补丁） |
| `packages\apply-mpv-patches.sh` | §7 换成新补丁的判据 |
| `build.sh` | §3.6 校验文案换成「BD-J 跳过菜单补丁」 |
| `REBUILD-GUIDE.md` | §4.6 / §4.7 重写，结论页数据更新 |

## 四、为什么把 profile 换成单一键

`disc-menu` 只被 `stream_dvdnav.c` 与 `stream_bluray.c` 读取
（`options/options.c:598` 定义），普通视频完全不受影响。既然不需要按扩展名
设限，就没必要维护两个 `profile-cond` 段：

* 一个键覆盖 IFO / `index.bdmv` / `dvd://` / ISO，设置程序只需要一个复选框；
* 不用再担心 profile 名重复、`include` 顺序、`profile-restore` 互相覆盖；
* 关掉菜单时写 `disc-menu=no` 一处即生效，不用在两处保持一致。

老配置（还留着 `[ifo-menu]` / `[bd-menu]`）反推时也能正确读出"不跳过"：
`ConfFile` 会解析到 profile 段里的 `disc-menu=yes`。

## 五、验证（本机实测，`vo=null` + `sws-allow-zimg=no`）

1. **DVD 默认（`disc-menu=yes`）**
   ```
   switched to VTS: -1 (old=0) domain=VMGM
   cell change: cell=1 pg=1 pgc_len=18.080 domain=VMGM
   ```
   → 进根菜单。回车路径同时回归：
   ```
   menu select: btn=1/22 -> 1
   cell change: cell=1 pg=1 pgc_len=5170.280 domain=VTS
   ```
2. **DVD 跳过（`disc-menu=no`）**
   ```
   hop channel (domain=VTS)
   cell change: cell=1 pg=1 pgc_len=5170.280 domain=VTS
   title: 0 duration: 01:26:10
   ```
   → 直接播正片。
3. **BD-J 盘（`BD-J Titles: 2`）**
   ```
   [w][bdmv/bluray] This disc uses BD-J menus; playing the main title directly.
   [v][bdmv/bluray] bdnav: cfg_title=-2 hdmv_mode=0
   ```
4. **HDMV 盘（`BD-J Titles: 0`）**
   ```
   [v][bdmv/bluray] bdnav: cfg_title=-1 hdmv_mode=1
   [v][bdmv/bluray] bdnav: HDMV entered
   [v][bdmv/bluray] overlay on
   ```
5. **设置程序写盘** — 临时配置目录（从发布包配置复制）：
   * `--default` 后 `mpv.conf` 里 `disc-menu=yes`（出厂默认 = 进菜单）；
   * 手工改成 `no` 再跑 `--default`，又变回 `yes`（反推 + 写盘双向通）；
   * 导出清单里 `Profile.SkipDiscMenu` 存在；把它改成 `True` 再 `--import`：
     ```
     mpv.conf · disc-menu  yes → no
     已写入 1 个文件（1 个整文件重写 · 1 个键）
     ```
     → 开关打开的写盘路径确认。

6. **残留段防护** — 临时配置里手工塞回旧的 `[bd-menu]` 段再跑 `--default`：
   ```
   提示：mpv.conf 里还留着旧版 [ifo-menu] / [bd-menu] 段，它们会把 disc-menu 拉回 yes，
   「跳过原盘菜单」开关可能不生效；建议删掉这两个段（新版模板已不含）
   ```

## 六、产物

| 产物 | 值 |
|---|---|
| `mpv.exe` | `99,794,461 B` / md5 `2be8b888758d822160a86e10850b4c62`（发布包 / 安装目录一致） |
| `MpvSettings.exe` | `520,406 B` / md5 `318fc75e290fccf3a0e4e777181fc5ef`（publish / 发布包 / 安装目录三处一致） |
| 版本信息 | `FileVersion=1.1.0.0`、`ProductVersion=1.1.0` |

备份：`<备份目录>`（publish / 发布包 / 安装目录三份 1.0.9），mpv 旧 exe 另存 `<备份目录>`。

## 七、注意

1. **旧 profile 若还在别的机器上**：`mpv.conf` 里残留 `[bd-menu]` 时，
   它仍会把 `disc-menu` 拉回 `yes`，开关会失效。升级时要么整份换 `mpv.conf`，
   要么手工删掉这两个段（新版模板已经不含）。
2. **将来若真要做 BD-J**：撤掉 `bdj-skip-menu.patch` 的判据即可回到上游行为，
   再按 `REBUILD-GUIDE` §4.7 的档案补 JRE 与 jar。别忘了 jar 文件名要跟着
   libbluray 版本走。
3. **`disc-menu` 只影响盘流**：`dvd://`、`bd://`、IFO、`index.bdmv`、ISO 会受影响；
   mkv/mp4 等普通文件不受任何影响，可以放心开着。
4. **右键菜单里的「DVD/蓝光菜单 → 播放正片」**（`script-binding mympc_menu/play-main`）
   是播放中临时回正片，与这个开关是两件事，互不干扰。

---

## 八、OSC 样式开关（2026-12-03 并入 1.1.0，不升版）

播放页新增「使用改版 OSC」开关，默认开。

| 开关 | 行为 |
|---|---|
| 开（出厂默认） | 写 `osc=no`，把内嵌 `Assets/osc.lua`（ModernX 本地补丁：AUD/SUB、媒体属性按钮、标题字号/截断放宽）和 `Assets/osc.conf`（`font=Arial`）整文件写回 `scripts/osc.lua` / `script-opts/osc.conf` |
| 关 | 写 `osc=yes`，删除 `scripts/osc.lua` 与 `script-opts/osc.conf`，回到 mpv 内置 OSC |

关键判据：反推以 `scripts/osc.lua` 是否存在为准。mpv 只要发现同名用户脚本，
内置 OSC 根本不会加载，单看 `mpv.conf` 的 `osc=` 会误判实际界面。

### 8.1 文件改动清单

| 文件 | 改动 |
|---|---|
| `MpvSettings.csproj` | 新增内嵌资源 `Assets/osc.lua` / `Assets/osc.conf`；版本号不动，仍 1.1.0 |
| `Assets/osc.lua` | ModernX 本地补丁（AUD/SUB、`open-mediainfo`、`osc-show`/`osc-hide` 兼容、标题 `\fs19`、maxchars 除数 12） |
| `Assets/osc.conf` | `font=Arial` |
| `Models/SettingsDraft.cs` | 新增 `_customOsc` / `CustomOsc`；`LoadFrom()` 按脚本文件存在反推；`SetPlaybackDefaults()` 归 true |
| `Models/WritePlan.cs` | `ManagedProps` 登记 `CustomOsc`；`FilePlan` 增加 `DeleteFile`，计划支持事务性删文件 |
| `Services/ConfigLocator.cs` | 增加 `OscLua` / `OscConf` 两个路径 |
| `Services/WritePlanBuilder.cs` | 页 A 写 `osc=no/yes`；按需整文件写回或删除两个 OSC 资产 |
| `Services/ConfWriter.cs` | 支持删除文件与回滚（删前留原字节，失败原子写回） |
| `Services/CliDefault.cs` | `--dump-plan` 打印删除项 |
| `Services/DefaultProfile.cs` | `TrimPlan()` 不误删删除项 |
| `Views/PlaybackView.xaml` | 「播放」卡片新增「使用改版 OSC」开关 |
| `docs/功能说明.md` | 播放页配置表新增该开关 |
| 两个 `mpv.conf` | 无需改：出厂态本来就是 `osc=no` |

### 8.2 验证（临时配置目录 `<工作目录>/temp_cfg`，未碰生产配置）

1. GUI 截图：`--shot-page=播放 --shot-size=1000x900` 显示「使用改版 OSC」开关，默认开。
2. `--default --dry-run`：计划包含 `scripts\osc.lua` / `script-opts\osc.conf` 两个整文件重写。
3. 切原生：`--apply-patch={"CustomOsc":false}` → `osc  no → yes`，两个 OSC 文件删除，结果 `已写入 3 个文件（删除 2 个文件 · 1 个键）`。
4. 切回改版：`--apply-patch={"CustomOsc":true}` → `osc  yes → no`，两个 OSC 文件重建，结果 `已写入 3 个文件（2 个整文件重写 · 1 个键）`。
5. 真实 mpv 截图：改版态显示 `AUD` / `SUB` 与 info 图标；原生态显示 mpv 内置控制条（无 AUD/SUB）。
6. 新 EXE 内可 grep 到 `MpvSettings.osc.lua` / `MpvSettings.osc.conf` / `font=Arial`，确认资源已进包。

### 8.3 产物

| 产物 | 值 |
|---|---|
| `MpvSettings.exe` | `622,294 B` / md5 `27f007397a237f8dcc205740873be9c4`（publish / 发布包 / 安装目录三处一致） |
| 版本信息 | 仍为 `FileVersion=1.1.0.0`、`ProductVersion=1.1.0` |

备份：`<备份目录>`（publish / 发布包 / 安装目录三份旧 EXE）。

### 8.4 注意

- 这是 1.1.0 内的增量改动，不升版、不新建改动记录、不打新 tag。
- 切回原生时字体文件和许可文件留在 `fonts/`，不影响播放；它们只是不再被 OSC 脚本引用。
- `osc-hide` / `osc-show` 已在改版脚本中补注册，旧调用不需要改。

### 8.5 追加：OSC 轨道列表 + 硬解标识（2026-12-04）

一次 OSC 体验补丁，仍属 1.1.0 内的增量，不升版、不打新 tag。

**AUD / SUB 点击行为**

原来左键是 `set_track(type, 1)` 顺序轮切 —— 字幕一多就得连点十几次。改为弹出可点选列表：

- 自绘 ASS 面板（`render_track_picker`），不走 mpv 原生 context-menu。后者是内建命令，没有「只打开某个子菜单」的入口，无法直接从 OSC 调起「字幕轨道」这一层。
- 列表首项「关闭字幕/音频」，末尾「载入指定字幕/音频…」调用 `script-binding mympc_menu/load-sub-file` / `load-audio-file`，与右键菜单完全同一条链路。
- 打开时自动滚到当前轨道；超过 12 项支持滚轮翻页，面板底部显示 `n / N`。
- 面板打开期间铺满整屏鼠标区（面板在屏幕中央，超出 OSC 自己的 input 区域），并屏蔽 OSC 自动隐藏。
- 右键仍是 `set_track(type, -1)` 上一个轨道；Shift+左键仍是文本列表。

**硬解标识**

- 新元素 `hwdec`，布局在 `tog_info`（媒体属性）左侧 `x = w-132`，`w=40`，`fs14`。
- 主标识 `H/W` / `S/W`，取自 `hwdec-current`；软解时该属性为 `no`，悬浮提示写 `软件解码：lavc`，硬解时写 `硬件解码：d3d11va` 之类的实际实现名。
- 纯音频（无 `video` 属性）时返回空串，只占位不显示。

**osc.conf 的还原（原为删除）**

关闭「使用改版 OSC」时不再删 `script-opts/osc.conf`，而是整文件还原成原生内容（新增内嵌资源 `Assets/osc-native.conf`）：

```ini
# OSC 左下角三横线按钮：...
menu_mbtn_left_command=script-message open-settings
```

原因：删掉会把内置 OSC 左下角三横线按钮的用途一起丢掉；而改版专用的 `font=Arial` 也不能留给内置 OSC。`scripts/osc.lua` 仍然必须删（同名脚本在，内置 OSC 根本不加载）。内容已一致时不重写，保持幂等。

| 文件 | 改动 |
|---|---|
| `Assets/osc.lua` / 发布包 / 安装目录 | 加 picker、hwdec 元素与样式 |
| `Assets/osc-native.conf`（新增） | 原生 osc.conf 正文 |
| `MpvSettings.csproj` | 注册 `MpvSettings.osc-native.conf` |
| `Services/WritePlanBuilder.cs` | 新增 `OscNativeConfSource()`；关闭分支改为还原 conf、只删 lua |
| `Models/WritePlan.cs` | `DeleteFile` 注释更新 |
| `docs/功能说明.md` | 播放页 OSC 一行重写 |

**验证**

1. `luaparse` 静态检查通过（3013 行）。
2. 5 条字幕轨实测：列表项 `关闭字幕` / `1. 简体中文.srt · 外挂` / … / `载入指定字幕…`，当前项 `●` 标薄荷色；点第 3 条后 `sid` 1 → 3，面板自动关闭。
3. 硬解实测（`--hwdec=auto`，HEVC）：`hwdec-current = d3d11va`，右下角显示 `H/W`；软解显示 `S/W`。
4. `--apply-only --apply-patch={"CustomOsc":false}`：`osc.lua` 删除、`osc.conf` 整文件还原（4 行）、`osc no → yes`。再跑一次 → `磁盘上的值已经与草稿一致，未重写文件`。
5. 反向 `{"CustomOsc":true}`：`osc.lua` 重建 3013 行、`osc.conf` 写回改版、`osc yes → no`；重建的 `osc.lua` 与安装目录 `cmp` 一致。

**产物**

| 产物 | 值 |
|---|---|
| `MpvSettings.exe` | `632,022 B` / md5 `18449a9d8c6d3f050f0eee144aaae6ae`（publish / 发布包 / 安装目录三处一致） |
| `osc.lua` | `104,755 B`（LF）/ `107,768 B`（CRLF 发布包），3013 行 |

备份：`<备份目录>`（旧 osc.lua 三份 + 旧 EXE 两份）。

### 8.6 追加：控制条文字贴边不裁（2026-12-04）

现象：右下角 `H/W` 的悬浮提示「硬件解码：d3d11va」被窗口右边框切掉半行。

原因：ModernX 的元素 tooltip 用 `pos(鼠标x, ...)` + `\an1`（左对齐），文字永远向右铺，靠右的按钮必然越界。

**改动**

| 位置 | 改动 |
|---|---|
| 元素 tooltip | 先按窗口宽度截断（`resx - 20`）；右侧放不下时，右半边按钮翻成右对齐向左展开，左半边按钮整体左移，不跨屏跳 |
| 进度条 tooltip | 按 `\an` 2/1/3 分别夹取 x，长章节名先截断 |
| 轨道面板行 | 行文本按面板内宽截断并补 `...`（原来长标题画到面板外再被窗口切） |
| Shift+左键轨道列表 | 实测 mpv 的 OSD 会自动换行（长标题折到第二行、贴左边），不处理，保持原样 |
| 新增工具函数 | `text_width_px(s, fs)` / `fit_text_px(s, maxw, fs)`，系数按 720p 截图逐像素量得：CJK 0.78em、ASCII 0.52em |

**配套（WritePlanBuilder）**

开启「使用改版 OSC」时，除「开关变化 / 文件缺失」外，内容与出厂版不一致也重写（`SameText` 忽略行尾差异）。否则升级后用户手里的旧 `osc.lua` 拿不到新功能，得手动关一次开关再开。

**验证（1280×720，`--sws-allow-zimg=no`）**

1. 轨道面板：26 个中文字 + `...` 的长标题，文字右端 871px，面板右边界 919px（46px 内边距），不越界。
2. `hwdec` 长提示（右半边按钮）：右对齐向左展开，右端距窗口边 30px，末字完整。
3. SUB 长提示（左半边按钮）：左侧锚定，整条约 700px 宽，右端 845px，未越界。
4. 旧版 `osc.lua` 放进配置目录后，`--apply-only --apply-patch={"CustomOsc":true}` 直接重写为 3065 行新版，摘要「已写入 1 个文件（2 个整文件重写）」。
