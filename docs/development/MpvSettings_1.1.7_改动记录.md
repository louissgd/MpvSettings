# MpvSettings 1.1.7 改动记录

记录时间：2026-12-12 15:00  
状态：**已发版**。tag `v1.1.7`。

---

## 1. 新增：独立的「着色器」设置页

### 需求
用户的 `<MPV配置目录>\shaders\` 里放了 30 个 GLSL 着色器（从现成的着色器包整理来），
需要在设置程序里勾选启用，而不是手工编辑 `mpv.conf`。

### 实现
- `Services/ConfigLocator.cs`：新增 `ShadersDir`（`portable_config\shaders`）与
  `ShadersConf`（`script-opts\mympc-shaders.conf`）。
- `Services/ShaderListService.cs`（新建）：扫描 `*.glsl` / `*.hook`，按文件名前缀给一句用途提示
  （LUMA 放大 / CHROMA 色度 / MAIN 降噪 / SCALED 锐化 / POST 等），并给出「N 个着色器 · 已启用 M 个」统计。
- `Models/SettingsDraft.cs`：新增 `ShaderSelection`（排序后的文件名用 `|` 连接成单值参与 diff）；
  `LoadFrom` 从 `mympc-shaders.conf` 里所有 `glsl-shaders-append` 反推勾选状态。
- `Models/ConfigSnapshot.cs`：增加 `Shaders`（`ConfFile.Load(loc.ShadersConf)`）。
- `Models/WritePlan.cs`：`ManagedProps` 登记 `ShaderSelection`（否则单改不写盘）。
- `Services/WritePlanBuilder.cs`：整文件重写清单（两行注释头 + 每条一行
  `glsl-shaders-append=~~/shaders/X.glsl`），并在 `mpv.conf` 末尾补一行
  `include=~~/script-opts/mympc-shaders.conf`（已有则不重复）。全关时不写条目，但文件存在即保留注释头。
- `Services/BackupService.cs`：`mympc-shaders.conf` 纳入备份清单。
- `Views/ShaderView.xaml/.cs`（新建）+ `MainWindow` 注册导航「着色器」：
  整页一张卡，行布局 `说明 / 列表 / 缓存清理行`；列表行高 28 + 1px 分隔线，
  单行三列 `名字(定宽 250) | 用途提示 | 开关(36×18 局部样式 ShaderToggle)`，悬停整行变色。

### 同时搬走的两个原有项
「渲染后端」「F5 色调增强 A/B 对比」从画面页挪到**常用选项页最下面**的「渲染与对比」卡；
画面页只剩 HDR / SDR 屏 / RTX / 窗口 4 张卡。着色器页底边只留「着色器缓存」一行。

---

## 2. 单条滚动条 + 卡片高度

原方案把着色器清单和「渲染与维护」都塞在画面页最下面，那页内容本来超长，
于是出现页面级 + 列表级两条竖向滚动条，鼠标滚轮在两者之间来回抢焦点。

实现（改了几轮才对）：
- 着色器页把页面级 `PageScroll.VerticalScrollBarVisibility` 切 `Disabled`，
  其它页回 `Auto`（`MainWindow.FitPageHeight`，`ShowPage` 里同步调一次，
  否则截图钩子只等 400ms 会拍到溢出态）。
- `PageHost.Height` 钉成 `PageScroll.ActualHeight − 上下 Padding`
  （不能用 `ViewportHeight`：它在 `SizeChanged` 那一刻还是旧值，窗口变矮会按旧的大高度钉，
  出现永久双滚动条）。
- `ShaderView.FitCardHeight()`：`ShaderCard.Height = max(160, 本页高度 − Margin.Bottom)`。
  单卡之后不再依赖任何兄弟元素的实测高度。
- `ShaderView.FitListHeight()`：`ScrollViewer.MaxHeight = floor(ListRow.ActualHeight / 29) * 29`，
  按整行取整，最下面一行不会被切成半截开关。

### 踩过的坑（记录备查）
1. **`ItemsControl` 的默认模板里没有 `ScrollViewer`**，挂 `ScrollViewer.VerticalScrollBarVisibility`
   附加属性完全无效（`MaxHeight` 只是硬裁），看着像「没有滚动条」。
2. **`SettingCard` 样式默认带 `Margin="0,0,0,16"`**。分两张卡时只减上卡的 12、漏掉下卡 16，
   整页就比视口高 16，底部空出一截。
3. `ContentControl` / `UserControl` 的内容呈现器默认 `VerticalAlignment=Top`，按内容 desired 贴顶，
   光设 `VerticalContentAlignment=Stretch` 不够。
4. `ScrollViewer` 为 `Disabled` 时 Grid 的 `*` 行拿不到剩余高度，必须显式给高度或把行改 `Auto`。
5. `GhostButton` 的 `TargetType="Button"` 样式套到 `CheckBox` 上会抛异常，列表整块不渲染；
   CheckBox 需要自己的内联样式。
6. `ScrollThumbBrush` 原 `#435A40` 压在卡片底 `#243723` 上滑块几乎看不见，提到 `#6E9166`
   （hover `#93B58C`）。

---

## 3. 窗口尺寸与窄窗口适配

按**物理像素**定值，DPI 150% 下除 1.5 换算成 WPF 的 DIP：

| | 物理 | XAML（DIP） | 实测 |
|---|---|---|---|
| 默认打开 | 1200 × 1000 | `Width=800` `Height=666.67` | `px=1200x1000` |
| 最小 | 1050 × 800 | `MinWidth=700` `MinHeight=533.33` | `px=1050x800` |

- `MainWindow.FitToolbar()`：`ActualWidth < 760 DIP` 时把配置标签 chip 整块 `Collapsed`
  （省约 185px；否则最小宽度下副标题被截成「GLSL 着色器…」）。`Window_SizeChanged` / `ShowPage` 各调一次。
- 着色器页副标题缩短为「GLSL 着色器清单与缓存清理」。

---

## 4. 验证

### 4.1 着色器编译与实际串联
- 30 个着色器在生产 mpv（`v0.42.0-275-g55de5f162`，gpu-next + d3d11）下逐个编译，30/30 通过。
- 多着色器同时生效：临时便携配置写两条 `glsl-shaders-append`
  （`KrigBilateral.glsl` + `FSRCNNX_x2_16.glsl`），实播日志：
  `Registering hook pass` 共 **29** 条（Krig 3 + FSRCNNX 26），零报错。
- 顺带确认：命令行重复 `--glsl-shaders=` 是**覆盖**语义，只能走配置文件 append。

### 4.2 VSR 与着色器是否互斥
GUI（`SettingsDraft` / `WritePlanBuilder`）、Lua（`MyMPC_ui.lua` 的 `apply_rtx()`）、
NVIDIA 驱动三层都没有互斥逻辑，也没有自动检测。实播日志同时出现
`vf add @MyMPC-rtx:d3d11vpp:scaling-mode=nvidia` 与 26 条 FSRCNNX hook，零降级。
即两者会**叠加执行**（双重锐化 + 多一次 GPU pass），界面上「二选一」只是建议文案。

### 4.3 `--default` 真实写盘（临时配置目录）
```
MPV 简单设置 · 恢复默认
  配置目录：<临时配置目录>
  script-opts\mympc-shaders.conf · 新建文件（2 行 · 着色器启用清单）
  mpv.conf · 追加 include=~~/script-opts/mympc-shaders.conf 〔着色器清单接入 成组〕
  完成：已写入 2 个文件（4 个整文件重写 · 1 个键）
exit=0
```
回读：`fs_clock=left`、`keep_window_size=no`、`sub-codepage=gb18030`、
`mympc-shaders.conf` 只有两行注释（无条目）、`include` 行 1 条。
二次运行输出「磁盘上的值已经与草稿一致，未重写文件」→ 幂等。生产配置未被碰。

### 4.4 界面
- 着色器页默认尺寸（1200×1000 物理）：11 行列表 + 缓存行，单卡、无页面滚动条。
- 最小尺寸（1050×800 物理）：6 行列表 + 缓存行，工具行完整、副标题完整（chip 自动隐藏）。
- 像素级量过卡片底边到窗口底栏：650/667/760/1000 DIP 四档恒为 37 物理像素（= 24 DIP 页面 padding）。
- 画面页回归：卡片标题行右侧无多余元素、内容无裁切、页面滚动正常。

### 4.5 产物
三处 EXE md5 一致（`publish` / `<项目根>\12.mpv` / `<MPV安装目录>`）：
`a74e720f57644c4b6bbf70bd182dfc86`。

---

## 5. 文档
- `docs/功能说明.md` 新增「着色器页」一节，并链到自带着色器集说明。
- `docs/shaders/README.md`：30 个着色器的分类、钩子阶段、推荐档位、剔除说明。
  这份说明原先跟着着色器文件一起放在 `portable_config\shaders\`（会随配置包分发），
  现已移出运行时目录、并入文档。
- `README.md`：页面数从「五个」改为「六个」，补着色器页一行。

## 6. 说明
- 1.1.6 的 EXE 在本轮调试期间已被就地覆盖，未留备份；需要时可从 tag `v1.1.6` 重编。
- `Assets/MyMPC_ui.lua` 本轮未改，生产里的 `MyMPC_ui.lua` 与新 EXE 内嵌版本仍是同一份。
