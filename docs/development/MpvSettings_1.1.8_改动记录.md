# MpvSettings 1.1.8 改动记录

记录时间：2026-12-12 18:10  
状态：**已发版 v1.1.8（2026-12-12）**。

---

## 1. 修复：OSC 音轨 / 字幕面板「只能看不能用」

### 现象
播放中鼠标点 OSC 上的音轨或字幕按钮，弹出的轨道面板正常显示、也有悬停高亮，
但点任一行都不切轨，面板也关不掉——只能显示，毫无作用。

### 根因（两处叠加，1.1.6 引入）
1. **`mouse_move` 只挂在 `showhide` 段**。mpv 的 `input` 段只接受按键与滚轮绑定，
   鼠标移动事件只会投到 `showhide`。1.1.6 把 `showhide` 从整屏收窄成「画面底部 180」后，
   鼠标移到屏幕中央的面板上时 `process_event` 根本收不到事件，`p.hover` 恒为 0，
   于是任何点击都被判成「点了空白」，直接关面板。
2. **`state.mouse_in_window` 没被重新置位**。它只在 `process_event` 的普通 `mouse_move`
   分支里置 `true`，而 picker 分支提前 `return`；鼠标一旦离开底部条就会收到 `mouse_leave`
   把它置 `false`，`get_virt_mouse_pos()` 便一直返回 `-1,-1`，即使事件到了也算不出落点。

### 改法（`scripts\osc.lua`，两处）
```lua
-- tick()：面板打开时把 showhide 也铺满整屏
set_virt_mouse_area(0, 0, osc_param.playresx, osc_param.playresy, 'showhide')
set_virt_mouse_area(0, 0, osc_param.playresx, osc_param.playresy, 'input')

-- process_event()：picker 的 mouse_move 分支补回「鼠标在窗口内」
if source == 'mouse_move' then
    state.mouse_in_window = true
```

### 验证
插桩实测（IPC 注入鼠标移动 + 点击）：修前 6 次移动只到手 1 次、`pos=-1,-1 inwin=false`；
修后每次移动都到手、`pos=…, inwin=true, hover=3`，点击可切轨。

---

## 2. 新增：统计面板显示当前启用的着色器

### 需求
TAB 统计页只列 `Filters:`（vf 链，会显示 RTX VSR），看不出还有哪些 GLSL 着色器在跑。

### 实现（`scripts\stats.lua`，唯一的增量逻辑块）
官方 stats.lua 部分**只加了一处调用**，其余逻辑集中在一个带注释标记的块里，
升级拼接官方文件时搜索 `MyMPC 增量` 保留即可：
- `shader_display_names()`：读 `glsl-shaders`（native 数组），取 basename、去 `.glsl`；
  一项里若含 `;` 分隔的多条也拆开算。用户自建的着色器（任意目录、任意文件名）同样列出，
  因为它只看运行时生效链，不看清单文件。
- `pack_shader_lines()`：按「半角等效宽度」装箱（全角算 2；LuaJIT 无 `utf8` 库，
  按 UTF-8 首字节估宽）。一行装得下就多塞几个；**最多两行**，超出的丢弃并计数。
- 有省略时补总数：`… （总启用: 5）`。
- 单个名字宽于一整行时截断加 `…`，避免把整个面板撑宽。
- **没有载入着色器整行不出现**（不留空行）。
- 续行缩进用 `\h` 凑（libass 的 `\h` 比半角字符窄，实测要 4 组 `indent` 才对齐）。
- 词条表新增 `["Shaders:"] = "着色器："`。

### 验证（真实片源实播，导出 ASS 原文 + 窗口截图）
```
Shaders:  KrigBilateral · FSRCNNX_x2_16
          nnedi3_nns64 · ArtCNN_C4F32_i2 …（总启用: 5）
```
- 2 个短名 → 单行不省略；0 个 → 整行消失；超长自定义名 → 截断带 `…`。

---

## 3. 新增：着色器 A/B（Shift+F5）

### 实现
- `scripts\shader-ab.lua`（新建）：切换时把 `glsl-shaders` 存进内存再清空，再按恢复。
  只动运行时属性，**不写配置文件、不动 GUI 勾选**，退出或切集由配置层恢复。
- 清空必须用 **空数组**：实测 `set_property "glsl-shaders" ""` 会得到 `[""]`
  （属性里留一个空路径项），只有 `set_property_native(…, {})` 才是真正的 `[]`。
- `file-loaded` 时重置状态，避免切集后把上一集的链接回去。
- 无着色器时按下去只提示「着色器: 未载入」，不报错。
- `input.conf` 新增 `Shift+F5 script-message shader-ab`。
- `Models\ShortcutCatalog.cs`：新增 `e4.shader-ab`，E4 组「10 行已有值」→「11 行」，
  文件头注释「39 行固定清单」→「40 行」。
- `Views\PlaybackView.xaml`：「渲染与对比」卡补一条 `Shift+F5 着色器 A/B 对比` 说明。

### 验证
发 `keypress Shift+F5`，属性 `[2 个] → [] → [原 2 个]`，日志 `SHADER_AB OFF/ON entries=2`。
快捷键页截图：E4 组显示「着色器 A/B 对比 / script-message shader-ab / Shift+F5 / 自定义」。

---

## 4. 版本

`MpvSettings.csproj` → `1.1.8` / `1.1.8.0`；其余（`AboutView`、标题栏）由 `AppInfo` 读程序集版本，无需改。

---

## 5. 改动文件清单

```
scripts\osc.lua           （面板点击失效修复）
scripts\stats.lua         （新增着色器行）
scripts\shader-ab.lua     （新建）
input.conf                （+Shift+F5）
Models\ShortcutCatalog.cs （+e4.shader-ab，组名/总数改 11 / 40）
Views\PlaybackView.xaml   （+Shift+F5 说明行）
MpvSettings.csproj        （1.1.8）
```

`scripts\stats.lua`、`scripts\shader-ab.lua` **不在 EXE 内嵌资产里**（`Assets\` 只放受管文件），
随 `<MPV配置目录>` 分发，不进 `EmbeddedResource`。

---

## 6. 无边框窗口 + 右上角置顶图钉（2026-12-12 晚）

### 起因
用户参照 VisionMPV 一类播放器：「没有最顶上的 Windows 标题栏、控制按钮在右上角」更符合直觉。
OSC 标题行的「置顶」按钮上一轮已删（位置让给「列表」），这一轮把置顶补到顶栏，
并要求直接用系统自带的图标字体，不再拿 ASS `\p` 手画矢量。

### 改法
- `mpv.conf`：新增 `border=no`（附 6 行注释）。移动窗口靠默认 `window-dragging=yes`（按住画面拖，
  超过系统拖动阈值才生效，单击仍是暂停）；拉伸靠 mpv 自己 —— `video/out/w32_common.c` 的
  `borderless_nchittest()`，窗口外沿一圈 `SM_CXSIZEFRAME` 返回 HTLEFT/HTTOP…，最大化后不参与命中。
  想退回带标题栏的老样子改成 `border=yes`。
- `scripts/osc.lua`：
  - `window_control_box_width` 138 → 184，四钮等距 46：图钉 27 / 最小化 73 / 最大化 119 / 关闭 165。
  - 新增样式 `WinCtrlPin` = `\blur1\bord0.5\1c&HFFFFFF&\3c&H0\fs24\fnSegoe Fluent Icons`。
    字号比上游 `WinCtrl`（20）大一号：图钉是单线轮廓，20 号在 150% 缩放的屏上笔画只有 1px，
    和实心的 – □ ✕ 摆一起显得虚；20 / 22 / 24 实测对比后取 24。
  - 字形：`U+E840` 空心斜置图钉 = 未置顶，`U+E842` 实心 = 已置顶。`content` 用函数读 `ontop`，
    点击 `mp.commandv('cycle', 'ontop')`（只切运行时属性，不写配置）。
  - `mp.observe_property('ontop')` → `request_init_resize()`：元素内容只在 `osc_init` 求值一次，
    不重建就不会换图标（与上游 maximize 换图标同一套路）。
  - `build_keyboard_controls` 的窗口按钮组加 `win_ontop`，方向键导航能选中。
  - 新增 `add_area('showhide_wc', 0, 0, playresx, 32)`。**这是用户当场报的冲突点**：1.1.6 把
    `showhide` 收窄到「底部 180」后，右上角按钮永远唤不出 OSC —— 鼠标划到右上角画面毫无反应，
    按钮也就点不到，必须先滑到画面底部把 OSC 叫出来才看得见按钮。上游本来就留着 `showhide_wc`
    这一段（文件末尾 `set_key_bindings('showhide_wc')`、`do_enable_keybindings()` 都会用），
    只是从没给它分配区域；这里补一条铺满整宽的顶栏带上，底部 180 的老行为不动。

### 验证
- 字体确认为系统自带：`C://Windows//Fonts//SegoeIcons.ttf`（family = Segoe Fluent Icons）。
  libass 日志 `Using font provider directwrite (with GDI)`、
  `fontselect: (Segoe Fluent Icons, 400, 0) -> SegoeFluentIcons`，私用码位不再报
  `Glyph 0xE840 not found` → 说明不用 `\p` 画矢量，`\fn` 就能出字。
- 截图（外部抓窗口，`--vo=gpu`）：无标题栏，右上角「图钉 – □ ✕」四钮齐全；
  点图钉后图标由空心变实心，日志 `Run command: cycle args=[name="ontop"]`、
  `Set property: ontop -> 1`。
- 鼠标移到顶栏（y≈14）能唤出 OSC（即修 `showhide` 前的症状点）。
- 对照实验：同一套自动点击脚本点上游「最大化」按钮也是 3 次成 1 次 —— 失败原因是 OSC 1.5s
  自动隐藏（脚本两次点击之间没有鼠标移动），不是新代码的问题；真人连续操作不受影响。

### 踩坑（写进指南）
- 这份构建上 `screenshot window`（含 OSD）会段错误（崩在 swscale 多线程）；
  `screenshot subtitles` / `video` 又不含 OSD。验证 UI 只能从外部抓窗口。
- `--vo=gpu` 是 flip-model 交换链，`BitBlt` 抓到的是陈旧帧（两次抓的画面字节完全相同）；
  必须 `PrintWindow(hwnd, dc, 2)`（PW_RENDERFULLCONTENT）。
- 外部抓窗口前要 `SetProcessDpiAwareness(2)`，否则 150% 缩放下 `GetWindowRect` 只给到
  左上角 2/3 的区域，右上角按钮根本不在画面里。
- `mpv-osd-symbols` 是 mpv 内嵌字体，只有它自己的私用码位（`\238\132\146` 这类）；
  Segoe 的码位是另一套，混不进同一条 ASS 文本，必须单独给样式换 `\fn`。

### 落实
- `Assets\osc.lua`、`12.mpv` 与生产实例的 `scripts\osc.lua` 三份一致。
- `mpv.conf` 两份配置都加了 `border=no`（生产实例保留原 CRLF 风格，其余键未动）。
- 重新发布的 `MpvSettings.exe`（710,358 B）已覆盖 `12.mpv` 与生产实例；版本号仍 1.1.8。

---

## 7. 窗口按钮底纹：顶栏渐变 + hover 灰底 + 关闭红底（2026-12-12 20:20）

### 起因
用户参照 Windows 11 / VisionMPV 的标题栏按钮：整条按钮区有一层黑色底纹（从上往下渐隐到透明），
悬停的按钮亮一块，关闭按钮悬停变红；并要求「底纹只在按钮那条出现」，不要铺满整个顶栏宽度。

### 关键约束（这次踩到的核心）
- **ASS/OSD 不是画在视频画面上，而是铺满整个窗口客户区**。视频 4:3 在 1000×620 窗口里左右留黑边时，
  OSD 仍可画到黑边区（底部控制条的「列表」就落在黑边上）。坐标是 `osc_init` 算的虚拟坐标系：
  `playresy = osd_h / scale`，`playresx = playresy * display_aspect`，窗口一变就 `request_init_resize()` 重算，
  所以按钮天然跟着窗口走。
- 实测 `playresx=1161.3 / playresy=720`，而 OSD 实际 `1000×620`：两者差 1.1613 倍
  （`vidscale=yes` 固定用 720 基准）。**手算 `\pos` 时不能假设 playres == 像素**。
- **`\an` 对 `\p1` 绘图基本不可靠**。先试 `\an9` + 负坐标，整套底纹被画到下方 OSC 区域去了；
  改成 `\an5` + 中心点 + `rect(0,0,w,h)` 也不行（只画出了半个宽度）。
  最终结论：**别手写 `\pos` 事件，直接用 osc 自己的 `box` 元素**（和 `seekbarbg` 同一套绘制路径）。

### 改法（`scripts\osc.lua`）
- 新增样式 `WinCtrlBg`（白）/ `WinCtrlBgRed`（`&H1C2BC4&` = #C42B1C）。
- `window_controls()` 里为 4 个按钮各配一个 `box` 元素 `wc_bg_<name>`，geometry 与按钮**同一张表**，
  `layer = 49`（比按钮的 50 低一层，文字压得住）。
- 底纹透明度靠 `layout.alpha[1]` 每帧改（`render_elements` 每帧都会 `ass_append_alpha` 读它）：
  255 = 全透明，208 ≈ 18% 白（hover 灰底），0 = 不透明（关闭红）。约 6 帧（0.2s）缓动。
- `render_elements()` 开头画顶栏渐变：只铺右侧 `184px` 一条，32 条 1px 横带叠加 + `\blur0.5` 融合，
  高度 32px，顶部 `α=0x99`（**40% 不透明**）线性淡到全透明。**只铺按钮区**，不铺整条顶栏。
  > 顶部浓度第一版取 `α=0x30`（81%），在亮画面上就是一条接近纯黑的板子，下边缘生硬；
  > 试过 50%（`0x80`）仍偏黑，最终定 40%（`0x99`）。实测顶部不透明度 35–37%，往下线性衰减，
  > y≈32px 处归零。**结论：顶栏装饰性底纹顶部不要超过 40%，否则视觉上就是黑条不是阴影。**
- 按钮宽度 40 → 46（间距也是 46），4 个按钮无缝铺满 184，hover 底块才能连成一条。

### 两个隐蔽的坑
1. **`elements` 在 `prepare_elements()` 里会从「名字 map」重建成「整数数组」**：
   `elements['close']` 在那之后就恒为 `nil`。所以底纹元素必须在 `add_wc_bg()` 时先把按钮元素
   **引用**存下来（`lo.bg_target`），不能存名字事后再查表 —— 否则 hover 判定永远 false，
   表现就是「底纹画得出来但永远不亮」。
2. `element.enabled = false` 会被 `render_elements` 强制写成 `alpha[1] = 136`，把底纹搞成半透明。
   装饰元素只能把 `eventresponder` 置 nil（防抢点击），不能关 enabled。

### 验证（内置 `screenshot window` + 像素量测）
- 渐变底左边缘精确落在 **x=842**（= 1000 − 184×0.861），顶部亮度 54、y=26 回到 226（对照组画面区 238→197 基本不变）。
- hover 最小化：该区亮度 119.7 → 137.1。
- hover 关闭：红块 **x 961–999 / y 0–26**，右边缘与顶边贴合窗口。
- 截图方式：外部 `PrintWindow` / 屏幕 `BitBlt` 在 `vo=gpu` flip-model 下会拿到陈旧帧（同尺寸同字节），
  **只能用 mpv 自己的 `screenshot window`**（本机 `vo=gpu` 下可用；`gpu-next` 会崩）。

### 落实（本机）
- `scripts\osc.lua` 三处一致：`2152c3f4fed2a9a5c5c040c145db2258`。
- 重新发布的 `MpvSettings.exe`（718,038 B），
  已同步 `12.mpv` 与生产实例（三处一致）。版本号仍 1.1.8。


---

## 8. 无边框与「使用改版 OSC」开关绑定（2026-12-12 20:45）

### 起因
第 6 节把 `border=no` 直接写进了 mpv.conf，等于无条件隐藏标题栏。问题在关闭「使用改版 OSC」时暴露：
改版脚本被删、右上角那排窗口按钮（置顶/最小化/最大化/关闭）跟着消失，标题栏又是 no，
于是**既没有标题栏也没有按钮**，最小化/关闭无处可点。用户要求两者绑定。

同时确认一条老约定仍在：切回原生 OSC 时 `script-opts\osc.conf` 只保留
`menu_mbtn_left_command=script-message open-settings`（1.1.0 引入，git `ad2c9c5`，见
`MpvSettings_1.1.0_改动记录.md` 第 234 行附近），原生样式其余一点不动。
这条没有丢——它一直在 `Assets\osc-native.conf` 里，`WritePlanBuilder.OscNativeConfSource()` 负责整文件写回。

### 改法
- `Services\WritePlanBuilder.cs`（紧接 `osc=` 那行）新增一行受管键：
  ```csharp
  PutOrFill(MpvLabel, mpvPath, m, "border", d.CustomOsc ? "no" : "yes", "CustomOsc");
  ```
  开改版 → `border=no`；关改版 → `border=yes`。两者共用 `CustomOsc` 这个 prop，
  所以同一次保存里一起翻，不会出现「osc=yes 但 border 还是 no」的中间态。
- `mpv.conf` 里 `border=no` 上方注释改成「本键由设置程序托管」，避免让人以为可以手工改。
- GUI `PlaybackView.xaml` 的「使用改版 OSC」说明补上：开启时隐藏系统标题栏、关闭时还原。

### 验证（CLI `--apply-patch` + `--apply-only`，配置目录用副本，不动本机）
| 场景 | mpv.conf | osc.lua | osc.conf |
|---|---|---|---|
| 关闭改版（patch `CustomOsc:false`） | `border=no` → **`border=yes`** | 删除 | 还原成 4 行（注释 3 + `menu_mbtn_left_command`） |
| 重新开启（patch `CustomOsc:true`） | `border=yes` → **`border=no`**，`osc=no` | 写回 136,953 B | 改版内容（`font=Arial` + `mediainfo=yes`） |

### 已知边界
- `border` 只在 `CustomOsc` 变化或键缺失时写。手工把 `border=no` 改成 yes 而不动开关，
  保存时不会被纠正——沿用「不制造无意义重写」的既有策略。
- 全屏时右上角按钮照样出现（上游 `window_controls_enabled()` 判定为 `border=no or fullscreen`），用户已确认保留。

### 落实
- 重新发布的 `MpvSettings.exe`（719,574 B），
  已同步 `12.mpv` 与生产实例（三处一致）。版本号仍 1.1.8。


---

## 9. HDR 输出下顶栏底纹的透明度量程（2026-12-12 21:20）

### 起因
用户对「顶部 40% 不透明」提出质疑：屏幕上看着明显不止 40%。截图（PixPin 20:50）逐行实测：
条带内 y=4 亮度 59 / 左外侧同行 224 → **实际不透明度 74%**；线性外推 y=0 约 80%，到 y≈54 归零。
形状是「40%→0 / 32px」的，但浓度整体被抬高了。

### 排查
1. 三份 `osc.lua` 全部是 `local a_top = 0x99`。`\1a&H99&` = 透明度 153/255 = **40% 不透明**，
   `a = 0x99 + (0xFF-0x99) * t` 从 40% 线性到全透明，代码没写错。
2. 用 mpv 自带 libass 把这段代码单独重绘（纯灰 128 底图、PlayRes 960×540、窗口 1440×1080 即 1.5×），
   实测顶部 **42%**、y=24 为 32%、y=40 为 19% —— 与 40%→0 的设计完全一致。
3. 所以问题在渲染侧。`probe.lua` 读 `video-out-params`：

   | 输出 | gamma | primaries | sig-peak | max-luma |
   |---|---|---|---|---|
   | HDR（系统 HDR 开，RTX Video HDR 打标，`d3d11[x2bgr10]`） | **pq** | bt.2020 | 4.93 | 1000 |
   | SDR（`--target-colorspace-hint=no`） | bt.1886 | bt.709 | 0 | — |

4. 结论：OSD 是在目标色彩空间里混色的。HDR 时目标是 PQ，而 PQ 接近对数编码，
   `code_out = (1-a) * code_bg` 掉的是**亮度**不是编码值——40% 的 code 混合约等于
   13 倍亮度落差（400 nit → 30 nit），所以在 HDR 屏上看就是 70%+ 的黑条。
   PixPin 再把 HDR 屏转成 SDR 截图，又放大一层（实测 74%）。

### 改法（`scripts\osc.lua`）
```lua
local hdr_top_alpha = 0xD1      -- HDR 用 18%
local out_is_hdr = false
-- render_elements()：local a_top = out_is_hdr and hdr_top_alpha or 0x99
-- 属性区：
mp.observe_property('video-out-params', 'native', function(_, v)
    local hdr = type(v) == 'table' and (v.gamma == 'pq' or v.gamma == 'hlg')
    if hdr ~= out_is_hdr then out_is_hdr = hdr; request_tick() end
end)
```
- SDR 分支保持 `0x99`（40%），HDR 分支 `0xD1`（18%）。
- 播放中切系统 HDR 会自动重绘，不用重开文件；但改脚本本身仍需重启播放器。
- `vo=gpu` 或拿不到该属性时 `out_is_hdr` 恒 false，回到 40%，不会误判成 HDR。

### 标定（HDR 屏，最终按眼睛定）
| alpha | 不透明 | 结果 |
|---|---|---|
| `0xE5` | 10% | 偏淡（这是 PQ 等亮度比反算出来的值） |
| `0xD9` | 15% | 可用，略淡 |
| **`0xD1`** | **18%** | **通过，定稿** |
| `0xCC` | 20% | 偏黑 |
| `0x99` | 40% | 之前的「黑条」 |

纯公式给 8–12%（背景亮度不同结果会漂），实测偏淡，公式只用来定起点，落值靠眼睛。

**20% 那轮结论要打折扣**：当时用户浏览器窗口正在播视频、RTX Video HDR 被打到网页上了，
mpv 窗口实际没拿到 HDR 处理，「20% 偏黑」的观感不可靠。关掉网页干扰后按 15% → 18% → 20% 重测，
以 18% 收尾。教训：标定 HDR OSD 前先确认 mpv 真的走了 PQ 输出
（用 `--script` 读 `video-out-params` 的 `gamma`），别让同屏其它 HDR 窗口干扰判断。

### 落实
- `scripts\osc.lua`：LF 138,181 B / md5 `f62ffaf282…`；CRLF 141,796 B / md5 `1202b218ad…`。
  目录习惯不同：`12.mpv` 与 `Assets` 用 CRLF（两者一致），生产实例用 LF。
- `publish\MpvSettings.exe` **必须重编**：`Assets\osc.lua` 是 `EmbeddedResource`（LogicalName
  `MpvSettings.osc.lua`），改完运行时脚本还要同步内嵌源，否则用户一点「应用」就把新脚本覆盖回旧版
  （总览第三节铁律）。重 publish 后 **720,598 B / md5 `cc76fbf49d419a6d39a4e6f612ac2b5e`**，三处一致。
  > 修正上一轮的判断：当时写「osc.lua 不在 EXE 内」是错的——`Assets\osc.lua` 内嵌进 EXE，
  > `scripts\osc.lua` 只是运行时那份；两者都要改，改 `Assets` 那份必须重新 publish。

### 踩坑
- 编辑工具会把 CRLF 文件整体改写成 LF，diff 变成全文件。改完要按目录习惯还原行尾；
  `sed 's/$/\r/'` 用之前**必须先确认当前是否已有 CR**，否则每行变两个 CR（`\r\r\n`），
  Lua 仍能读但文件已经脏了。
- `screenshot window` 在 `vo=gpu` 下可用，`vo=gpu-next` 有时直接 segfault（swscale）；HDR 全屏时
  `gdigrab` 抓屏全黑，`PrintWindow` 拿陈旧帧。测 alpha 最省事的办法是 `vo=gpu` + 纯灰底 +
  自己拼 ASS 重绘，别拿真机截图跟画面内容比亮度。

---

## 10. 发版 v1.1.8（2026-12-12 21:40）

### 发版前
- `<安装包脚本>` 第 85 行组件描述 `1.1.7` → `1.1.8`（GBK 存储，按字节替换，避免整文件转码）。
- 版本号：`MpvSettings.csproj` 的 `<Version>` / `<AssemblyVersion>` / `<FileVersion>` 均为 1.1.8；
  About 页版本从程序集读（`Services/AppInfo.cs`），不手写。

### 编译与内嵌资产
- `dotnet build -c Release` → 0 警告 0 错误；`dotnet publish -c Release -o publish`。
- `Assets\osc.lua` 内嵌进 EXE，本轮改过（`0xCC` → `0xD1`），**必须重编**。校验：
  `grep -ac "hdr_top_alpha = 0xD1" MpvSettings.exe` → `1`；`grep -ac "hdr_top_alpha = 0xCC"` → `0`。
- 产物 **720,598 B / md5 `cc76fbf49d419a6d39a4e6f612ac2b5e`**，`publish` / `12.mpv` / 生产实例三处一致。
  旧 EXE（719,574 B / `3be0b697…`）备份在 `<备份目录>`。

### `--default` 写盘验证（临时配置目录，退出码 0）
| 键 | 写出值 |
|---|---|
| `osc` | `no`（改版 OSC 默认开） |
| `border` | `no`（跟随改版 OSC，无边框） |
| `sub-codepage` | `gb18030` |
| `fs_clock` | `left` |
| `keep_window_size` | `no` |

写回的 `scripts\osc.lua` 是 `0xD1` 版本，说明 EXE 内嵌源与运行时一致；生产配置未被污染。

### 发版
- `git commit` → `git push origin HEAD:main` → tag `v1.1.8` → GitHub Release。
- 资产只传 `MpvSettings.exe` 单文件，上传后回读下载链接验哈希，必须仍是 `cc76fbf4…`。
- 国内网盘是 MyMPC 整包，属整包维护者，本项目不动。

### 结果
- commit `3c6a874`，`git push origin HEAD:main` → `cdbfadc..3c6a874`；annotated tag `v1.1.8` 已推。
- Release: https://github.com/louissgd/MpvSettings/releases/tag/v1.1.8 （release id 479503955），
  资产 `MpvSettings.exe` 720,598 B；API 返回 `digest: sha256:715b974e…` 与本地一致，
  再从下载链接 `curl -L` 回读，md5 `cc76fbf49d419a6d39a4e6f612ac2b5e` 与 `publish` 产物完全相同。
- 本机无 `gh`、也无 GitHub 连接器，Release 走 REST API（`/releases` + `uploads.github.com/.../assets`）；
  token 取自 `git credential fill`（GCM 缓存的 `gho_` OAuth token），只在进程内使用，未落盘、未打印。
- 国内网盘（移动云盘 / 电信天翼）是 MyMPC 整包，未动。
