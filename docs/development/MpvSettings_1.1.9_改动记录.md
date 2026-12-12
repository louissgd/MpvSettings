# MpvSettings 1.1.9 改动记录

记录时间：2026-12-13 00:15  
状态：**已发版 v1.1.9（2026-12-13）**。

---

## 0. 起因：4:2:2 片源「显示硬解但画面卡」

`<测试片名>`
（HEVC Rext 4:2:2 10bit / 3840×2160 / 50fps / 32.6 Mb/s）在系统 HDR 下播放极卡，MPC-HC + LAV 不卡。

实测数据（生产配置 + 每秒属性采样）：

| 指标 | 值 | 含义 |
|---|---|---|
| `hwdec-current` | `nvdec-copy` | 422 无法走 d3d11va，回拷到系统内存 |
| `pixelformat` | `p210` | 10bit 4:2:2 |
| `decoder-frame-drop-count` | 0 | **解码器一帧没丢** |
| `frame-drop-count` | 每秒 +15 | 全丢在呈现端 |
| 日志 | `Timed frames shown N vsyncs late, dropping one to drain the queue` | 呈现排队溢出 |

### 根因

MyMPC 的 RTX HDR 实现是 `vf=d3d11vpp:nvidia-true-hdr`，挂在 **mpv 滤镜链**里。
`nvdec-copy` 的帧在系统内存（4K 422 10bit 每帧 33 MB），挂上去等于每帧整帧上传成
D3D11 纹理 → 视频处理器转换 → 再交回 VO。50fps 双向约 3.3 GB/s，GPU 视频处理器被压满。

4:2:0 走 `d3d11va` 零拷贝，帧本来就在显存，这层几乎免费，所以平时看不出来。

### 排除项（都不是原因）

- **不是新构建回归**：换回旧 exe `v0.42.0-94`（备份 `<备份目录>\mpv_prod_old.exe`），
  掉帧率与新的 `v0.42.0-275` 相同（14.7/s vs 15/s）。
- **不是 4:4:4 更快**：`HEVC UHD HDR 10-Bit 444.mp4` 不卡是因为它是 `smpte2084`/`bt2020`，
  脚本 `is_sdr=false` 直接跳过 RTX HDR，与色度采样无关。
- **不是 NVIDIA App 的 RTX HDR**：那是驱动/交换链层，不进 mpv 滤镜链。
  用户的四组对照正好把这个钉死：无配置 mpv 不卡 / 系统 SDR 不卡 /
  NV App RTX HDR 开 + 脚本关 不卡 / **NV App 关 + 脚本开 卡**。
- `--vo=gpu`、纯软解、640×360 小窗都照样掉 → 与 VO 和分辨率无关，就是滤镜链这一层。

### 反向验证

`--script-opts=MyMPC-rtx_hdr=no` → `frame-drop-count` 0、`vsyncs late` 0。

---

## 1. `MyMPC_ui.lua`：4:2:2 / 4:4:4 片源不再挂 `nvidia-true-hdr`

```lua
local chroma422_444 = pixel:find("422", 1, true) ~= nil or pixel:find("444", 1, true) ~= nil
    or pixel:match("^p2%d%d$") ~= nil or pixel:match("^p4%d%d$") ~= nil
local hdr = o.rtx_hdr and is_sdr and desktop_hdr and not chroma422_444
```

**判据只看像素格式，不要用 `hwdec-current` 的 `-copy` 后缀。** 第一版就是那么写的，实测失效：
切 hwdec 后该属性要等解码器 reinit 才有值，而滤镜在 0.85s 就挂上了，那时 `hwdec-current` 还是空串。

同时修 `is_10bit`：原来只认 `10le$` 和 `p010`，`p210` / `p410` / `p216` / `p416` 全漏，
10bit 422 片源因此拿不到 `format=x2bgr10`，`d3d11vpp` 只能自己每帧做 422→RGB。

---

## 2. `hdr-autoswitch.lua`：422/444 的 SDR 片源改走原生逆映射

新增 `apply_cb_inverse()`。接管条件三条同时成立：

1. 直通模式（`mode=off` 与逆映射模式都不进）
2. `output_is_hdr()` 为真（HDR 输出）
3. SDR 片源的 4:2:2 / 4:4:4

命中就临时写 `inverse-tone-mapping=yes` + `tone-mapping=spline`
（口径与 1.1.5 的 SDR→HDR 原生逆映射完全一致），换片 / 退出恢复原值。
HDR 片源直通、SDR 屏不处理、逆映射模式本身已有 `apply_inverse_for_source` 负责，不重复接管。

### 触发点

除了 `video-params`，额外 observe `video-out-params`，但**只在 HDR 真假翻转时**跑 `evaluate`。
该属性里 `max-luma` 每帧都在变，无条件回调会把 `evaluate` 打成高频循环。

---

## 3. `osc.lua`：顶栏底纹的 HDR 判据改双看

```lua
local out_gamma, tgt_gamma = nil, nil
local function refresh_out_hdr()
    local hdr = out_gamma == 'pq' or out_gamma == 'hlg'
        or tgt_gamma == 'pq' or tgt_gamma == 'hlg'
    if hdr ~= out_is_hdr then out_is_hdr = hdr request_tick() end
end
mp.observe_property('video-out-params', 'native', function(_, v) out_gamma = ... end)
mp.observe_property('video-target-params', 'native', function(_, v) tgt_gamma = ... end)
```

### 为什么不能只看 `video-out-params`

`mpv.conf` 里 `target-colorspace-hint=yes`，SDR→PQ 的转换发生在**交换链层**，
交给 VO 的帧仍是 `bt.1886`；只有挂了 `format=max-luma=` 标注（即 RTX HDR 已挂）之后它才变 `pq`。

实测（系统 HDR 开、422-SDR 片源、RTX HDR 已按第 1 节跳过）：

```
out=bt.1886/bt.709   target=pq/bt.2020   → 旧判据给 SDR（错），新判据 HDR（对）
```

也就是说 OSC 原来那套判据其实**依赖「RTX HDR 已挂」**这个前提。给 422 关掉 RTX HDR 之后，
顶栏底纹会退回 `0x99`（40%），而 PQ 里 40% 混合等于十几倍亮度落差，实际看着接近全黑，白字压不住亮画面。

### 实现细节

两个属性各自缓存 gamma，回调里只读传入值，不再重复 `get_property_native`——
`video-target-params` 里有 `max-luma` 这类每帧都在变的字段，回调频率很高。

### 验证（系统 HDR 开）

| 片源 | out gamma | target gamma | 判定 |
|---|---|---|---|
| `<422-SDR 测试片>`（RTX HDR 已跳过） | bt.1886 | pq | **HDR** |
| `<422-HDR 测试片>` | pq | pq | HDR |
| `<420-SDR 测试片>`（420 SDR，RTX HDR 已挂） | pq | pq | HDR |

三个片源 osc 均无 lua 报错。

---

## 4. 回归测试

| 片源 | RTX HDR 滤镜 | 逆映射 | 丢帧 / late |
|---|---|---|---|
| `<422-SDR 测试片>` | 跳过（0 次 vf add） | 已生效（`inverse=yes` / `tm=spline`） | 0 / 0 |
| `<422-HDR 测试片>` | 未挂 | 未接管（HDR 直通，输出 pq） | 0 / 0 |
| `<420-SDR 测试片>`（420 SDR） | 照旧挂载 | 未接管 | — |

---

## 5. 测试素材

| 文件 | 参数 |
|---|---|
| `<422-SDR 测试片>` | 3840×2160 / HEVC Rext / yuv422p10le / 50fps / 3s / SDR |
| `<422-HDR 测试片>` | 同上，`smpte2084` + `bt2020` |

生成命令（源分别取自 422 片源与 444 HDR 片源）：

```bash
ffmpeg -ss 20 -t 3 -i "<src>" -an -c:v libx265 -preset ultrafast -crf 16 \
  -pix_fmt yuv422p10le -x265-params "profile=rext:log-level=error" \
  -color_primaries bt709 -color_trc bt709 -colorspace bt709 "out_422_sdr.mp4"
```

探针：`<工作目录>\probe.lua`（每秒属性采样）、`<工作目录>\probe2.lua`（out/target gamma 取值）。
`<工作目录>\_t_videos` 是指向测试素材目录的目录联接，用于避开中文路径。

---

## 6. 同步范围

| 文件 | 生产 | 12.mpv | Assets |
|---|---|---|---|
| `osc.lua` | ✓ `dc8d76d3447680b00151f751ef9b6f25` | ✓ | ✓ |
| `MyMPC_ui.lua` | ✓ `e0fb1f1f52149d75c2707e6ce741820f` | ✓ | ✓ |
| `hdr-autoswitch.lua` | ✓ `7773951111dcc964e3986a0494429f17` | ✓ | —（不进 EXE） |

EXE：`723,158 B` / md5 `d649b7170abc1195910bf50dea7a6b14`，`FileVersion=1.1.9.0`。
（第 8 节缩略图修复后重编过一次，体积与哈希以本节为准。）
旧 EXE 备份：`<备份目录>\_bak_exe_1.1.8_to_1.1.9_20261213_0012`。

**Assets 里的脚本是 EXE 内嵌资源**——改了脚本不重编 EXE，用户下次在设置程序里点「应用」
就会把新逻辑覆盖回旧版。所以任何脚本改动都必须走一遍 `dotnet publish`。

---

## 7. 已知边界

- NVDEC 的 4:2:2 / 4:4:4 只覆盖 H.264（8bit）与 HEVC（10/12bit，Turing 起）。
  MPEG-2 本身只有 4:2:0 8bit，不存在 422/444 硬解。AV1 / VP9 的 422/444 未测。
- 4:2:2 片源在 HDR 桌面上不再有 RTX HDR 的动态映射，改为 libplacebo 的
  `inverse-tone-mapping` + `spline`。视觉上偏保守（SDR 直上 HDR 亮度上限），
  但换来了 0 丢帧。要更强的高光映射只能等更便宜的 GPU 路径。

---

## 8. 修复：n×m 缩略图拼图子进程随机崩溃（swscale + zimg）

### 现象

生成 contact sheet 时，拼图子进程（`mpv --no-config --vo=image ... --vf=lavfi=[tile=...]`）随机崩，
`exit 139` / `0xC0000005`（访问冲突），日志停在：

```
[vo/image] using 10 threads for scaling
```

脚本原本靠「失败重试，最多 3 次」硬扛。代价是每次失败白等 2.4–5.6 秒。

### 复现与定位

用固定素材（9 张 1080p jpg + `ffconcat` 列表）重复跑同一条命令 6 次：

| 变体 | 结果 |
|---|---|
| 默认 | **6 次崩 2 次**（33%），成功时 200 ms，崩溃时 2.4–4 s |
| `--vf=...,format=rgb24`（想让 image vo 跳过转换） | 8 次崩 4 次 —— 无效 |
| `--vo-image-format=png` | 8 次崩 4 次 —— 无效 |
| **`--sws-allow-zimg=no`** | **12 次 0 崩，平均 192 ms** |

崩溃点在 `--vo=image` 把 filter 链输出的 `yuv420p` 转 `rgb24` 那一步：
本机 **zimg 与 swscale 混用**会随机访问冲突。和以前记录过的
「`screenshot window` 在 `vo=gpu-next` 下崩（swscale, exit 139）」是同一个根因。
mpv 没有 `--sws-threads` 选项（线程数固定按核数），所以只能整条关掉 zimg。

### 改法（`scripts\thumbnails.lua`）

拼图子进程参数加一行：

```lua
"--sws-allow-zimg=no",
```

重试逻辑保留作兜底，但正常情况第一次就成功。

### 效果（同一素材、同一驱动脚本）

| 场景 | 修前 | 修后 |
|---|---|---|
| 4K 422 HEVC 50fps（`<测试片名>`，9 帧拼图） | 7.93 s（含 1 次重试） | **2.73 s** |
| 1080p AV1 60fps（`<测试片名>`，9 帧拼图） | 13.59 s（含 3 次重试） | **2.18 s** |

### 同步

`scripts\thumbnails.lua` md5 `fabe425445635fd07d926691ca7198ff`（生产 / `12.mpv` / `Assets` 三处一致）。
**`Assets\thumbnails.lua` 是 EXE 内嵌资产，已重编**：EXE 723,158 B / md5 `d649b7170abc1195910bf50dea7a6b14`。

---

## 9. 对照：mpv-lazy 的缩略图（thumb_engine）与自研 contact sheet

两者**不是同一个功能**，别混着比：

| | 自研 `thumbnails.lua` | mpv-lazy `thumb_engine` |
|---|---|---|
| 形态 | 右键菜单 → 一次性生成 n×m 拼图 JPEG | 鼠标悬停进度条 → 显示该时间点一帧 |
| 产物 | 1200px 宽 contact sheet，全分辨率缩放，带时间码/文件名/时长 | 640×360 BGRA overlay，只显示一帧 |
| 依赖 | 零外部依赖（主播放器 + 自身 mpv.exe） | 默认 `backend=mpv`，零外部依赖；`backend=ffmpeg` / 批量模式才需要 ffmpeg.exe |
| 生成方式 | 主播放器 seek 抓 9 帧 → 子进程 concat+tile+drawtext | 常驻隐藏 mpv 子进程（`--config=no --pause=yes --ovc=rawvideo --of=image2 --ofopts=update=1`），IPC seek 后覆盖写一帧 |
| 加速手段 | 复用主播放器解码器与缓存 | `--vd-lavc-skipidct=all --vd-lavc-skiploopfilter=all --vd-lavc-fast`、只解到 640×360、`be_workers=3` 预取、iframe 缓存 |
| 实测 9 帧 | 2.18–2.73 s（修后） | 1.91 s（4K 422 源） |

**结论**：修掉 swscale 崩溃后，两者的抓帧吞吐在同一量级（每帧 0.2–0.3 s）。
thumb_engine 略快是因为它跳 IDCT/loop filter 且只输出 640×360；contact sheet 要清晰图，
不能这么干。**效率不是选型理由，功能差异才是。**

### thumb_engine 的依赖坑

- Windows 上 `mpv_path = "mpv"`（`process.lua` 里非 macOS 分支直接给字符串），
  子进程靠 CreateProcess 的搜索顺序命中父进程目录 —— 实测从系统盘根启动也能找到 `<mpv-lazy 目录>\mpv.exe`。
- 但 **mpv.exe 一旦改名（比如换成 MyMPC.exe），`"mpv"` 就搜不到，子进程创建失败**。
  真要移植必须显式写 `thumb_engine-binpath=<绝对路径>`。
- 网络流还要 `network=yes`；ffmpeg 后端不支持流媒体（代码里标了 TODO）。

---

## 10. 发版结果（2026-12-13 00:52）

- commit `b069b6d` → `git push origin HEAD:main`（`04fd0de..b069b6d`）；annotated tag `v1.1.9` 已推。
- Release https://github.com/louissgd/MpvSettings/releases/tag/v1.1.9 （release id 479649486），
  资产 `MpvSettings.exe` 723,158 B / `digest: sha256:ce36883b…`，与本地 `publish` 产物 sha256 完全一致。
  回读下载链接这一步被本机网络策略拦（GitHub 下载域连接被重置），改用 GitHub 侧 digest 做等价验证。
- `--default` 写盘验证（临时配置目录 `<工作目录>\def_test\portable_config`，退出码 0）：
  `osc=no` / `border=no` / `sub-codepage=gb18030` / `fs_clock=left` / `keep_window_size=no` /
  `sws-allow-zimg=no` 全部写出；写回的 `scripts\osc.lua` 去 CR 后 md5 `5fb2abcc…` 与生产版一致，
  确认 EXE 内嵌的是双判据版本。**EXE 写出脚本时统一 LF**，生产目录那份是 CRLF（git autocrlf），
  内容一致、md5 不同——别再拿行尾差异判断副本新旧。
- `<安装包脚本>` 第 85 行组件描述 1.1.8 → 1.1.9（GBK 字节替换，备份 `MyMPC_x64.iss.bak_1.1.8_20261213_0049`）。
- 顺带补 1.1.4 历史记录的脱敏（`<mpv构建目录>`、`<影视目录>`、两处测试片名 → 占位符），
  脱敏自检三条全过（敏感模式为空 / 内链无断 / `dotnet build` 零错误）。
