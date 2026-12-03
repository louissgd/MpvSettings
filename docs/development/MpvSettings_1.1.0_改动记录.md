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
