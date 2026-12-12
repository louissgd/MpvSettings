# MyMPC 精选着色器集

> 2026-12-12 整理。30 个文件，全部经生产 mpv（`v0.42.0-275-g55de5f162`，gpu-next + d3d11）逐个实测编译通过。
> 来源：Yaoplayer 1.1.7-2 公开版（98 个）+ mpv-lazy（10 个）+ iwalton3/default-shader-pack 的精选策略。
> **默认全部关闭**。在「MPV 简单设置 → 着色器」页里按需勾选。

## 重要前提（先读）

1. **与 RTX 视频增强互斥**：RTX VSR（超分辨率）和 RTX Video HDR 是 NVIDIA 驱动层的 d3d11vpp 滤镜，
   和 GLSL 着色器走不同管线；两者叠加会过度锐化。开了 RTX VSR 就别再开 LUMA 类放大着色器。
2. **只在放大时生效**：绝大多数放大着色器（ArtCNN / FSRCNNX / nnedi3 / Anime4K Upscale）是
   hook 阶段，窗口不放大（100% 或更小）时不会触发。窗口拉大才看得到效果。
3. **不要手设 `fbo-format`**：default-shader-pack 的实测结论——强制 `rgba16f` 会让 d3d11 进 dumb mode，
   **静默禁用所有用户着色器**。本机 mpv.conf 没设这一项，保持 `auto` 即可。
4. **每阶段只留一个**：LUMA（放大）、CHROMA（色度重建）、MAIN（降噪/锐化）各自是互斥槽位，
   同一阶段开两个会互相覆盖或叠加异常。MpvSettings 的列表允许任意勾选，但请按下方分类每类只选一个。

## 分类与用途

### LUMA · 放大 / 超分（与 RTX VSR 二选一）

| 文件 | 说明 | 体积 | 推荐 |
|---|---|---|---|
| `ArtCNN_C4F32_i2.glsl` | ArtCNN C4F32 ×2，近年的主流 luma doubler，替代 FSRCNNX | 785 KB | ★ 动画放大首选 |
| `AniSD_ArtCNN_C4F32_i4.glsl` | AniSD ArtCNN C4F32 ×4，大倍率放大 | 785 KB | 高倍率 |
| `FSRCNNX_x2_8.glsl` | FSRCNNX 8-0-4-1，经典轻量，速度快 | 69 KB | 老显卡 / 低配 |
| `FSRCNNX_x2_16.glsl` | FSRCNNX 16-0-4-1，质量更高，慢 | 241 KB | 中配 |
| `nnedi3_nns16.glsl` | NNEDI3 16 神经元，最快的 nnedi3 | 33 KB | 实时 |
| `nnedi3_nns32.glsl` | NNEDI3 32 神经元，均衡 | 60 KB | ★ 通用 |
| `nnedi3_nns64.glsl` | NNEDI3 64 神经元，慢 | 113 KB | 高配 |
| `ravu_lite_r3.glsl` | RAVU Lite r3，自然画面放大 | 125 KB | 真人片 |
| `Anime4K_Upscale_CNN_x2_M.glsl` | Anime4K v4 CNN ×2 M 档，动画放大 | 37 KB | ★ 动画 |
| `Anime4K_Upscale_GAN_x2_M.glsl` | Anime4K GAN ×2 M 档，锐化更强 | 143 KB | 动画 |
| `k7_modernAnime_FHD_x2.glsl` | k7 ESRGAN anime ×2，质量高、慢 | 220 KB | 静态欣赏 |

### CHROMA · 色度重建（绑定 LUMA 使用）

| 文件 | 说明 |
|---|---|
| `KrigBilateral.glsl` | 色度双边滤波重建，最常用 |
| `SSimSuperRes.glsl` | SSIM 超分，轻量色度 |
| `JointBilateral.glsl` | 联合双边，另一种色度重建 |

### MAIN · 降噪 / 去伪影

| 文件 | 说明 |
|---|---|
| `Anime4K_Clamp_Highlights.glsl` | 去高光伪影，Anime4K 链的前置（配 Anime4K 放大时用） |
| `Anime4K_Restore_CNN_M.glsl` | Anime4K CNN 修复，中强度 |
| `Anime4K_Restore_CNN_Soft_M.glsl` | 软修复，抗锯齿不糊线 |
| `Anime4K_Deblur_DoG.glsl` | 去糊（DoG 算子） |
| `Anime4K_Denoise_Bilateral_Mode.glsl` | 动画降噪，保线 |
| `nlmeans_luma.glsl` | NL-Means 亮度降噪，真人片，较重 |

### SCALED / POSTKERNEL · 锐化与后期

| 文件 | 说明 |
|---|---|
| `adaptive-sharpen.glsl` | 自适应锐化，通用 |
| `Adaptive_sharpen_lite_RT.glsl` | 轻量实时锐化 |
| `AMD_CAS.glsl` | AMD Contrast Adaptive Sharpening |
| `AMD_BCAS.glsl` | AMD 亮度自适应锐化 |
| `QCOM_SGEDS_ms_RT.glsl` | 高通主缩放锐化，实时 |
| `PixelClipper.glsl` | 抗振铃 / 限幅 |
| `unsharp.glsl` | 传统 USM 锐化 |

### 下采样 / 色彩

| 文件 | 说明 |
|---|---|
| `SSimDownscaler.glsl` | 高质量下采样（窗口缩小时生效） |
| `Anime4K_AutoDownscalePre_x2.glsl` | Anime4K 前置自动下采样 |
| `sdr_normalize.glsl` | SDR 亮度归一化 |

## 启用方式

在 MpvSettings 的「着色器」页里勾选，程序把选中的文件写成
`glsl-shaders-append="~~/shaders/<文件名>"`（`~~` = portable_config 目录）。
默认不写任何 glsl-shaders 键，即全部关闭。改动需重开播放器生效。

手动启用示例（mpv.conf）：

```
glsl-shaders-append="~~/shaders/ArtCNN_C4F32_i2.glsl"
glsl-shaders-append="~~/shaders/KrigBilateral.glsl"
```

## 剔除说明

以下文件在实测中编译失败或策略性剔除，未收录：

- `noise_static_luma.glsl` / `noise_static_chroma.glsl`：**实测失败**，libplacebo 把 GLSL 转 HLSL 时
  报 `variable '_257' used without having been completely initialized`（D3DCompile E_FAIL）。
  这是转译 bug，不是配置问题。
- 其余 76 个 Yaoplayer + 7 个 lazy 文件：按"每类保留代表、剔除大体积重复档位"的策略未收录，
  源文件仍在你本机的着色器包目录里（各包的 `portable_config\shaders\`），需要时可补。
