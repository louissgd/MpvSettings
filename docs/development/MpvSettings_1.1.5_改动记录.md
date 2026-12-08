# MpvSettings 1.1.5 改动记录（未发布 · 脱敏版）

> 1.1.5 包含两项：播放完成后关闭播放器（`idle`）、SDR→HDR（mpv 原生逆映射）与 RTX Video HDR 互斥。
> 文中 `<项目根>` / `<安装根>` / `<MPV配置目录>` / `<测试片名>` / `<备份目录>` 为路径与片名占位符。

## 一、播放完成后关闭播放器

`mpv.conf` 的 `idle` 以前只由另一款简易设置工具写入，MpvSettings 缺开关。1.1.5 补上：

| 界面 | 写盘 | mpv 行为 |
|---|---|---|
| 开（默认） | `idle=once` | 播完退出进程；启动时无文件才留空窗待命 |
| 关 | `idle=yes` | 播完停在片尾窗口 |

反推口径：只有显式 `yes` 才算留窗，`once` / `no` / 缺键都显示「开」。
落点：`SettingsDraft.CloseAfterPlay`、`WritePlan.ManagedProps`、`WritePlanBuilder` 的 `Put(idle, ...)`、
播放页 UI、`docs/功能说明.md`、`mpv.conf` 模板。

## 二、SDR→HDR（mpv 原生逆映射）

### 落点

| 文件 | 改动 |
|---|---|
| `Models/SettingsDraft.cs` | HDR 模式下拉新增第三项「SDR→HDR（mpv 原生逆映射）」；反推识别 `mode=passthrough + sdr_passthrough=yes`；该模式与 RTX HDR 双向互斥；色调档位在该模式下强制显示「关闭」 |
| `Models/WritePlan.cs` | 沿用 `HdrModeIndex`，无新增键 |
| `Services/WritePlanBuilder.cs` | `HdrModes` 增第三态；写 `sdr_passthrough=yes`、`inverse-tone-mapping=yes`、`tone-mapping=spline`，强制 `rtx_hdr=no`；切回其它模式时按盘上目标值清 inverse |
| `Views/VideoView.xaml` | HDR 模式、色调档位、RTX HDR 说明同步为互斥口径 |
| `docs/功能说明.md` | 用户侧说明同步 |

关键坑：libplacebo 的 `pl_tone_map_clip.map_inverse` 是 noop。`tone-mapping=clip` 下
只写 `inverse-tone-mapping=yes` 等于没开，所以原生逆映射固定写 `spline`。

### 验证

- `dotnet build -c Release`：0 警告 0 错误。
- `--plan-only`：选原生逆映射写出 `sdr_passthrough=yes` / `inverse-tone-mapping=yes` /
  `tone-mapping=spline` / `rtx_hdr=no`；原生 + RTX 同时给时最终按 RTX 落盘；
  从原生切回 RTX 时 `inverse-tone-mapping yes→no`。
- 真实 mpv：临时配置复制生产配置，确认 `sws-allow-zimg=no` 存在；独立 IPC 避免单实例转发。
  SDR 测试片全屏 30 帧：`inv=yes tm=spline target=pq prim=bt.2020`，无 RTX-HDR、无 unknown key。
  切回 RTX 模式同片：`inv=no tm=clip target=pq`，日志出现 `VSR RTX-HDR`。

## 三、EXE

> 本节是初版（只有逆映射一项）的产物数字，已被第四、五节复测后的重编覆盖，
> **以第五节的哈希为准**。

初版 EXE：`683,734` 字节，md5 前 8 位 `49B804AE`，三处一致。

## 四、复测后的三处修正（2026-12-08）

1. 删除画面页「崩溃问题 · 已规避（1.0.7）」说明行。zimg 崩溃结论只留在历史记录，不占设置页。
2. 修正双向互斥：
   - HDR 模式下拉绑定 `HdrModeDisplayIndex`，程序内部改 `HdrModeIndex` 时补发该属性的变更通知，
     勾选 RTX HDR 会自动切回直通且界面同步刷新。
   - 选原生逆映射时记住 RTX HDR 原本是开的；离开逆映射且静态前提满足时按用户偏好恢复。
     用户主动操作 RTX HDR 会清掉记忆。旧配置中的「逆映射 + rtx_hdr=no」按默认偏好推断为互斥压掉。
3. SDR 屏硬约束：无 HDR 显示器时模式写死 `tonemap`，`tone-mapping=spline`，
   `inverse-tone-mapping=no`，`rtx_hdr=no`；程序内部也不允许切到逆映射。
   写盘侧不受自定义态保护拦截，避免 SDR 屏残留无效方案。

验证：构建 0 警告 0 错误；`--plan-only` 覆盖「逆映射→勾 RTX」「逆映射→直通恢复 RTX」
以及 `HdrSupported=false` 强制转 SDR 三条链路；真实 mpv 复测逆映射与 RTX HDR 两态，
临时配置确认保留 `sws-allow-zimg=no`。测试中途切换过桌面 HDR，受影响结果已重跑。

## 五、本轮 EXE

旧 EXE 备份在 `<备份目录>`。新 EXE `684,246` 字节，md5 前 8 位 `0FEB66DF`，
`<项目根>/MpvSettings/publish/MpvSettings.exe`、`<项目根>/12.mpv/MpvSettings.exe`、
`<MPV配置目录>/MpvSettings.exe` 三处一致。已确认删掉的 UI 文案在新 EXE 中 0 命中。

仍未提交、未 push、未打 tag、未发 Release。
