using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using MpvSettings.Models;

namespace MpvSettings.Services;

/// <summary>
/// 把「打开时草稿」与「当前草稿」的 diff 翻译成写盘计划，并做联动校验。
///
/// 已接入：
///   · mpv.conf                          页 A 常规播放键 / 页 B 档位四键 / 页 C af 与 audio-channels / 页 D 截图键
///   · script-opts\hdr-autoswitch.conf  页 B HDR 模式四键 + only_fullscreen
///   · HKCU\Software\BassMax            页 C 音效六键（阶段 ④）
///   · cover-art.conf（整文件）          页 A 纯音频封面 + mpv.conf 的 include 行（阶段 ⑤）
///   · input.conf（行级改键）            页 E 快捷键（阶段 ⑥）
///   · audio-info.conf / MyMPC.conf / fit90.conf / MyMPC_ui.lua（整文件）+ input-ipc-server 固定键（阶段 ⑦）
/// </summary>
public static class WritePlanBuilder
{
    private const string MpvLabel = "mpv.conf";
    private const string HdrLabel = "script-opts\\hdr-autoswitch.conf";
    private const string CoverLabel = "cover-art.conf";
    private const string ShadersLabel = "script-opts\\mympc-shaders.conf";
    private const string InputLabel = "input.conf";
    private const string AudioInfoLabel = "audio-info.conf";
    private const string MyMpcLabel = "script-opts\\MyMPC.conf";
    private const string FitLabel = "script-opts\\fit90.conf";
    private const string LuaLabel = "scripts\\MyMPC_ui.lua";
    private const string ThumbLabel = "script-opts\\thumbnails.conf";
    private const string ThumbLuaLabel = "scripts\\thumbnails.lua";
    private const string OscLuaLabel = "scripts\\osc.lua";
    private const string OscConfLabel = "script-opts\\osc.conf";
    private const string PlaylistLuaLabel = "scripts\\MyMPC_playlist.lua";
    private const string AutoListLuaLabel = "scripts\\MyMPC_autolist.lua";
    private const string AutoListConfLabel = "script-opts\\MyMPC_autolist.conf";

    /// <summary>单实例命名管道。必须与 MyMPC_ui.lua 的 pipe_name 默认值一致。</summary>
    private const string PipeName = "MyMPC_mpv";

    // 档位联动（与 setting.ahk 的 MpvApplyTone 一致）：关闭 / 0.6 / 0.8 / 1.0
    // 2026-11-19 定稿新体系：提亮主力是 inverse-tone-mapping 本身（libplacebo spline
    // 逆映射把 PQ 朝显示器峰值拉伸），contrast 只做梯度微调：0.6=纯inverse(con0) /
    // 0.8=con6 / 1.0=con12。取消旧 0.5 档（mpv 默认提亮已较大，与原片差别太小）。
    // 档位在峰值 2000nits / DisplayHDR 1400 显示器上人眼实测标定，HDR10 / 杜比视界通用同一套，不分片源。
    // 详见 setting.ahk 注释与 1.0.2 记录第十一节。
    private static readonly string[][] Tone =
    {
        new[] { "no",  "0",  "0", "0" },   // inverse / contrast / brightness / saturation  关闭
        new[] { "yes", "0",  "0", "0" },   // 0.6  纯 inverse 基线
        new[] { "yes", "6",  "0", "0" },   // 0.8
        new[] { "yes", "12", "0", "0" },   // 1.0
    };
    private static readonly string[] ToneKeys =
        { "inverse-tone-mapping", "contrast", "brightness", "saturation" };

    // HDR 模式联动（1.1.5 扩为三态：mode / sdr_passthrough / manage_system_hdr / osd_notify）
    private static readonly string[][] HdrModes =
    {
        new[] { "passthrough", "no",  "yes", "no" },  // 原样 SDR：HDR 片源直通，SDR 片源不触发系统 HDR
        new[] { "tonemap",     "no",  "yes", "no" },  // HDR 转 SDR
        new[] { "passthrough", "yes", "yes", "no" },  // 1.1.5：SDR→HDR mpv 原生逆映射（需系统 HDR）
    };
    private static readonly string[] HdrKeys =
        { "mode", "sdr_passthrough", "manage_system_hdr", "osd_notify" };

    public static WritePlan Build(SettingsDraft d, DraftBaseline baseline, ConfigSnapshot s)
    {
        var plan = new WritePlan();
        var m = s.Mpv;
        var h = s.Hdr;
        string mpvPath = s.Locator.MpvConf;
        string hdrPath = s.Locator.HdrConf;

        // ---- 前置可用性 ----
        if (!s.Locator.IsUsable)
            plan.Blockers.Add("配置不可用：" + s.Locator.Reason);
        if (!m.Exists)
            plan.Blockers.Add("mpv.conf 不存在，拒绝写入（不悄悄重建配置）");
        if (!h.Exists)
            plan.Blockers.Add("script-opts\\hdr-autoswitch.conf 不存在，拒绝写入（首行 BOM 保护注释不可丢）");

        // 局部辅助：统一处理「没改就跳过 / 自定义态禁止覆盖 / 快照取值 / 缺键追加」
        void Put(string label, string path, ConfFile conf, string key, string value,
                 string prop, string customProp = null, string group = "", bool force = false)
        {
            if (!force && !baseline.Changed(d, prop)) return;
            if (customProp is not null && Guarded(d, baseline, plan, customProp, key)) return;
            plan.For(label, path).Changes.Add(new KeyChange
            {
                Key = key,
                To = value,
                Group = group,
                From = conf.Has(key) ? conf.Get(key) : string.Empty,
                Append = !conf.Has(key),
            });
        }

        // 「改了就写；没改但盘上缺这个键，也写（追加）」。给那些「缺键会导致界面显示与实际不一致」
        // 的键用——目前只有 volume-max：缺键按「上限 100%」显示，mpv 实际却还是 130。
        // 注册表六键里那套 missing 逻辑对文件键的对应物。
        void PutOrFill(string label, string path, ConfFile conf, string key, string value, string prop)
        {
            bool missing = !conf.Has(key);
            if (!missing && !baseline.Changed(d, prop)) return;
            plan.For(label, path).Changes.Add(new KeyChange
            {
                Key = key,
                To = value,
                From = missing ? string.Empty : conf.Get(key),
                Append = missing,
            });
        }

        void Group(string label, string path, ConfFile conf, string groupName,
                   string[] keys, string[] values, string prop, string customProp, bool force = false)
        {
            if (!force && !baseline.Changed(d, prop, customProp)) return;
            if (!force && customProp is not null && Guarded(d, baseline, plan, customProp, groupName)) return;
            var file = plan.For(label, path);
            for (int i = 0; i < keys.Length; i++)
                file.Changes.Add(new KeyChange
                {
                    Key = keys[i],
                    To = values[i],
                    Group = groupName,
                    From = conf.Has(keys[i]) ? conf.Get(keys[i]) : string.Empty,
                    Append = !conf.Has(keys[i]),
                });
        }

        // 1.1.0：把改版 OSC 资产整文件写回。与 thumbnails.lua 同一套手法，
        // 不逐行 diff——用户脚本被改坏过就直接覆盖回出厂内容。
        void AddOscAsset(string label, string path, string content, string kind)
        {
            var f = plan.For(label, path);
            f.NewContent = content;
            f.WholeFileKind = kind;
        }

        // ==================== 页 A · 播放（mpv.conf） ====================
        int hw = d.HwdecIndex;
        if (baseline.Changed(d, "HwdecIndex", "HwdecCustom") && !Guarded(d, baseline, plan, "HwdecCustom", "hwdec"))
        {
            if (hw < 0 || hw >= SettingsDraft.HwdecValues.Length)
                plan.Blockers.Add("硬件解码下拉索引越界，已阻止写入");
            else
                Put(MpvLabel, mpvPath, m, "hwdec", SettingsDraft.HwdecValues[hw], "HwdecIndex", force: true);
        }
        // 开 = auto（逐行片源不挂反交错，省一层）；关 = no。原来写 yes 会让 60fps 逐行也白做一层。
        Put(MpvLabel, mpvPath, m, "deinterlace", d.Deinterlace ? "auto" : "no", "Deinterlace");
        // 1.2.1：四态循环。三键必须整组写，否则 OSC 运行时按钮与盘上状态会打架。
        // 顺序索引 3；默认值 0=单曲循环。
        int loopIdx = d.LoopModeIndex >= 0 && d.LoopModeIndex < SettingsDraft.LoopModes.Length
            ? d.LoopModeIndex : 0;
        var loop = SettingsDraft.LoopModes[loopIdx];
        Put(MpvLabel, mpvPath, m, SettingsDraft.LoopModeKeys[0], loop[0], "LoopModeIndex");
        Put(MpvLabel, mpvPath, m, SettingsDraft.LoopModeKeys[1], loop[1], "LoopModeIndex");
        Put(MpvLabel, mpvPath, m, SettingsDraft.LoopModeKeys[2], loop[2], "LoopModeIndex");
        // 1.1.6：auto-window-resize 恒为 yes —— 首次打开视频仍按视频 100% 开窗。
        // 切集保留窗口大小由 MyMPC_ui.lua 在第一个 file-loaded 之后运行期翻成 no；
        // 若直接写 no，首次开窗会停在 mpv 的默认 960×540（本机实测）。
        // 开关状态在 script-opts/MyMPC.conf 的 keep_window_size（出厂默认 no），不写这个键的 no。
        Put(MpvLabel, mpvPath, m, "auto-window-resize", "yes", "KeepWindowSize");
        // 1.2.3：窗口置顶（mpv.conf: ontop，独立开关，出厂默认关）。只管启动时是否置顶；
        // 改版 OSC 右上角图钉只用 cycle ontop 切运行时属性，不写这个键，两边不冲突。
        // 出厂态 = 没有这一行（缺键即 mpv 默认 no）：干净配置上 --default 不追加 ontop=no，
        // 保持与模板一致；只有盘上已有该键、或用户打开开关时才写。
        if (m.Has("ontop") || d.AlwaysOnTop)
            Put(MpvLabel, mpvPath, m, "ontop", YesNo(d.AlwaysOnTop), "AlwaysOnTop");
        // 1.1.5：播放完成后关闭播放器。idle=once（默认）= 播完退出进程，idle=yes = 播完留窗。
        // 与 setting.ahk 的 Button10（MpvSyncGlobal）写的是同一个键、同一套值，两条入口互通。
        // 用 Put 而不是 PutOrFill：模板里恒有这一行，用户手上的老配置也都有；
        // 万一真缺，Put 会按 Append 追加到文件尾，不会静默丢开关。
        // 1.2.1 实测：单曲 / 列表 / 随机三态下 mpv 永不进入 idle（0.5s 短片跑满 8s 未退出），
        // idle=once 会被自动忽略，所以这里不需要跟着循环模式变，仍只按本开关写 once / yes。
        Put(MpvLabel, mpvPath, m, "idle", d.CloseAfterPlay ? "once" : "yes", "CloseAfterPlay");
        // 1.1.4：同目录自动播放列表已交给 scripts/MyMPC_autolist.lua（按文件名判相关性）。
        // 这里的 autocreate-playlist 必须恒为 no：留着 same / filter 时 mpv 会先建一份
        // 整目录列表，脚本看到 playlist-count > 1 就不介入，等于回到「同目录全收」。
        // 开关本身落到 script-opts/MyMPC_autolist.conf 的 enabled，见下方写回。
        PutOrFill(MpvLabel, mpvPath, m, "autocreate-playlist", "no", "AutoPlaylist");
        Put(MpvLabel, mpvPath, m, "save-position-on-quit", YesNo(d.SavePosition), "SavePosition");
        // 1.2.3：save-position-on-quit 只管「写盘」，旧条目能不能读回来由 resume-playback 决定
        // （mpv 默认 yes，options.c position_resume=true；configfiles.c 在 position_resume=false 时直接 return）。
        // 只关保存不关读取时，关掉开关后旧条目仍会续播一次，且载入成功就被 loadfile.c:2078 删掉。
        // 所以两个键成对按开关写；不靠切开关才写——盘上缺键或与开关不一致时也补齐/纠正，
        // 这样关开关的旧配置（如 12.mpv 的 save-position-on-quit=no）在下次应用时自动补上 resume-playback=no。
        string resumePlayback = YesNo(d.SavePosition);
        bool resumeMissing = !m.Has("resume-playback");
        bool resumeMatched = !resumeMissing &&
            string.Equals((m.Get("resume-playback") ?? string.Empty).Trim(), resumePlayback, StringComparison.OrdinalIgnoreCase);
        if (!resumeMatched)
        {
            plan.For(MpvLabel, mpvPath).Changes.Add(new KeyChange
            {
                Key = "resume-playback",
                To = resumePlayback,
                From = resumeMissing ? string.Empty : m.Get("resume-playback"),
                Append = resumeMissing,
                Group = "播放进度",
            });
        }
        // 1.1.0：跳过 DVD/蓝光原盘菜单。写的是 mpv.conf 的全局 disc-menu（缺键补齐）：
        // 该键只被 stream_dvdnav / stream_bluray 读取，普通视频不受影响，所以不需要
        // 再维护按扩展名匹配的 profile。含 JAR 的蓝光由 mpv 侧按 bdj_detected 强制跳菜单，
        // 这里写 yes 也不会让它进菜单（本构建不带 BD-J 运行时）。
        PutOrFill(MpvLabel, mpvPath, m, "disc-menu", d.SkipDiscMenu ? "no" : "yes", "SkipDiscMenu");
        // 老配置的残留防护：1.1.0 之前的模板用 [ifo-menu] / [bd-menu] 两个 profile 段
        // 把 disc-menu 拉到 yes。留着它们会让上面这个键失效（profile 后应用，覆盖全局值），
        // 所以检测到就提示——不自动删段（mpv.conf 是用户可编辑文件，越权删段风险更大）。
        if (m.RawText.Contains("[bd-menu]") || m.RawText.Contains("[ifo-menu]"))
            plan.Warnings.Add("mpv.conf 里还留着旧版 [ifo-menu] / [bd-menu] 段，它们会把 disc-menu 拉回 yes，" +
                              "「跳过原盘菜单」开关可能不生效；建议删掉这两个段（新版模板已不含）");
        Put(MpvLabel, mpvPath, m, "subs-match-os-language", YesNo(d.SubsMatchOsLanguage), "SubsMatchOsLanguage");
        Put(MpvLabel, mpvPath, m, "subs-fallback-forced", YesNo(d.SubsFallbackForced), "SubsFallbackForced");
        // 1.1.6：非 UTF-8 文本字幕优先按 GB18030 解码。缺键也要补写：出厂默认就是开，
        // 用户不点开关也得躲开 uchardet 把 GBK SSA 误判成 BIG5 的乱码。
        // UTF-8 / BOM 仍由 mpv 先判，所以不会把正常 UTF-8 字幕转坏。
        string subCp = d.SubCodepage ? "gb18030" : "auto";
        bool subCpMissing = !m.Has("sub-codepage");
        if (!Guarded(d, baseline, plan, "SubCodepageCustom", "sub-codepage") &&
            (subCpMissing || baseline.Changed(d, "SubCodepage")))
        {
            plan.For(MpvLabel, mpvPath).Changes.Add(new KeyChange
            {
                Key = "sub-codepage",
                To = subCp,
                From = subCpMissing ? string.Empty : m.Get("sub-codepage"),
                Append = subCpMissing,
                Group = "字幕编码",
            });
        }

        // 1.1.0：OSC 样式。改版靠用户脚本 scripts\osc.lua 覆盖 mpv 内置 OSC，
        // 所以必须同时管住两处：mpv.conf 的 osc= 和这个脚本文件本身。
        // 只写 osc=yes 而不删脚本是无效的——mpv 发现同名用户脚本就不会加载内置 OSC。
        PutOrFill(MpvLabel, mpvPath, m, "osc", d.CustomOsc ? "no" : "yes", "CustomOsc");

        // 1.1.8：窗口边框与改版 OSC 绑定。改版 OSC 自带右上角那排窗口按钮
        // （置顶图钉 / 最小化 / 最大化 / 关闭），而 osc.lua 只在 border=no 或全屏时才画它们。
        // 所以：开改版 → border=no（去掉系统标题栏，按钮顶上）；关改版 → border=yes（还原标题栏）。
        // 反过来也成立：不留这一条，关掉改版会变成「既没有标题栏、也没有那排按钮」，
        // 用户找不到最小化/关闭入口。原生 OSC 有窗口菜单，但拖动和拉伸全靠边框。
        PutOrFill(MpvLabel, mpvPath, m, "border", d.CustomOsc ? "no" : "yes", "CustomOsc");
        if (d.CustomOsc)
        {
            // 已开启且文件都在时不制造整文件重写条目；缺文件、刚从原生切回来、
            // 或恢复默认/导入（ForceAll）时把 EXE 里的出厂版写回。
            string oscConf = OscConfFor(d);
            if (baseline.Changed(d, "CustomOsc", "OscInfo") ||
                !SameText(s.Locator.OscLua, OscLuaSource()) ||
                !SameText(s.Locator.OscConf, oscConf))
            {
                AddOscAsset(OscLuaLabel, s.Locator.OscLua, OscLuaSource(), "OSC 脚本");
                AddOscAsset(OscConfLabel, s.Locator.OscConf, oscConf, "OSC 选项");
            }
        }
        else
        {
            // 切回原生：脚本必须删——同名 osc.lua 在，内置 OSC 根本不加载。
            // osc.conf 不能删：内置 OSC 要读 menu_mbtn_left_command（左下角三横线开设置），
            // 删掉等于把那颗按钮的用途一起丢了；改版专用的 font=Arial 也不能留给它。
            // 所以这里整文件还原成原生版内容，而不是删文件。
            if (File.Exists(s.Locator.OscLua))
                plan.For(OscLuaLabel, s.Locator.OscLua).DeleteFile = true;

            if (File.Exists(s.Locator.OscConf))
            {
                var conf = plan.For(OscConfLabel, s.Locator.OscConf);
                // 已经是原生内容就别制造无意义的整文件重写
                string cur = File.ReadAllText(s.Locator.OscConf);
                if (cur != OscNativeConfSource())
                {
                    conf.NewContent = OscNativeConfSource();
                    conf.WholeFileKind = "OSC 选项（原生）";
                }
            }
            else
            {
                AddOscAsset(OscConfLabel, s.Locator.OscConf, OscNativeConfSource(), "OSC 选项（原生）");
            }
        }

        // 1.1.4：播放列表浮层脚本，右键菜单「打开播放列表」调它。
        // 和「同目录播放列表」开关无关——开关关掉只是不自动建表，单文件列表照样要能看，
        // 所以这里无条件保证盘上有这份脚本（缺文件或内容不同才写，不制造无意义重写）。
        if (!SameText(s.Locator.PlaylistLua, PlaylistLuaSource()))
            AddOscAsset(PlaylistLuaLabel, s.Locator.PlaylistLua, PlaylistLuaSource(), "播放列表脚本");

        // 1.1.4：自动建表脚本同样无条件保证在盘上（缺文件或内容不同才写）。
        // 开关文件只有一行 enabled，由「同目录播放列表」开关决定。
        if (!SameText(s.Locator.AutoListLua, AutoListLuaSource()))
            AddOscAsset(AutoListLuaLabel, s.Locator.AutoListLua, AutoListLuaSource(), "自动播放列表脚本");
        string alConf = AutoListConfFor(d);
        if (!SameText(s.Locator.AutoListConf, alConf))
            AddOscAsset(AutoListConfLabel, s.Locator.AutoListConf, alConf, "自动播放列表选项");

        // ---- 页 A 弹窗「字幕默认样式」：整组写（缺键补齐，保证面板显示 = 实际生效） ----
        // 只作用于 SRT 等纯文本（converted）；sub-ass-override=no 时 ASS/SSA 与 SUP 位图不受影响。
        // 数字统一 invariant culture，避免中文系统把小数点写成逗号。
        string F(double v) => v.ToString("0.############", CultureInfo.InvariantCulture);
        string color = (d.SubColor ?? string.Empty).Trim().Trim('\'', '"');
        if (color.Length == 0) color = "#FFFFFFFF";
        // mpv.conf 里 # 是注释符：#RRGGBB 必须加引号，否则整行被忽略（实测 sub-color 回落到白色）。
        if (color.StartsWith("#")) color = "'" + color + "'";
        string[] subKeys =
        {
            "sub-font", "sub-color", "sub-font-size", "sub-line-spacing", "sub-bold", "sub-italic",
            "sub-outline-size", "sub-shadow-offset", "sub-margin-x", "sub-margin-y", "sub-ass-override",
        };
        string[] subVals =
        {
            (d.SubFont ?? string.Empty).Trim().Length == 0 ? "Microsoft YaHei" : d.SubFont.Trim(),
            color,
            F(d.SubFontSize), F(d.SubLineSpacing), YesNo(d.SubBold), YesNo(d.SubItalic),
            F(d.SubOutlineSize), F(d.SubShadowOffset), F(d.SubMarginX), F(d.SubMarginY),
            d.SubProtectAss ? "no" : "scale",
        };
        string[] subProps =
        {
            "SubFont", "SubColor", "SubFontSize", "SubLineSpacing", "SubBold", "SubItalic",
            "SubOutlineSize", "SubShadowOffset", "SubMarginX", "SubMarginY", "SubProtectAss",
        };
        // 逐键 diff：改过、或盘上缺这个键（补齐保证面板显示 = 实际生效）才写。
        // 没改且盘上有值的不动，遵守「不覆盖别人刚写的键」的全局契约。
        FilePlan sf = null;
        for (int i = 0; i < subKeys.Length; i++)
        {
            bool missing = !m.Has(subKeys[i]);
            if (!missing && !baseline.Changed(d, subProps[i])) continue;
            sf ??= plan.For(MpvLabel, mpvPath);
            sf.Changes.Add(new KeyChange
            {
                Key = subKeys[i],
                To = subVals[i],
                Group = "字幕默认样式（仅 SRT）",
                From = missing ? string.Empty : m.Get(subKeys[i]),
                Append = missing,
            });
        }

        // ==================== 页 B · 画面（两个文件，四键成组） ====================
        // SDR 屏硬约束：只能走 HDR转SDR。底层草稿值可能是 passthrough / 逆映射 / 自定义，
        // 但盘上必须写成 tonemap，且不受自定义态保护（否则 SDR 屏会残留无效方案）。
        bool sdrOnly = !d.HdrSupported;
        int hdr = d.EffectiveHdrModeIndex;
        if (sdrOnly)
        {
            if (hdr < 0 || hdr >= HdrModes.Length)
                plan.Blockers.Add("SDR 屏 HDR 模式越界，已阻止写入");
            else
                Group(HdrLabel, hdrPath, h, "HDR 模式（SDR 屏强制转 SDR）", HdrKeys, HdrModes[hdr],
                      "HdrModeIndex", "HdrModeCustom", force: true);
        }
        else if (baseline.Changed(d, "HdrModeIndex", "HdrModeCustom") && !Guarded(d, baseline, plan, "HdrModeCustom", "HDR 模式四键"))
        {
            if (hdr < 0 || hdr >= HdrModes.Length)
                plan.Blockers.Add("HDR 模式下拉索引越界，已阻止写入");
            else
                Group(HdrLabel, hdrPath, h, "HDR 模式", HdrKeys, HdrModes[hdr],
                      "HdrModeIndex", "HdrModeCustom");
        }

        // HDR→SDR 提亮强度：hdr-autoswitch.conf 的 tonemap_strength（0 / 0.6 / 0.8 / 1.0），
        // 由 lua 在「tonemap + 系统 HDR 关闭 + HDR 片源」时换算成 target-trc/target-peak。
        // 与「HDR 模式」同文件但独立成键，互不覆盖（模式只管理 mode 那四键）。
        int hdrSdr = d.HdrSdrIndex;
        if (baseline.Changed(d, "HdrSdrIndex", "HdrSdrCustom") &&
            !Guarded(d, baseline, plan, "HdrSdrCustom", "HDR→SDR 提亮强度"))
        {
            if (hdrSdr < 0 || hdrSdr >= SettingsDraft.HdrSdrValues.Length)
                plan.Blockers.Add("HDR→SDR 提亮强度索引越界，已阻止写入");
            else
                Put(HdrLabel, hdrPath, h, "tonemap_strength", SettingsDraft.HdrSdrValues[hdrSdr],
                    "HdrSdrIndex", "HdrSdrCustom", "HDR→SDR 提亮强度");
        }

        int tone = d.ToneIndex;
        // 1.1.5：SDR 原生逆映射与色调档位共用 inverse-tone-mapping。
        // 界面档位已置灰显示「关闭」，但这一组必须写成 Tone[1]（inverse=yes / 0 / 0 / 0），
        // 否则 inverse=no 时 mpv 根本不会把 SDR 提成 HDR。
        bool nativeInverse = d.HdrSupported && d.HdrModeIndex == 2 && !d.HdrModeCustom;
        // HDR转SDR 开启时色调修复必须真的关闭（2026-11-17 用户拍板）：
        // 界面档位置灰显示关闭，反推时已被归零，diff 看不到盘上残留档位，
        // 所以盘上四键只要有一项不是目标值，就无条件写入目标值。
        // 盘上本来就干净时不动，避免「打开看一眼点确定」也制造计划条目。
        bool toneLocked = d.ToneLockedBySdr;
        // 目标态一律按「盘上必须长什么样」算，不只看下拉 diff。1.1.5 实测踩到：
        // 原生逆映射写 inverse=yes 后切回 RTX 模式，ToneIndex 仍是 0（没 diff），
        // 盘上 inverse=yes 就不会被清掉，RTX 与 inverse 同时开着。
        string[] toneTarget = null;
        if (toneLocked) toneTarget = nativeInverse ? Tone[1] : Tone[0];
        else if (!d.ToneCustom && tone >= 0 && tone < Tone.Length) toneTarget = Tone[tone];
        bool toneDirty = false;
        if (toneTarget != null)
            for (int i = 0; i < ToneKeys.Length; i++)
                if (!string.Equals(m.Get(ToneKeys[i], toneTarget[i]), toneTarget[i], StringComparison.Ordinal))
                { toneDirty = true; break; }
        bool toneShouldWrite = toneTarget != null
            ? toneDirty
            : (!toneLocked && baseline.Changed(d, "ToneIndex", "ToneCustom")
               && !Guarded(d, baseline, plan, "ToneCustom", "色调档位四键"));

        if (toneShouldWrite)
        {
            if (toneTarget == null)
                plan.Blockers.Add("色调档位下拉索引越界，已阻止写入");
            else
                Group(MpvLabel, mpvPath, m,
                      nativeInverse ? "SDR→HDR（mpv 原生逆映射）" : toneLocked ? "色调档位（已关闭）" : "色调档位",
                      ToneKeys, toneTarget, "ToneIndex", "ToneCustom", force: true);
        }

        // ==================== 真直通：tone-mapping 与「直通 / 色调档位」互斥 ====================
        // 与 setting.ahk 的 MpvSyncToneMapping() 同一套规则：MPCVR 的 Passthrough
        // 和各色调映射算法在同一个互斥下拉里，选直通就完全不做处理。mpv 里
        // clip = 不做曲线压缩（PQ 原样送显示器），spline 才是「对 HDR 内容做处理」。
        // 旧版把 spline 写死在 mpv.conf 且两组控件都不碰它，导致「色调修复关闭 +
        // 直通显示器」仍在被压暗。两个下拉共同决定这一个键，所以无条件写（force），
        // ConfWriter 自己跳过同值；force 也保证「恢复默认」一定把盘上残留的
        // spline 归位成 clip。自定义态视为需要处理，避免误判成零处理。
        // 无 HDR 显示器时 lua 启动会降级成 tonemap，必须 spline（与 setting.ahk
        // MpvSyncToneMapping 的 !HdrSupported 分支一致）；否则界面显示「HDR转SDR」
        // 却写 clip（PQ 原样送 SDR 屏），自相矛盾。
        // 1.1.5：原生逆映射必须用有 map_inverse 的曲线；libplacebo 的 clip.map_inverse
        // 是 noop，tone-mapping=clip 下 inverse-tone-mapping=yes 等于没开。
        string tm = nativeInverse ? "spline" : d.HdrSupported &&
                    d.HdrModeIndex == 0 && d.ToneIndex == 0 &&
                    !d.HdrModeCustom && !d.ToneCustom ? "clip" : "spline";
        Put(MpvLabel, mpvPath, m, "tone-mapping", tm, "ToneMapping", force: true);

        int lv = d.VideoLevelsIndex;
        if (baseline.Changed(d, "VideoLevelsIndex", "VideoLevelsCustom") && !Guarded(d, baseline, plan, "VideoLevelsCustom", "video-output-levels"))
        {
            if (lv < 0 || lv >= SettingsDraft.LevelsValues.Length)
                plan.Blockers.Add("视频输出范围下拉索引越界，已阻止写入");
            else
                Put(MpvLabel, mpvPath, m, "video-output-levels", SettingsDraft.LevelsValues[lv],
                    "VideoLevelsIndex", force: true);
        }
        Put(HdrLabel, hdrPath, h, "only_fullscreen", YesNo(d.OnlyFullscreen), "OnlyFullscreen");

        // 拖动边框是否锁窗口比例。只管窗口矩形；画面比例由 --keepaspect 另行控制，
        // 所以关掉它不会把画面拉变形，只会出现黑边。
        Put(MpvLabel, mpvPath, m, "keepaspect-window", YesNo(d.KeepWindowAspect), "KeepWindowAspect");

        // 拖动窗口是否吸附屏幕边缘（Windows 专有）。与 keepaspect-window 一样是窗口层选项，
        // 改完即时生效于下一次拖动，但要重开窗口才不吃启动时读到的旧值。
        Put(MpvLabel, mpvPath, m, "snap-window", YesNo(d.SnapWindow), "SnapWindow");

        // 1.0.2：RTX 增强的硬前提（2026-11-18 补全——之前只弹警告、不真正禁用）。
        // d3d11vpp 在 mpv 0.42 + RTX 5070 上，d3d11va / auto-copy / 纯软解都能启用驱动扩展，
        // 所以不按 hwdec 拦截。真正的硬前提按「是否静态」分两类处理：
        //   ① 静态前提=NVIDIA App 总开关 + 硬件存在（注册表 SuperResolution / TrueHDR，扫全槽位）。
        //      关了不会自己变好，必须去 NVIDIA App 开——所以写盘强制写 no，不只是提示。
        //   ② 动态前提=Windows HDR（Win+Alt+B 即切，CCD API 直读）。只置灰 + 提示，
        //      绝不写 no：用户开了 HDR 后 Lua 按 video-target-params 自动生效，不必回来重设。
        // 具体写盘值由 SettingsDraft.Rtx{Vsr,Hdr}EnabledForWrite 统一给出（草稿开关 && 静态前提），
        // 写 MyMPC.conf 时用它，保证界面置灰、配置值、警告三方一致。
        if (!d.RtxVsrEligible && d.RtxVsr)
            plan.Warnings.Add(d.NvVsrAppRaw < 0
                ? "RTX 超分辨率已自动禁用：未检测到 NVIDIA 驱动注册表开关（硬件不支持 / 未装 NVIDIA App），将写入 rtx_vsr=no"
                : "RTX 超分辨率已自动禁用：NVIDIA App「超分辨率」总开关为关，将写入 rtx_vsr=no；到 NVIDIA App → 视频里打开后重开设置程序即可恢复");
        if (!d.RtxHdrEligible && d.RtxHdr)
            plan.Warnings.Add(d.NvHdrAppRaw < 0
                ? "RTX Video HDR 已自动禁用：未检测到 NVIDIA 驱动注册表开关（硬件不支持 / 未装 NVIDIA App），将写入 rtx_hdr=no"
                : "RTX Video HDR 已自动禁用：NVIDIA App「RTX Video HDR」总开关为关，将写入 rtx_hdr=no；到 NVIDIA App → 视频里打开后重开设置程序即可恢复");
        // Windows HDR 关：只提示，不写 no（动态状态，Lua 运行时自己判）
        if (d.RtxHdr && d.RtxHdrEligible && !d.WindowsHdrEnabled)
            plan.Warnings.Add("Windows HDR 当前未开启：RTX Video HDR 开关已置灰，播放时由脚本自动跳过；配置保留 yes，按 Win+Alt+B 开 HDR 后即刻生效，无需回来重设");

        // ==================== 页 C · 音频 / 音效（阶段 ④） ====================
        int ch = d.AudioChannelsIndex;
        // 2026-11-26（1.0.8）：算出写盘后实际生效的 audio-channels，af 链的下混节跟随它。
        // 不能只看「本次有没有改这个键」——盘上已经是 stereo 时，即使这次只改截图格式，
        // 也得保证下混节在；盘上是自定义值（Guarded 跳过写入）时则不能被下拉索引带偏。
        string effectiveChannels = m.Get("audio-channels", "auto");
        if (baseline.Changed(d, "AudioChannelsIndex", "AudioChannelsCustom") && !Guarded(d, baseline, plan, "AudioChannelsCustom", "audio-channels"))
        {
            if (ch < 0 || ch >= SettingsDraft.ChannelsValues.Length)
                plan.Blockers.Add("声道输出下拉索引越界，已阻止写入");
            else
            {
                effectiveChannels = SettingsDraft.ChannelsValues[ch];
                Put(MpvLabel, mpvPath, m, "audio-channels", effectiveChannels,
                    "AudioChannelsIndex", force: true);
            }
        }
        bool wantDownmix = string.Equals(effectiveChannels, "stereo", StringComparison.OrdinalIgnoreCase);

        // 1.2.3：独占输出（mpv.conf: audio-exclusive，出厂默认关）。配合声道输出 5.1 / 7.1 才能
        // 绕过系统混音器拿到原始多声道（2026-12-20 真 mpv 实测：Realtek USB 扬声器独占 + 7.1 →
        // 8ch s32、+ 5.1 → 6ch s32，共享模式即使写 7.1 也被系统降到 2ch float）。
        // 出厂态 = 没有这一行（缺键即 mpv 默认 no）：干净配置上 --default 不追加 audio-exclusive=no；
        // 只有盘上已有该键、或用户打开开关时才写（关掉已有 yes 时写显式 no）。
        if (m.Has("audio-exclusive") || d.AudioExclusive)
            Put(MpvLabel, mpvPath, m, "audio-exclusive", YesNo(d.AudioExclusive), "AudioExclusive");
        string chTrim = (effectiveChannels ?? string.Empty).Trim();
        if (!d.AudioExclusive &&
            (string.Equals(chTrim, "5.1", StringComparison.OrdinalIgnoreCase) ||
             string.Equals(chTrim, "7.1", StringComparison.OrdinalIgnoreCase)))
            plan.Warnings.Add($"声道输出选了 {chTrim} 但「独占输出」关闭：共享模式下系统混音器会按扬声器布局降混，多声道出不来；要原始多声道请同时打开「音频 → 独占输出」");

        // 音量上限 100%（2026-11-16 用户要求）：音效驱动 1.0 自身增益已经足够，再叠超过 100%
        // 的软件音量只会削波破音，所以出厂就压上限。
        // 关闭时写 130 而不是删行：删了之后盘上没这个键，打开时只能按「默认打开」反推，
        // 用户关掉的状态下次又被显示成打开，还会每次保存重复写一遍。写显式 130 才能稳定往返。
        // 缺键同样补（照注册表六键的做法）：读盘时缺键按「打开」显示，盘上却还是 mpv 的 130，
        // 等于界面骗人；所以老配置第一次保存就把它补上。
        PutOrFill(MpvLabel, mpvPath, m, "volume-max", d.VolumeCap100 ? "100" : "130", "VolumeCap100");

        // 自动加载同目录同名外部音频：开 = exact，关 = no。缺键也补（本包默认开，
        // 而 mpv 原生默认 no，不补就是界面显示开、实际不加载）。
        PutOrFill(MpvLabel, mpvPath, m, "audio-file-auto", d.ExternalAudioAuto ? "exact" : "no", "ExternalAudioAuto");

        // af=bassmax 是本包的不变量（2026-11-15 用户定调）：MPV 有专属音效，
        // 「音效开关」只改 HKCU\Software\BassMax\Enabled，绝不能把 bassmax 从滤镜链里摘掉。
        // 所以这里没有「关」的分支：每次写盘都无条件补回，--default 与导入同样会走。
        // 导出导入 / 恢复默认 / 用户手工删掉 af 行，都靠这一处兜底。
        // 2026-11-26（1.0.8）：声道选 stereo（2声道）时同步把下混插到 bassmax 之前；
        // 其余声道（含自定义 5.1）一律不插，保持原始多声道进音效。
        EnsureAfChain(plan, s, wantDownmix);

        // 注册表六键：改过的才写；缺失的一律补齐（DShow 侧缺任意一个会整批忽略）
        var reg = s.BassMax;
        void Reg(string key, string desired, string prop)
        {
            bool missing = !reg.Has(key);
            bool changed = prop is not null && baseline.Changed(d, prop);
            if (!missing && !changed) return;

            string old = reg.Get(key, string.Empty);
            if (!missing && BassMaxStore.SameValue(old, desired)) return;

            plan.Registry.Changes.Add(new RegChange
            {
                Key = key,
                From = old,
                To = desired,
                Group = "BassMax 音效",
                Fill = missing,
            });
        }

        Reg("Bass", BassMaxStore.Format("Bass", d.Bass), "Bass");
        Reg("Treble", BassMaxStore.Format("Treble", d.Treble), "Treble");
        Reg("Drive", BassMaxStore.Format("Drive", d.Drive), "Drive");
        Reg("Preset", BassMaxStore.Format("Preset", d.PresetIndex), "PresetIndex");
        Reg("Enabled", d.BassMaxEnabled ? "1" : "0", "BassMaxEnabled");
        Reg("TrayIcon", reg.Get("TrayIcon", "1"), null);   // 没有对应控件：只补缺，不改用户设的值

        // ==================== 页 D · 截图 ====================
        int fmt = d.ShotFormatIndex;
        string diskFmt = m.Get("screenshot-format", "jpg");
        if (!SettingsDraft.IsFormatSupported(diskFmt))
        {
            // 盘上还是 webp / avif / jxl：这些格式的编码器库（libwebp / libaom /
            // libsvtav1 / libjxl）2026-11-16 已从构建里裁掉，留着只会让截图直接失败。
            // 无条件写回 jpg，不等用户去动下拉（界面上它已经显示成 JPG 了）。
            Put(MpvLabel, mpvPath, m, "screenshot-format", SettingsDraft.FormatValues[0],
                "ShotFormatIndex", force: true);
        }
        else if (baseline.Changed(d, "ShotFormatIndex", "ShotFormatCustom") && !Guarded(d, baseline, plan, "ShotFormatCustom", "screenshot-format"))
        {
            if (fmt < 0 || fmt >= SettingsDraft.FormatValues.Length)
                plan.Blockers.Add("截图格式下拉索引越界，已阻止写入");
            else
                Put(MpvLabel, mpvPath, m, "screenshot-format", SettingsDraft.FormatValues[fmt],
                    "ShotFormatIndex", force: true);
        }
        Put(MpvLabel, mpvPath, m, "screenshot-high-bit-depth", YesNo(d.HighBitDepth), "HighBitDepth");

        if (baseline.Changed(d, "ShotDirIndex", "ShotDirPath"))
        {
            string dir = ResolveShotDir(d, s.Locator.ConfigDir, out string pathError);
            if (pathError.Length > 0)
                plan.Blockers.Add(pathError);
            else
                Put(MpvLabel, mpvPath, m, "screenshot-dir", dir, "ShotDirIndex", force: true);
        }

        // ==================== 页 A · 纯音频封面（阶段 ⑤） ====================
        // V1 里唯一一处「新建文件 + 整文件重写」：条件 profile 是带段落的结构，逐键替换没有意义，
        // 而且首次启用时 cover-art.conf 根本不存在。include 行只补缺，绝不覆盖用户已有的 include。
        //
        // 放在所有其它键之后：要等这批改动算完，才知道「用户这次是不是真的在保存」。
        // 缺文件就补，是 1.2 节的要求，但不能「打开看一眼就写盘」——所以仅在本次确实有其它改动时才顺带补。
        // 1.2.1：「只显示封面」恢复 1.2.0 删掉的 autofit-larger（封面原始大小 + 上限）；
        // 「简约音乐卡片」继续写 geometry（档位 + 加宽后的尺寸）。两种结构互斥，
        // geometry 一在就会压过 autofit-larger，所以整文件重写而不是逐键替换。
        bool coverMissing = !s.CoverArt.Exists || !m.HasInclude("cover-art.conf");
        bool coverChanged = baseline.Changed(d, "CoverModeIndex", "WidenMusicPanel",
                                             "MusicSizeIndex", "CoverOriginal", "CoverMax");
        bool otherChanges = plan.KeyCount > 0 || plan.Registry.HasChanges || coverChanged;
        // 盘上那份如果还带着 1.2.0 的固定 geometry / 1.0.8 时代的 autofit-larger，按当前草稿纠正。
        // 仍然要等 otherChanges：单纯打开设置程序不写盘。
        string coverNl = s.CoverArt.Exists && !s.CoverArt.Crlf ? "\n" : "\r\n";
        string coverWant = BuildCoverArt(d, coverNl, plan);
        bool coverStale = s.CoverArt.Exists && !Same(s.CoverArt.RawText, coverWant);

        if ((coverMissing || coverStale) && otherChanges)
        {
            var cover = plan.For(CoverLabel, s.Locator.CoverArtConf);
            cover.NewContent = coverWant;
            cover.IsCreate = !s.CoverArt.Exists;
            cover.WholeFileKind = "封面条件 profile";

            // include 是"启用封面 profile"的开关，没有它整个文件都是死配置
            if (!m.HasInclude("cover-art.conf"))
                plan.For(MpvLabel, mpvPath).Changes.Add(new KeyChange
                {
                    Key = "include",
                    To = "~~/cover-art.conf",
                    Append = true,
                    AppendOnly = true,   // include 可能已有多行，只追加、不改别人那几行
                });

            plan.Warnings.Add(!s.CoverArt.Exists
                ? "cover-art.conf 尚未创建，本次将新建"
                : coverMissing
                    ? "cover-art.conf 已存在但未接入（mpv.conf 缺 include 行），本次将补回并按其内容重写"
                    : "cover-art.conf 与当前封面模式/窗口档位不一致，本次按当前结构重写");
        }

        // ==================== 页 B · 着色器清单（1.1.7，独立 conf + include） ====================
        // 不把 glsl-shaders-append 写进 mpv.conf：它是可重复 list 键，ConfWriter 按 key
        // 整批替换会互相冲掉。改为 EXE 独占整文件写 script-opts/mympc-shaders.conf，
        // mpv.conf 只用一行 include 引入；include 用 AppendOnly，绝不动别人的 include 行。
        // ShaderSelection 变化 → 重写清单；清单文件缺失但有选择 → 顺带补建并补 include。
        bool shaderChanged = baseline.Changed(d, "ShaderSelection");
        // 全关且清单文件不存在时不动盘（出厂默认就是没有这个文件的状态）。
        // 只有「用户勾了着色器但文件/接入缺失」或「清单已存在需要按新勾选重写」才动手。
        var selNow = (d.ShaderSelection ?? string.Empty)
            .Split('|', StringSplitOptions.RemoveEmptyEntries)
            .Select(x => x.Trim())
            .Where(x => x.Length > 0 && x.EndsWith(".glsl", StringComparison.OrdinalIgnoreCase))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .OrderBy(x => x, StringComparer.OrdinalIgnoreCase)
            .ToList();
        bool shaderNeedsWrite = shaderChanged
                                || (s.Shaders.Exists && !m.HasInclude("script-opts/mympc-shaders.conf"))
                                || (s.Shaders.Exists && selNow.Count == 0 && s.Shaders.GetAll("glsl-shaders-append").Count > 0);
        if (shaderNeedsWrite)
        {
            var sel = selNow;
            string nl = s.Shaders.Exists && !s.Shaders.Crlf ? "\n" : "\r\n";
            var sb = new System.Text.StringBuilder();
            sb.Append("# MyMPC 着色器启用清单 · 由 MPV 简单设置独占生成，请勿手工编辑").Append(nl);
            sb.Append("# 勾选在「画面 → 着色器」里改；默认全部关闭").Append(nl);
            foreach (var f in sel)
                sb.Append("glsl-shaders-append=~~/shaders/").Append(f).Append(nl);

            string want = sb.ToString();
            if (!s.Shaders.Exists || !Same(s.Shaders.RawText, want))
            {
                var sh = plan.For(ShadersLabel, s.Locator.ShadersConf);
                sh.NewContent = want;
                sh.IsCreate = !s.Shaders.Exists;
                sh.WholeFileKind = "着色器启用清单";
            }
            if (!m.HasInclude("script-opts/mympc-shaders.conf"))
                plan.For(MpvLabel, mpvPath).Changes.Add(new KeyChange
                {
                    Key = "include",
                    To = "~~/script-opts/mympc-shaders.conf",
                    Append = true,
                    AppendOnly = true,
                    Group = "着色器清单接入",
                });
            if (!shaderChanged && sel.Count > 0)
                plan.Warnings.Add("着色器清单文件缺失或未接入，本次按当前勾选重建并补回 include 行");
        }

        // ==================== 页 E · 快捷键（input.conf，阶段 ⑥） ====================
        // 只写用户改动过的行：默认态不写、留空态不写、清空自定义行 = 删行（恢复默认）。
        // 定位按「动作对应的规范命令串」，其余行（注释 / 键序列 / 分号多命令 / 别人的绑定）一律原样保留。
        string inputPath = s.Locator.InputConf;
        var editedShortcuts = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var row in d.Shortcuts.Rows)
        {
            var (wasPresent, wasKey) = baseline.Shortcut(row.Id);
            bool nowPresent = row.Present && row.Key.Length > 0;
            string nowKey = nowPresent ? row.Key : string.Empty;
            string oldKey = wasPresent ? wasKey : string.Empty;

            if (wasPresent == nowPresent && string.Equals(oldKey, nowKey, StringComparison.Ordinal)) continue;

            editedShortcuts.Add(row.Id);
            plan.For(InputLabel, inputPath).InputEdits.Add(new InputEdit
            {
                Command = row.Command,
                Action = row.Action,
                OldKey = oldKey,
                NewKey = nowKey,
            });
        }

        // 冲突：只有本次真的动过其中一行才阻止写入；文件里原本就有的重复键降级成提示，
        // 否则「打开就改个别页」会被别人的历史绑定拖住，整批写不了。
        foreach (var c in d.Shortcuts.ConflictList)
        {
            bool touched = editedShortcuts.Contains(c.A.Id) || editedShortcuts.Contains(c.B.Id);
            string msg = "快捷键冲突：" + c.Text;
            if (touched) plan.Blockers.Add(msg + "，已阻止写入");
            else plan.Warnings.Add(msg + "（input.conf 里原本如此，本次未改动，不阻止写入）");
        }

        foreach (var cover in d.Shortcuts.CoverList)
        {
            if (!editedShortcuts.Contains(cover.Row.Id)) continue;
            plan.Warnings.Add($"快捷键：{cover.Row.Action} 改为 {ShortcutKeys.Display(cover.Row.Key)} 会覆盖「{cover.Target.Action}」的默认键" +
                              "（强绑定覆盖弱绑定，允许保存）");
        }

        // ==================== 页 A · 无封面信息窗 / Alt+4 屏幕比例 / 单实例（阶段 ⑦） ====================
        // 四层落点（1.6 / 6.13）：
        //   窗口   audio-info.conf + mpv.conf 的 include 行
        //   界面   scripts\MyMPC_ui.lua（EXE 整文件生成，字节相同就不写）
        //   开关   script-opts\MyMPC.conf 与 fit90.conf
        //   固定键 mpv.conf 的 input-ipc-server=MyMPC_mpv（不随开关增删）
        //
        // 与 cover-art 一样，放在其它键算完之后：要等这批改动算完，才知道「用户这次是不是真的在保存」。
        bool uiChanged = baseline.Changed(d, "NoArtUi", "FitRatio", "AllowMultiInstance", "SubAutoReload",
                                          "OsdProgress", "FsClock", "FsClockPosIndex", "KeepWindowSize",
                                          "CoverModeIndex", "WidenMusicPanel", "MusicSizeIndex",
                                          "RtxVsr", "RtxHdr", "RtxVsrLimitIndex", "RtxHdrPeakIndex",
                                          // 1.0.7：缩略图参数改动要触发 thumbnails.conf 重写。
                                          "ThumbCols", "ThumbRows", "ThumbMaxWidth", "ThumbGap");
        // 前提不满足时开关在反推阶段已被归零，baseline 捕获到的就是归零值，diff 看不到
        // 「盘上 yes → 应该 no」这一步。这里直接比 MyMPC.conf 的现值：若静态前提不合格
        // 而盘上还写着 yes，即使 diff 为空也要重写，把残留的 yes 纠正成 no。
        // Windows HDR 不在此列——它是动态的，盘上 yes 是合法值。
        bool DiskOptYes(string key)
            => string.Equals(s.MyMpcOpts.Get(key, "yes"), "yes", StringComparison.OrdinalIgnoreCase);
        bool rtxStale =
            (!d.RtxVsrEnabledForWrite && DiskOptYes("rtx_vsr"))
            || (!d.RtxHdrEnabledForWrite && DiskOptYes("rtx_hdr"))
            // 1.1.5：原生逆映射选中时，即便草稿侧漏了互斥，盘上的 rtx_hdr=yes 也要纠正。
            || (nativeInverse && DiskOptYes("rtx_hdr"));
        uiChanged |= rtxStale;
        bool wiringMissing = !s.MyMpcOpts.Exists || !s.Fit90.Exists || !s.LuaExists
                             || !s.Thumbnails.Exists || !s.Locator.ThumbnailsLuaFileExists
                             || (d.NoArtUi && (!s.AudioInfo.Exists || !m.HasInclude("audio-info.conf")))
                             || !m.Has("input-ipc-server");
        bool pendingChanges = plan.KeyCount > 0 || plan.Registry.HasChanges
                              || plan.WholeFileCount > 0 || plan.InputEditCount > 0;

        if (uiChanged || (wiringMissing && pendingChanges))
        {
            double rawRatio = Math.Round(d.FitRatio);
            if (rawRatio < 20 || rawRatio > 100)
            {
                plan.Blockers.Add($"Alt+4 屏幕比例 {rawRatio:0}% 超出 20–100，已阻止写入");
            }
            else
            {
                int ratio = (int)rawRatio;
                if (Math.Abs(d.FitRatio - ratio) > 0.001)
                    plan.Warnings.Add($"Alt+4 屏幕比例 {d.FitRatio:0.##}% 已取整为 {ratio}%");

                // 只有「要显示的」才建 audio-info.conf；关掉时保留已有文件，只摘 include 行
                if (d.NoArtUi)
                    AddWhole(AudioInfoLabel, s.Locator.AudioInfoConf, s.AudioInfo.Exists, s.AudioInfo.RawText,
                             BuildAudioInfo(), "无封面窗口 profile");

                AddWhole(MyMpcLabel, s.Locator.MyMpcOpts, s.MyMpcOpts.Exists, s.MyMpcOpts.RawText,
                         BuildMyMpcConf(d), "脚本开关");
                AddWhole(FitLabel, s.Locator.Fit90Conf, s.Fit90.Exists, s.Fit90.RawText,
                         BuildFit90(ratio), "Alt+4 屏幕比例");
                AddWhole(LuaLabel, s.Locator.MyMpcLua, s.LuaExists, s.LuaText,
                         LuaSource(), "脚本");

                // 1.0.7：n*m 缩略图脚本 + 参数。mpv.exe 真实路径写进 conf，口径与 Assoc 一致。
                AddWhole(ThumbLabel, s.Locator.ThumbnailsConf, s.Thumbnails.Exists, s.Thumbnails.RawText,
                         BuildThumbnailsConf(d, s.Locator.MpvExe), "缩略图参数");
                string thumbLuaOnDisk = s.Locator.ThumbnailsLuaFileExists
                    ? File.ReadAllText(s.Locator.ThumbnailsLua, Encoding.UTF8) : null;
                AddWhole(ThumbLuaLabel, s.Locator.ThumbnailsLua, s.Locator.ThumbnailsLuaFileExists, thumbLuaOnDisk,
                         ThumbnailsLuaSource(), "缩略图脚本");

                bool hasInclude = m.HasInclude("audio-info.conf");
                if (d.NoArtUi && !hasInclude)
                {
                    plan.For(MpvLabel, mpvPath).Changes.Add(new KeyChange
                    {
                        Key = "include",
                        To = "~~/audio-info.conf",
                        Append = true,
                        AppendOnly = true,   // 与 cover-art 同理：只加自己这一行，不碰别人的 include
                    });
                }
                else if (!d.NoArtUi && hasInclude)
                {
                    plan.For(MpvLabel, mpvPath).Changes.Add(new KeyChange
                    {
                        Key = "include",
                        MatchValue = "~~/audio-info.conf",
                        Remove = true,       // 只删这一行；include 是别人的可能有好几行
                    });
                }

                if (!m.Has("input-ipc-server"))
                {
                    plan.For(MpvLabel, mpvPath).Changes.Add(new KeyChange
                    {
                        Key = "input-ipc-server",
                        To = PipeName,
                        Append = true,
                    });
                }

                if (!uiChanged)
                    plan.Warnings.Add("脚本 / 配置文件不齐（缺 MyMPC.conf、fit90.conf、MyMPC_ui.lua 或 include 行），本次顺带补齐");
            }
        }

        // 缺键追加提示，便于结果窗口解释「为什么会多出一行」
        // include 是天然可缺的（0 行也合法），不放进提示区，否则看起来像个问题
        foreach (var f in plan.Files)
            foreach (var c in f.Changes)
                if (c.Append && !c.AppendOnly && !c.Remove)
                    plan.Warnings.Add($"{f.Label} 缺少 {c.Key}，将追加到文件末尾");

        return plan;

        // 整文件写：内容与磁盘一致就什么都不做（用户没改、或外面已经写成一样）
        void AddWhole(string label, string path, bool exists, string have, string desired, string kind)
        {
            if (exists && Same(have, desired)) return;
            var f = plan.For(label, path);
            f.NewContent = desired;
            f.IsCreate = !exists;
            f.WholeFileKind = kind;
        }
    }

    /// <summary>
    /// 保证 mpv.conf 的 af 链里挂着 bassmax。这是「MPV 专属音效」的落点：
    /// 滤镜常驻，开关只改注册表 Enabled，所以这里只有「补」没有「删」。
    /// 1.0.8：downmix=true 时再把 aresample 下混插到 bassmax 之前，
    /// 让「2声道」这个选择在滤镜链里真的生效，而不只是改 AO 协商。
    ///
    /// 不整行覆盖——af 是逗号分隔的滤镜链，用户可能挂了 scaletempo2 / lavfi=[...]，
    /// 必须走 AfChain.Merge 增删一节。Transform 让 ConfWriter 写前重读磁盘最新值再合并，
    /// 避免打开设置程序之后用户又手工改过 af 时被快照里的旧值冲掉。
    /// </summary>
    private static void EnsureAfChain(WritePlan plan, ConfigSnapshot s, bool downmix)
    {
        var m = s.Mpv;
        string current = m.Get("af", "");
        string target = AfChain.Merge(current, true, downmix);

        // 链已一致：一个字节都不动，保证「只改截图格式」这种操作零额外写入
        if (string.Equals(target, current, StringComparison.Ordinal)) return;

        plan.For(MpvLabel, s.Locator.MpvConf).Changes.Add(new KeyChange
        {
            Key = "af",
            To = target,
            Group = "音效滤镜（常驻）",
            From = m.Has("af") ? current : string.Empty,
            Append = !m.Has("af"),
            Transform = fresh => AfChain.Merge(fresh, true, downmix),
        });

        if (!string.IsNullOrWhiteSpace(m.Get("audio-spdif", "")))
            plan.Warnings.Add("检测到 audio-spdif 比特流直通：与 BassMax 互斥，但 af=bassmax 仍按本包约定保留；" +
                              "要旁通请按 Ctrl+b 或把注册表 Enabled 置 0");
    }

    /// <summary>自定义态保护：控件已置灰，但「重置」会清掉标志，必须在写盘前再拦一次，绝不覆盖手工标定值。</summary>
    private static bool Guarded(SettingsDraft d, DraftBaseline baseline, WritePlan plan,
                                string customProp, string what)
    {
        bool wasCustom = baseline.WasCustom(customProp);
        bool isCustom = IsCustom(d, customProp);
        if (!wasCustom && !isCustom) return false;
        plan.Warnings.Add($"打开时检测到非预设值（{what}）：已跳过写入，不覆盖手工设置");
        return true;
    }

    private static bool IsCustom(SettingsDraft d, string name)
    {
        var p = typeof(SettingsDraft).GetProperty(name, System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.Instance);
        return p?.GetValue(d) is bool b && b;
    }

    private static string YesNo(bool v) => v ? "yes" : "no";

    /// <summary>
    /// cover-art.conf 的完整内容（EXE 独占，固定结构）。
    /// profile-cond 只认「当前视频轨本身是图」这一条：实测 not video / video-params==nil 在正常视频上也会误触发；
    /// profile-restore=copy 保证从纯音频切到视频时把封面相关键还原，不改视频播放行为。
    ///
    /// 1.2.1 口径：
    ///   · 简约音乐卡片（默认）= geometry 按档位/加宽计算（1300x700 / 1500x700 / 2200x1200 / 2560x1200），
    ///     封面由 Lua 用 video-zoom / video-pan 摆进左半区；
    ///   · 只显示封面 = 恢复 1.2.0 删掉的 autofit-larger，按封面原始尺寸开窗、超过上限才缩。
    /// 两种窗口控制键不能共存：geometry 恒优先于 autofit-larger，所以这里二选一。
    /// </summary>
    private static string BuildCoverArt(SettingsDraft d, string nl, WritePlan plan)
    {
        var lines = new List<string>
        {
            "# 由 MPV 设置 EXE 管理：纯音频封面显示，勿手工改动段落名",
            "[cover-art]",
            // 1.2.2：界面档位统一由 MyMPC_ui.lua 裁决并写进 user-data/mympc-ui：
            //   "cover" = 有封面的纯音频（卡片 / 仅封面）。
            // 不再用 current-tracks/video/image：它要等 file-loaded（实测 0.18s）才更新，
            // 而 VO 在 0.145s 就照未命中 profile 的默认尺寸开窗 → 双击打开先闪 1200x450 /
            // 202x180 再跳最终尺寸。Lua 看 track-list（0.02s 带 image 标记）提前定档。
            // profile-restore=copy-equal 而不是 copy：退出时 copy 会把 geometry 还原成空值，
            // 切换瞬间窗口先缩成 mpv 默认 960x540 再弹回；copy-equal 只在值仍等于 profile
            // 写入值时才还原——切到 [no-art] 已写 1200x450 时不碰 geometry，zoom/pan 照常还原。
            "profile-cond=p[\"user-data/mympc-ui\"] == \"cover\"",
            "profile-restore=copy-equal",
            // 旧值 downscale-big 只缩不放，拖大窗口只多黑边，已弃用（1.0.7 曾误用它）
            "video-unscaled=no",
        };

        int mode = d.CoverModeIndex == 1 ? 1 : 0;
        if (mode == 1)
        {
            // 1.2.1：恢复 1.2.0 删掉的两个开关。上限越界直接拦，非百整数吸附并给提示。
            double max = d.CoverMax;
            if (double.IsNaN(max) || max < 400 || max > 1600)
            {
                plan.Blockers.Add($"封面窗口上限 {d.CoverMax:0.##} 超出 400–1600，已阻止写入");
                max = 1200;
            }
            if (Math.Abs(max - Math.Round(max / 100) * 100) > 0.001)
            {
                plan.Warnings.Add($"封面窗口上限 {max:0.##} 已吸附到 100 的整数倍");
                max = Math.Round(max / 100) * 100;
            }
            if (d.CoverOriginal)
                lines.Add("autofit-larger=" + (int)Math.Round(max) + "x" + (int)Math.Round(max));
            // CoverOriginal=false：不写任何窗口键，mpv 按封面原始尺寸开窗（1.1.5 同款）。
        }
        else
        {
            var (w, h) = MusicSizeFor(d);
            lines.Add($"geometry={w}x{h}");
            // 1.2.2：卡片模式下把首帧就需要的封面缩放/位移写进 profile。
            // 根因：Lua 的 file-loaded 回调在首帧渲染之后才拿到核心锁，靠 Lua 设 video-zoom/pan
            // 必然先露出「仅封面居中」的一帧再跳到卡片。这里按正方形封面的初始位置静态写死，
            // 加载后 Lua 的 art_pin 再按实际封面比例/窗口尺寸微调（差异极小，肉眼无感）。
            // 数值与 MyMPC_ui.lua 的 art_zoom()/art_pan() 同源：ART_LEFT=64，artwork=1100 或 0.86h。
            double artW = h >= 1000 ? 1100 : h * 0.86;
            double zoom = Math.Log(artW / h, 2.0);
            double pan = (64 + artW / 2 - w / 2.0) / artW;
            double left = (w - artW) / 2 + pan * artW;
            if (left > 64) left = 64; else if (left < 4) left = 4;
            pan = (left - (w - artW) / 2) / artW;
            lines.Add("video-zoom=" + zoom.ToString("0.######", CultureInfo.InvariantCulture));
            lines.Add("video-pan-x=" + pan.ToString("0.######", CultureInfo.InvariantCulture));
        }
        return string.Join(nl, lines) + nl;
    }

    /// <summary>音乐卡片窗口像素尺寸；加宽只加右侧，封面与左侧区域不动。</summary>
    private static (int w, int h) MusicSizeFor(SettingsDraft d)
    {
        int size = d.MusicSizeIndex == 1 && d.MusicSizeInteractive ? 1 : 0;
        return (SettingsDraft.MusicBaseW[size] + (d.WidenMusicPanel ? SettingsDraft.MusicWidenPx[size] : 0),
                SettingsDraft.MusicBaseH[size]);
    }

    /// <summary>
    /// audio-info.conf 的完整内容（EXE 独占，固定结构）。
    /// 两条都是实测结论，别"优化"回去：
    ///   · 条件里不能带 audio-params：loadfile 期间它会短暂变 nil，条件抖动 → profile 被 Restoring，
    ///     force-window 一起回退 → 窗口销毁重建，就是「单实例转发后窗口回到 960x540」的真正成因；
    ///   · 纯音频在 mpv 原生行为下**根本不创建窗口**，所以必须在 profile 里 force-window=yes。
    ///
    /// 1.2.0：无文件窗与 [no-art] 解绑。
    ///   [no-art] 原来的条件只有「没有视频轨」，而「还没载入任何文件」同样没有视频轨，
    ///   于是空窗被一起套成 1200x450（实测 idle 时 idle-active=true、path=nil，osd 1200x450）。
    ///   现在把两者判据拆成互斥的一对：
    ///     [no-art]  = 没有视频轨 且 不在 idle（真实的无封面音频）
    ///     [no-file] = idle-active == true（启动后未载入文件 / 文件关掉后的空窗）
    ///   用 idle-active 而不是 path == nil：loadfile 期间/换集间隙 path 会短暂为空，
    ///   拿 path 判会跟着抖（同上面 audio-params 的坑），idle-active 只在真 idle 时为真。
    ///   两个 profile 条件互斥，不会同时命中，profile-restore=copy 的栈也就不会互相打架。
    ///   实测：idle 640x360（ml/mr=0，正好 16:9）、无封面音频 1200x450、有封面 1300x700，
    ///   且 idle → 载入文件的窗口句柄不重建。
    /// </summary>
    private static string BuildAudioInfo()
    {
        var lines = new[]
        {
            "# 由 MPV 设置 EXE 管理：无封面音频紧凑音乐页 / 空窗，勿手工改动段落名",
            "[no-art]",
            // 1.2.2：改由 MyMPC_ui.lua 写 user-data/mympc-ui="compact" 判定（无封面纯音频）。
            // 原条件依赖 current-tracks/video 摘轨时机：退出/切集瞬间抖成 true 会把窗口
            // 缩回 1200x450/640x360 再关（关闭闪小窗）。track-list 0.02s 就绪，冷启动开窗
            // 前档位已定；切集时旧档位保持到新文件 playback-restart 一帧切换。
            "profile-cond=p[\"user-data/mympc-ui\"] == \"compact\"",
            "profile-restore=copy",
            "force-window=yes",
            "geometry=1200x450",
            "osd-scale-by-window=no",
            string.Empty,
            "[no-file]",
            "profile-cond=p[\"idle-active\"] == true",
            "profile-restore=copy",
            "force-window=yes",
            "geometry=640x360",
        };
        return string.Join("\r\n", lines) + "\r\n";
    }

    /// <summary>script-opts\MyMPC.conf：MyMPC_ui.lua 的开关。</summary>
    private static string BuildMyMpcConf(SettingsDraft d)
    {
        int vlim = d.RtxVsrLimitIndex >= 0 && d.RtxVsrLimitIndex < SettingsDraft.RtxVsrLimitValues.Length
            ? d.RtxVsrLimitIndex : 2;
        int peakIdx = d.RtxHdrPeakIndex >= 0 && d.RtxHdrPeakIndex < SettingsDraft.RtxHdrPeaks.Length
            ? d.RtxHdrPeakIndex : 3;
        // 1.1.5：原生逆映射与 RTX HDR 互斥，写盘时再兜一次底（防止 patch/导入绕过 GUI）。
        bool nativeInverse = d.HdrSupported && d.HdrModeIndex == 2 && !d.HdrModeCustom;
        // Values 与下拉 Labels 同序：off=0, left=1, right=2。index 直接用，不要再 +1
        // （旧版 +1 把界面「左上角」写成 right、「右上角」写成 left）
        int fsc = d.FsClockPosIndex >= 0 && d.FsClockPosIndex < SettingsDraft.FsClockValues.Length
            ? d.FsClockPosIndex : 0;
        string fsClock = d.FsClock ? SettingsDraft.FsClockValues[fsc] : "off";
        // 1.2.1：纯音频封面模式 + 音乐卡片窗口尺寸。Lua 直接读像素值，
        // 不在 Lua 再抄一份档位表；cover-art.conf 用同一组数值写 geometry，两边不会漂移。
        int coverMode = d.CoverModeIndex == 1 ? 1 : 0;
        var (musicW, musicH) = MusicSizeFor(d);
        // 右侧内容起点取「未加宽」时的固定像素：加宽只扩右边，封面与左半区不动。
        int baseSize = d.MusicSizeIndex == 1 && d.MusicSizeInteractive ? 1 : 0;
        int musicRx = (int)Math.Round(SettingsDraft.MusicBaseW[baseSize] * 0.60);
        var lines = new[]
        {
            "# 由 MPV 设置 EXE 管理，勿手工改动（改设置请用设置程序）",
            "no_art_ui=" + YesNo(d.NoArtUi),
            "single_instance=" + YesNo(!d.AllowMultiInstance),   // UI 是「允许同时运行多个」，脚本要反过来
            "sub_autoreload=" + YesNo(d.SubAutoReload),          // 外挂字幕改动后自动重读（MyMPC_ui.lua 轮询实现）
            "osd_progress=" + YesNo(d.OsdProgress),              // 顶部细横线进度条（MyMPC_ui.lua overlay，默认开）
            "fs_clock=" + fsClock,                               // 1.1.6 全屏系统时间：off / left / right，出厂默认左（开）
            "keep_window_size=" + YesNo(d.KeepWindowSize),       // 1.1.6 切集沿用窗口大小，出厂默认关（开时才由 Lua 首集后翻 auto-window-resize）
            "cover_mode=" + SettingsDraft.CoverModeValues[coverMode], // 1.2.1 card=简约音乐卡片 / cover=只显示封面
            // 1.2.2：档位标记必须落盘——SettingsDraft.LoadFrom 读这个键反推下拉索引，
            // 1.2.1 只写像素（music_w/h/rx）导致重开程序永远显示「默认（1300×700）」。
            "music_size=" + SettingsDraft.MusicSizeValues[baseSize],
            "music_w=" + musicW.ToString(CultureInfo.InvariantCulture), // 1.2.1 音乐卡片窗口像素（含右侧加宽）
            "music_h=" + musicH.ToString(CultureInfo.InvariantCulture),
            "music_rx=" + musicRx.ToString(CultureInfo.InvariantCulture),
            "music_widen=" + YesNo(coverMode == 0 && d.WidenMusicPanel),
            // 1.0.2：NVIDIA RTX 视频增强。Lua 侧判断 Windows HDR + 分辨率上限后才真正挂 vf。
            // 静态前提（NVIDIA App 总开关 / 硬件）不满足时用 EnabledForWrite 强制写 no——
            // 草稿层已把开关归零，这里再兜一次底，防止 --default / 导入 / patch 绕过 GUI 时漏写。
            // Windows HDR 不参与：它是动态的，保留 yes，Lua 按 video-target-params 自己判。
            "rtx_vsr=" + YesNo(d.RtxVsrEnabledForWrite),
            "rtx_hdr=" + YesNo(!nativeInverse && d.RtxHdrEnabledForWrite),
            "rtx_vsr_limit=" + SettingsDraft.RtxVsrLimitValues[vlim],
            "rtx_hdr_peak=" + SettingsDraft.RtxHdrPeaks[peakIdx].ToString(CultureInfo.InvariantCulture),
            "pipe_name=" + PipeName,
        };
        return string.Join("\r\n", lines) + "\r\n";
    }

    /// <summary>
    /// script-opts\fit90.conf：Alt+4 的屏幕比例（原 fit90.lua 把 0.9 写死在代码里）。
    /// 只有 ratio 一项：这个键只在按 Alt+4 时用到，不参与「打开文件时的窗口尺寸」。
    /// </summary>
    private static string BuildFit90(int ratio)
    {
        var lines = new[]
        {
            "# 由 MPV 设置 EXE 管理，勿手工改动（改设置请用设置程序）",
            "# Alt+4：窗口 = 屏幕可用区域的 ratio%，只在按键时生效",
            "ratio=" + ratio.ToString(CultureInfo.InvariantCulture),
        };
        return string.Join("\r\n", lines) + "\r\n";
    }

    private static string _lua;
    private static string _thumbLua;
    private static string _playlistLua;
    private static string _autoListLua;
    private static string _oscLua;
    private static string _oscConf;
    private static string _oscNativeConf;

    /// <summary>1.1.0：内嵌的改版 OSC 脚本（ModernX 本地补丁）。</summary>
    /// <summary>
    /// 磁盘文件内容与出厂内容是否一致（忽略行尾差异）。读不到一律算不一致。
    /// 用在改版 OSC 资产上：程序升级后用户手里的旧脚本要能自动跟上，
    /// 否则新功能（轨道列表面板、H/W 标识）只能靠手动关一次开关才会出现。
    /// </summary>
    private static bool SameText(string path, string expected)
    {
        try
        {
            if (!File.Exists(path)) return false;
            string cur = File.ReadAllText(path).Replace("\r\n", "\n").TrimEnd('\n');
            return cur == expected.TrimEnd('\n');
        }
        catch
        {
            return false;
        }
    }

    private static string PlaylistLuaSource()
    {
        if (_playlistLua is not null) return _playlistLua;
        var asm = typeof(WritePlanBuilder).Assembly;
        using var st = asm.GetManifestResourceStream("MpvSettings.MyMPC_playlist.lua")
            ?? throw new InvalidOperationException("内嵌的 MyMPC_playlist.lua 丢失（打包问题），拒绝写空脚本");
        using var sr = new StreamReader(st, Encoding.UTF8);
        _playlistLua = sr.ReadToEnd().Replace("\r\n", "\n").TrimEnd('\n') + "\n";
        return _playlistLua;
    }

    private static string AutoListLuaSource()
    {
        if (_autoListLua is not null) return _autoListLua;
        var asm = typeof(WritePlanBuilder).Assembly;
        using var st = asm.GetManifestResourceStream("MpvSettings.MyMPC_autolist.lua")
            ?? throw new InvalidOperationException("内嵌的 MyMPC_autolist.lua 丢失（打包问题），拒绝写空脚本");
        using var sr = new StreamReader(st, Encoding.UTF8);
        _autoListLua = sr.ReadToEnd().Replace("\r\n", "\n").TrimEnd('\n') + "\n";
        return _autoListLua;
    }

    /// <summary>同目录播放列表开关文件：script-opts 只认 key=value，一行为准。</summary>
    private static string AutoListConfFor(SettingsDraft d)
        => "# 由 MpvSettings 生成，勿手改；对应「播放 → 同目录播放列表」开关\n"
         + "enabled=" + (d.AutoPlaylist ? "yes" : "no") + "\n";

    private static string OscLuaSource()
    {
        if (_oscLua is not null) return _oscLua;
        var asm = typeof(WritePlanBuilder).Assembly;
        using var st = asm.GetManifestResourceStream("MpvSettings.osc.lua")
            ?? throw new InvalidOperationException("内嵌的 osc.lua 丢失（打包问题），拒绝写空脚本");
        using var sr = new StreamReader(st, Encoding.UTF8);
        _oscLua = sr.ReadToEnd().Replace("\r\n", "\n").TrimEnd('\n') + "\n";
        return _oscLua;
    }

    /// <summary>1.1.0：改版 OSC 的选项（font=Arial；CJK 标题与 AUD/SUB 共用）。</summary>
    private static string OscConfSource()
    {
        if (_oscConf is not null) return _oscConf;
        var asm = typeof(WritePlanBuilder).Assembly;
        using var st = asm.GetManifestResourceStream("MpvSettings.osc.conf")
            ?? throw new InvalidOperationException("内嵌的 osc.conf 丢失（打包问题），拒绝写空配置");
        using var sr = new StreamReader(st, Encoding.UTF8);
        _oscConf = sr.ReadToEnd().Replace("\r\n", "\n").TrimEnd('\n') + "\n";
        return _oscConf;
    }

    /// <summary>
    /// 1.1.3：改版 OSC 选项的最终内容。除内嵌出厂的 font=Arial 外，多一行受管键
    /// mediainfo=y/n（「显示更多信息」）。旧行先全部清掉再补，避免同名键累积成两行。
    /// </summary>
    private static string OscConfFor(SettingsDraft d)
    {
        var lines = OscConfSource().Replace("\r\n", "\n").Split('\n')
            .Where(l => !l.TrimStart().StartsWith("mediainfo", StringComparison.OrdinalIgnoreCase))
            .Where(l => !l.TrimStart().StartsWith("close_after_play", StringComparison.OrdinalIgnoreCase))
            .ToList();
        while (lines.Count > 0 && lines[lines.Count - 1].Length == 0) lines.RemoveAt(lines.Count - 1);
        lines.Add(string.Empty);
        lines.Add("# 显示更多信息（视频编码/分辨率/帧率/音频编码/声道），默认开");
        lines.Add("mediainfo=" + (d.OscInfo ? "yes" : "no"));
        // 1.2.1：OSC 的「顺序」按钮运行时也按这个开关决定 idle=once/yes，
        // 免得用户在设置里关掉「播完关闭」后一点按钮又被改回去。
        lines.Add("# 顺序播放播完后关闭播放器，默认开");
        lines.Add("close_after_play=" + (d.CloseAfterPlay ? "yes" : "no"));
        return string.Join("\n", lines) + "\n";
    }

    /// <summary>
    /// 1.1.0：切回原生 OSC 时写回的 osc.conf。
    /// 不能直接删：内置 OSC 只认这个文件里的 menu_mbtn_left_command（左下角三横线按钮
    /// 打开「MPV 简单设置」），删掉等于把那个入口一起丢掉；而改版专用的 font=Arial
    /// 也不能留给内置 OSC（它会照单全收）。所以整文件还原成原生内容。
    /// </summary>
    private static string OscNativeConfSource()
    {
        if (_oscNativeConf is not null) return _oscNativeConf;
        var asm = typeof(WritePlanBuilder).Assembly;
        using var st = asm.GetManifestResourceStream("MpvSettings.osc-native.conf")
            ?? throw new InvalidOperationException("内嵌的 osc-native.conf 丢失（打包问题），拒绝写空配置");
        using var sr = new StreamReader(st, Encoding.UTF8);
        _oscNativeConf = sr.ReadToEnd().Replace("\r\n", "\n").TrimEnd('\n') + "\n";
        return _oscNativeConf;
    }

    /// <summary>1.0.7：内嵌的 scripts\thumbnails.lua，整文件写回（同 MyMPC_ui.lua 手法）。</summary>
    private static string ThumbnailsLuaSource()
    {
        if (_thumbLua is not null) return _thumbLua;
        var asm = typeof(WritePlanBuilder).Assembly;
        using var st = asm.GetManifestResourceStream("MpvSettings.thumbnails.lua")
            ?? throw new InvalidOperationException("内嵌的 thumbnails.lua 丢失（打包问题），拒绝写空脚本");
        using var sr = new StreamReader(st, Encoding.UTF8);
        _thumbLua = sr.ReadToEnd().Replace("\r\n", "\n").TrimEnd('\n') + "\n";
        return _thumbLua;
    }

    /// <summary>1.0.7：script-opts\thumbnails.conf。mpv.exe 路径由 ConfigLocator 探测写入。</summary>
    private static string BuildThumbnailsConf(SettingsDraft d, string mpvExe)
    {
        string norm = (mpvExe ?? string.Empty).Replace("\\", "/");
        var lines = new[]
        {
            "# 由 MPV 设置 EXE 管理，勿手工改动（改设置请用设置程序）",
            "# n*m 缩略图：总宽上限反推单格宽，按视频显示比例算高",
            "cols=" + Math.Max(1, Math.Min(8, d.ThumbCols)).ToString(CultureInfo.InvariantCulture),
            "rows=" + Math.Max(1, Math.Min(8, d.ThumbRows)).ToString(CultureInfo.InvariantCulture),
            "max_width=" + Math.Round(Math.Max(300, Math.Min(4000, d.ThumbMaxWidth))).ToString(CultureInfo.InvariantCulture),
            "gap=" + Math.Max(0, Math.Min(20, d.ThumbGap)).ToString(CultureInfo.InvariantCulture),
            "thumb_dir=",
            "font=",
            // 探测到的真实路径，口径与 Assoc 的 <App Paths 根>\MediaPlayer\mpv\mpv.exe 一致；
            // 空时 Lua 回退 ~~/../mpv.exe。
            "mpv_exe=" + norm,
        };
        return string.Join("\r\n", lines) + "\r\n";
    }

    /// <summary>
    /// 内嵌的 scripts\MyMPC_ui.lua。整文件生成，不做 diff：它是 EXE 独占的脚本，
    /// 逐行替换反而会把「脚本被手工改过」这种状态带进下一次运行。
    /// </summary>
    private static string LuaSource()
    {
        if (_lua is not null) return _lua;
        var asm = typeof(WritePlanBuilder).Assembly;
        using var st = asm.GetManifestResourceStream("MpvSettings.MyMPC_ui.lua")
            ?? throw new InvalidOperationException("内嵌的 MyMPC_ui.lua 丢失（打包问题），拒绝写空脚本");
        using var sr = new StreamReader(st, Encoding.UTF8);
        _lua = sr.ReadToEnd().Replace("\r\n", "\n").TrimEnd('\n') + "\n";
        return _lua;
    }

    /// <summary>换行与结尾空行不计入差异：外部编辑器另存为 CRLF 不该触发重写。</summary>
    private static bool Same(string a, string b)
        => string.Equals(Norm(a), Norm(b), StringComparison.Ordinal);

    private static string Norm(string t) => (t ?? string.Empty).Replace("\r\n", "\n").TrimEnd('\n');

    /// <summary>正斜杠 + 结尾斜杠（与 MpvNormPath 一致）。桌面 / 图片走系统 API，兼容 OneDrive 重定向。</summary>
    private static string ResolveShotDir(SettingsDraft d, string configDir, out string error)
    {
        error = string.Empty;
        string raw;
        switch (d.ShotDirIndex)
        {
            case 0: raw = Environment.GetFolderPath(Environment.SpecialFolder.Desktop); break;
            case 1: raw = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures); break;
            case 2: raw = configDir; break;
            case 3: raw = d.ShotDirPath; break;
            default:
                error = "截图保存位置下拉索引越界，已阻止写入";
                return string.Empty;
        }

        raw = (raw ?? string.Empty).Trim();
        if (raw.Length == 0)
        {
            error = "截图保存位置为空，已阻止写入";
            return string.Empty;
        }
        if (!Path.IsPathFullyQualified(raw))
        {
            error = "截图保存位置必须是绝对路径（mpv 不展开 ~~desktop/ 之类的相对路径）";
            return string.Empty;
        }
        return raw.Replace('\\', '/').TrimEnd('/') + "/";
    }

    internal static string NormPath(string p)
        => string.IsNullOrWhiteSpace(p) ? string.Empty : p.Replace('\\', '/').TrimEnd('/') + "/";
}
