# MpvSettings 1.1.3 改动记录

> 1.1.3 收拢 2026-12-05 当天全部改动：
> OSC 媒体信息行（含音量右置、声道修正）、「显示更多信息」开关、HDR→SDR 提亮强度五档 + 独立卡片。
> 前两件是显示层，第三件真正改渲染参数，且只在 `mode=tonemap` + 系统 HDR 关闭 + HDR 片源时生效。
> 提亮默认「关」：缺键不静默改画。

## 一、OSC 媒体信息行
`osc.lua` 新增 `codec_short()` / `fmt_fps()` / `media_info_groups()` / `media_info_text()` /
`media_info_maxwidth()` / `media_info_tooltip()`，`user_opts` 加 `mediainfo = true`。

布局（左 → 右）：

```
AUD  SUB  H/W  HEVC 3840×2160 25fps AAC 2→2    ◀◀ ◀ ↺ ▶ ↻ ▶▶ ▶▶|    🔊 ──●  ⓘ  ⛶
```

- 音量整体右置：喇叭 `w-228`、滑块 `w-205…w-125`。喇叭中心早先写成 `w-203`，比滑块左边缘还靠右 2 单位，
  4K 下图标右半压住轨道左端约 11 单位；1280 窗口被轨道端点盖住看不出来，这是漏检的原因。
- `H/W` 从右侧挪到 AUD/SUB 之后，浅黄 `&HB8F2FF&`（fs14），信息行 fs15，比 AUD/SUB 的 fs18 小一号。
- 降级链：全量 → 去音频段 → 编码+分辨率 → 单段；`playresx<1000` 整行隐藏，音量条 ≥900、音量图标 ≥650。
- 声道必须读 `audio-out-params/channel-count`，不是 `audio-params`。实测 TrueHD 8ch 样本：
  `audio-params=8`、`audio-out-params=2`、`AO: [wasapi] stereo 2ch`，共享模式被系统混音器下混。
  另加 `mp.observe_property('audio-out-params','native', request_tick)`：AO 参数晚于首帧就绪，不加这条首绘一直挂旧值。
- `mediainfo=yes/no` 由设置程序写进 `script-opts\osc.conf`，键名受管；`OscConfFor()` 先清旧行再追加，避免同名键累积。

## 二、HDR→SDR 提亮强度（`tonemap_strength`）

### 为什么需要
SDR 桌面上 mpv 的 `target-peak` 是 `auto`。它不是固定 203——203 只是 SDR 白锚点
（`pl_color_sdr_white`），实际输出峰值取显示器报告值，再由 `hdr-compute-peak=yes` 按场景上浮
（本机实测 80 → 86 nit）。低照度镜头仍会被压死。样本A 同一帧：

| 输出设置 | 平均亮度 | p50 | 近黑≤16 | 饱和 |
|---|---|---|---|---|
| 原生 SDR 版（母版） | 76.9 | 61.3 | 9.71% | 17.2 |
| auto + bt.1886（动态 86） | 58.1 | 41.1 | **17.54%** | 22.1 |
| 203 + gamma2.2 | 61.6 | 45.1 | 12.21% | 17.4 |
| 100 + bt.1886 | 66.3 | 49.2 | 15.68% | 21.6 |
| **55 + gamma2.2** | **76.9** | 60.1 | 4.89% | 17.3 |

`target-peak` 越高画面越暗（上限越高，同一段内容被压进更小的相对区间）。`--tone-mapping-exposure`
在本构建**完全无效**：填 1 与填 10 输出逐字节相同。真正起作用的只有 `target-trc` 和 `target-peak`。

### 五档定义（写 `hdr-autoswitch.conf` 的 `tonemap_strength`）
| 界面标签 | target-trc | target-peak | 实测依据 | 样本A 1200s 平均亮度 |
|---|---|---|---|---|
| 关闭（默认） | 不设置 | 不设置（动态，实测 86） | 显示器峰值 + 场景自适应 | 58.1 |
| 0.5 | gamma2.2 | 100 | 提亮最少 | 见下表补测 |
| 0.6 | gamma2.2 | 70 | 暗场最接近官方 SDR | 73.8 |
| 0.8 | gamma2.2 | 55 | 强档，整体略过 | 76.9 |
| 1.0 | gamma2.2 | 40 | 极限 | 81.2 |

标签只保留「关闭（默认）」，其余四档纯数字，不带任何评价性括注。

**默认档位 = 关闭**（2026-12-05 拍板）。缺键时按 0 处理：提亮是个人口味，缺键不允许静默改画。
`tonemap_strength` 在 lua 内建默认、`hdr-autoswitch.conf` 实际值、MpvSettings 缺键回落三处必须一致，全为 0。

**别把「只抬暗部、白点不动」当成所有档位的性质。** 这句话只在 `target-peak` 不动、仅把
`target-trc` 从 bt.1886 换成 gamma2.2 时成立（样本B 3 秒片头 p99 246.2→246.1）。一旦同时把
`target-peak` 从 203 降到 100/70/55/40，整条曲线被压向亮端：暗部抬得最多，高光同样变亮并
更早饱和。0.5 档实测 p99 就已是 239→254，所以界面文案写「只修暗部」是错的，已删。
提亮的本质就是「把目标峰值压低」，代价是高光余量变小——这是人眼偏好，不是可计算的最优。

### 0.5 档补测（2026-12-05）
「gamma2.2 + 100nit」是另一份参数表里的「标准」档，先验证它和「关」不是一回事，再入表：

| 目标 | 平均亮度 | p50 | p99 | 近黑≤16 |
|---|---:|---:|---:|---:|
| 关（动态 86 + bt.1886） | 38.0 | 23 | 239 | 43.05% |
| 0.5（gamma2.2 + 100） | 53.6 | 40 | 254 | 37.10% |
| 0.6（gamma2.2 + 70） | 60.6 | 47 | 254 | 35.77% |

样本A 1200s，`screenshot window`，1920×1080 窗口，与上表不是同一环境，绝对数不可跨表比较；
只用来确认三点：0.5 与关明显不同（+15.6 平均亮度）、档位单调（38.0 → 53.6 → 60.6）、
0.5 的白点已经抬到 254。结论：任何降 `target-peak` 的档位都会推高白点，「只修暗部」的旧说法
全部作废——0.5 档也一样，只是抬得最少。

### 关闭档到底做了什么
「关闭」= 提亮函数直接 `return`，不设任何属性。此时生效的全部是 mpv.conf 的默认值：
`tone-mapping=clip`、`tone-mapping-spline-contrast=1.2`、`hdr-compute-peak=yes`、
`target-trc`/`target-peak` 均为 `auto`（203 只是 SDR 白锚点，实际峰值取显示器报告值
再按场景上浮，本机 80 → 86 nit）。

也就是说 **HDR→SDR 映射一直在做，关闭只表示「不加额外调参」**。203nit 是 BT.2408 的 HDR
参考白而不是 SDR 屏峰值，所以关闭档暗调片偏黑属于默认行为，不是 bug。

**实测（2026-12-05，关闭档，样本A 1200s，`--msg-level=vo/gpu-next=v`）：**

```
Dynamic tone map target: 86 nits (display 80 nits, exposure 0.934x, scene avg 17.3 nits)
float tm_e = /*dt_exposure_10000_0f_pl_color_sdr_white*/_4021;
```

- 显示器报告 80 nit，`hdr-compute-peak=yes` 按场景把目标动态抬到 **86 nit**，exposure 0.934。
  所以 203 只是 SDR 白锚点（`pl_color_sdr_white`），并不是输出峰值——输出峰值跟着显示器走。
- 这就是关闭档「观感基本对」的原因：它没用 203 直接压整片，只是暗部没有额外补偿。
- 与 FrankyRenderer 的差别不在参考白：它面板上「SDR 目标亮度」也是 203。差别在
  「HDR 目标峰值 = 0（自动）」+「色调映射函数 = 自动（元数据）」：目标峰值直接取显示器
  报告值、不做场景自适应上浮，再叠静态元数据滚降，所以更黑。
- 0.5 档反而丢掉了这层动态补偿：把峰值钉死在 100 再换 gamma2.2，暗部确实起来，但白点
  被推到 254，属于「用动态余量换亮度」。

### 第 7 秒对照官方 SDR 母版（2026-12-05 复核）
样本A 第 7 秒（宴会厅内景，官方 SDR 版由 MPC 截图 3832×1600；mpv 侧 1920×885，
按内容区统计，已裁黑边）：

| 设置 | mean | p50 | p90 | p99 | 近黑≤16 |
|---|---:|---:|---:|---:|---:|
| 官方 SDR 母版 | 42.4 | 38 | 74 | 158 | 23.67% |
| 关闭（默认） | **20.4** | 14 | 48 | 119 | **54.24%** |
| 0.5（gamma2.2 / 100） | 33.3 | 28 | 70 | 158 | 35.19% |
| 0.6（gamma2.2 / 70） | 39.4 | 34 | 82 | 184 | 31.45% |
| 0.8（gamma2.2 / 55） | 44.1 | 38 | 91 | 204 | 29.46% |

结论修正上一节的乐观判断：

- **关闭档在低照度内景里暗掉一半**（20.4 vs 42.4），近黑从 24% 涨到 54%。第 1200 秒那帧
  恰好是高亮外景，关闭档看着还行；换成暗场就露底。所以「关闭档基本还原 SDR」只对亮场成立。
- 0.6 整体最接近（39.4，-7%），但高光过冲（p99 184 vs 158）。
- 0.8 整体略过（+4%），p90/p99 明显偏高（91/204 vs 74/158）。
- 0.5 仍偏暗（33.3）。

没有哪一档能同时对上 mean 和 p99：固定峰值 + gamma2.2 的组合天生会「抬中间调顺带抬高光」，
这是曲线形状决定的，靠换档位调不平。

### 生效条件与互斥
- 只在 `mode=tonemap` **且** `system_hdr_is_on()==false` **且** `is_hdr_source()==true` 时设置属性；
  SDR 片源、HDR 屏直通、系统 HDR 常开三种情况一律 `restore_tonemap_boost()`。
- 中途手动开系统 HDR 会立即撤销，否则 gamma2.2 会污染 PQ 输出。
- `end-file` 同步撤销，不塞进 `restore_all` 的 1.5s 延迟里：播放列表切下一条时新文件的
  `video-params` 会先重新提亮，延迟恢复会把正在播的画面打回原样。
- 与旧「色调增强档位」（`inverse-tone-mapping`/`contrast`）互斥：那套只对 HDR 屏直通有意义，
  这套只对 SDR 目标有意义，`HdrModeIndex` 切到 tonemap 时旧档位归零，旧逻辑不变。

### 与 203 的关系
203 是 BT.2408 的 **HDR 参考白**（SDR 内容放进 HDR 容器时的锚点，libplacebo 的
`PL_COLOR_SDR_WHITE`），不是 SDR 显示器的峰值。方向相反：SDR→HDR 才用 203，HDR→SDR 用它只会更暗。
实测三次印证：203 比 100 暗 8 个平均亮度，比 55 暗 19。

### 与 FrankyRenderer 的参数差异

同一帧 样本A 1200s、1920×1080 窗口，mpv 侧穷举（`screenshot window`）：

| 设置 | mean | p50 | p90 | p99 | 近黑≤16 |
|---|---:|---:|---:|---:|---:|
| 关闭（clip，目标 86 动态） | 38.0 | 23 | 132 | 239 | 43.05% |
| clip + peak100 | 51.4 | 35 | 177 | 254 | 39.31% |
| mobius + peak100 | 50.5 | 36 | 174 | 248 | 38.69% |
| mobius + 目标自动(86) | 37.5 | 24 | 130 | 219 | 42.13% |
| mobius + peak80 | 54.5 | 41 | 186 | 250 | 37.86% |

两条结论：

1. **Mobius 本身不比 clip 暗**。同一目标峰 86 下只差 0.5（38.0 vs 37.5）；同一峰 100 下差 0.9。
   它动的是高光段：p99 从 239 降到 219，p90 几乎不变（132→130）。即「只压最亮的一小段」。
2. **亮度由 target-peak 决定，且反比**：86→38.0、100→51.4、80→54.5。峰值越低越亮。

所以 FrankyRenderer 里「SDR 目标亮度 100 + Mobius」在 mpv 的等价物（peak100 + mobius）是
mean 50.5，比关闭档亮 33%，不可能更黑。它更黑的唯一解释是该参数**不是峰值而是白点/参考白**：
203→100 等于把 SDR 白点的绝对亮度砍半，整片被压进更暗的一段。mpv 侧白点固定在 203
（`PL_COLOR_SDR_WHITE`），没有对应开关，只有 target-peak，两者方向相反——这就是反直觉的来源。

「只有样本D能看」也由此解释：那部片本身极暗，低白点把它救回来；样本A / 样本C
相对亮，同一个低白点就把它们压闷了。

文件里有两个同名 `[Settings]` 段，后出现的生效：

```
HDRMode=2          # 映射为 SDR
HDRNits=0.0        # 0 = 自动，取 Windows 报告的显示器峰值
SDRNits=100.0      # 默认段里是 203.0；用户改成 100
ToneMapping=5      # Mobius；默认段里是 0
HdrSdrGammaCurve=0
PeakDetect=1 / PeakPercentile=100.0 / PeakSmoothing=20.0
```

UI 自己的注释写明：`SDRNits` = 「HDR→SDR 色调映射的目标亮度，以及 HDR 输出中的 SDR 参考白」。
它是**目标白点**，不是 mpv 的 `target-peak`（输出峰值上限）。两者在数学上不等价：白点是
tone mapping 曲线的归一化锚点，锚点越低，曲线在低亮度就开始滚降，中间调被压得更狠；
mpv 的 target-peak 只是把上限压低，反而整体变亮。实测更黑与你看到的观感一致，方向不用怀疑。

`ToneMapping=5`（Mobius）只改高光滚降的形状，不负责整体亮度（mpv 侧实测同目标下与 clip 差 <2%）。
所以那套参数里，100 是主因，Mobius 是次因。想接近官方 SDR 应走 0.6 档，不要照搬这套。

#### 同名参数语义对照（争论的源头之一）

|---|---|---|---|
| mpv / libplacebo | `target-peak` | 输出峰值上限 | **变亮**（曲线被压向亮端） |
| MPC Video Renderer | `SDR display nits` | 色调映射的目标亮度 | **变亮**（用户实测 100 比 200 亮） |
| FrankyRenderer | `SDRNits` | HDR→SDR 的参考白（归一化锚点） | **变暗**（203→100 等于白点砍半） |

前两个同向，第三个反向。三个程序都叫「SDR / nits」，含义却分两类，把三套教程混着照抄必然
得到互相矛盾的结论——这跟「有没有正解」是两件事：语义混用是能查清的，SDR 屏上 HDR→SDR
的取舍是查不清的（每部片的高光占比不同，人眼偏好也不同）。
- `--apply-patch={"HdrSdrIndex":1}` → `0 -> 0.5`，`{"HdrSdrIndex":4}` → `0 -> 1.0`，索引与档位对齐。
- 版式：提亮强度从「HDR 与色调映射」卡移出，独立成「SDR 屏 · HDR 转 SDR」卡，插在
  「HDR 与色调映射」与「NVIDIA RTX 视频增强」之间；卡内加一行「适用场景」说明。原因：原卡片
  整组都是「HDR 开启 / 直通显示器」的设置，混在一起会被当成 HDR 屏的调法。

只有「关闭」是推荐项：它不设任何属性，由 mpv 按显示器报告峰值做色调映射并随场景自适应，
能跟着片源自动调整，不依赖片源类型、也不依赖显示器规格。0.5–1.0 是手动固定
`target-peak` 再叠加提亮，同一档在不同片源、不同显示器上结果可能相反（第 7 秒暗场实测：
关闭档 mean 20.4，官方 SDR 母版 42.4；但 1200s 亮场关闭档又接近母版），所以界面文案
**不做任何推荐、不标「常用 / 标准」**，只提示「请自行对比测试」。

一句话：**SDR 屏这条线没有正解，HDR 屏的色调修复才是刚需。**

- SDR 屏上第一选择是**直接播 SDR 版片源**，不是拿 HDR 源转。转了就是拿动态余量换亮度，
  必定在某类镜头（亮场或暗场）上偏离母版，第 7 秒暗场与 1200s 亮场的实测已经各偏一次。
- 所以「SDR 屏 · HDR 转 SDR」整张卡降级为**个人偏好开关**：默认关、不做推荐、
  界面上直接写明「SDR 屏优先播 SDR 版；HDR→SDR 不存在公认最优解」。它不再承担「还原母版」的职责。
- HDR 屏走直通时，`tone-mapping` 从 `clip` 换到 `spline` 的那套「色调修复」才是真正要调的——
  那条线上显示器是目标峰值，没有「白点该定多少」的自由度，参数少、结果可复现。

## 三、落点
| 文件 | 改动 |
|---|---|
| `scripts\hdr-autoswitch.lua` | `tonemap_strength` 选项、五档表、`apply/restore_tonemap_boost()`、`evaluate()` 集成、`hdr-status` 增一行 |
| `script-opts\hdr-autoswitch.conf` | 追加 `tonemap_strength=0`（默认关） |
| `Models\SettingsDraft.cs` | `HdrSdrLabels/Values`、`HdrSdrIndex/Custom/Options`、`HdrSdrInteractive`（= `ToneLockedBySdr`）、反推、恢复默认 |
| `Models\WritePlan.cs` | `ManagedProps` 登记 `HdrSdrIndex`、`HdrSdrCustom` |
| `Services\WritePlanBuilder.cs` | `Put(HdrLabel, …, "tonemap_strength", …)`，与 HDR 模式四键同文件不同键 |
| `Views\VideoView.xaml` | 新增独立卡片「SDR 屏 · HDR 转 SDR」，内含「HDR→SDR 提亮强度」下拉 + 「适用场景」说明 |

## 四、验证
- 五档逐一实跑，`[hdr-autoswitch] HDR->SDR 提亮 x：target-trc=gamma2.2, target-peak=y` 日志与实际像素一致；
  样本A 0.8 档与原生 SDR 版统计完全对齐（76.9 / 60.1 / 4.89% / 17.3）。
- 写盘链路用 `--config-dir` 指向副本 + `--apply-patch={"HdrSdrIndex":3}` + `--apply-only` 跑通：
  `script-opts\hdr-autoswitch.conf · tonemap_strength 0 → 1.0`，1 文件 1 键，`Success=true`。
- 默认态验证：conf 为 `tonemap_strength=0` 时 `--plan-only --dump-plan` 无该键条目（默认关不产生 diff）；
  `--apply-patch={"HdrSdrIndex":2}` 得 `0 -> 0.8`。
- 生产配置运行：选 0.6 档时日志 `提亮 0.6：target-peak=70`，截图落在 1200s，画面正常。
- 界面确认「画面」页下拉为 `关闭（默认）` / `0.5` / `0.6` / `0.8` / `1.0`（截图 `画面页_档位_1.1.3.png`）；
  HDR 模式为「HDR 转 SDR」时另一档位置灰。

- `--apply-patch={"HdrSdrIndex":1}` → `0 -> 0.5`，`{"HdrSdrIndex":4}` → `0 -> 1.0`，索引与档位对齐。
- 版式：提亮强度从「HDR 与色调映射」卡移出，独立成「SDR 屏 · HDR 转 SDR」卡，插在
  「HDR 与色调映射」与「NVIDIA RTX 视频增强」之间；卡内加一行「适用场景」说明。原因：原卡片
  整组都是「HDR 开启 / 直通显示器」的设置，混在一起会被当成 HDR 屏的调法。

## 五、坑与注意
- **不要用 `screenshot video` 取帧验证色调映射**：gpu-next 这条路径不经过 tone mapping，不同参数出来逐字节相同。
  用 `screenshot window`（或直接看屏幕）。
- 备份文件不能留在 `portable_config\scripts\`，mpv 会把 `*.bak_*` 当脚本加载并报 `Can't load unknown script`。
- `target-peak` 运行时属性读出恒为 `auto`，真实数值只能靠像素反推，别指望 `mpv --term-playing-msg` 读到数字。
- 测试临时配置必须显式带 `sws-allow-zimg=no`，漏写 4K 片源直接 0xC0000005。

## 六、未做
- 不做平滑插值，非档位值向下取最近档：`0.1–0.4` 落「关」，`0.5–0.59` 落 0.5，`0.6–0.79` 落 0.6，
  `0.8–0.99` 落 0.8。要连续可调得改成数值输入。
- `1.0` 档对高亮片会明显发灰（样本B 3s：平均 62.2→84.2，近黑 1.76%→0.16%），属于按片源手动选，不做自动判定。

