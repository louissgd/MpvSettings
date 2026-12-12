using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace MpvSettings.Services;

/// <summary>
/// 着色器清单的一行：文件名 + 用途提示 + 勾选态。
/// 只列 portable_config\shaders\*.glsl（一层，不递归），README.md 不列。
/// </summary>
public sealed class ShaderItem
{
    public string File { get; set; } = string.Empty;
    public string Label { get; set; } = string.Empty;
    /// <summary>列表里显示的名字：文件名去掉 .glsl。列表按 FrankyRenderer 的观感只留名字。</summary>
    public string Name => Path.GetFileNameWithoutExtension(File);
    public string Tip { get; set; } = string.Empty;
    public bool Enabled { get; set; }
}

/// <summary>扫描 shaders 目录，按文件名推断用途提示，与草稿的勾选态拼成 UI 列表。</summary>
public static class ShaderListService
{
    public sealed record ScanResult(List<ShaderItem> Items, string StatusText)
    {
        public bool Any => Items.Count > 0;
    }

    /// <summary>
    /// 按文件名前缀给一句用途提示，与 shaders\README.md 的分类一致。
    /// 保持短：列表里它跟文件名同一行显示，写长了会被裁。RTX 二选一这类通用约束
    /// 放在卡片说明里，不逐行重复。
    /// </summary>
    private static string TipFor(string name)
    {
        string n = name.ToLowerInvariant();
        if (n.Contains("artcnn")) return "LUMA · 动画放大";
        if (n.Contains("fsrcnnx")) return "LUMA · 经典放大";
        if (n.Contains("nnedi3")) return "LUMA · 逐行放大";
        if (n.Contains("ravu")) return "LUMA · 真人片放大";
        if (n.Contains("upscale") || n.Contains("anime4k") && n.Contains("x2")) return "LUMA · 动画放大";
        if (n.Contains("krig") || n.Contains("jointbilateral") || n.Contains("ssimsuperres")) return "CHROMA · 色度重建";
        if (n.Contains("clamp") || n.Contains("restore") || n.Contains("deblur") || n.Contains("denoise") || n.Contains("nlmeans")) return "MAIN · 降噪 / 去伪影";
        if (n.Contains("sharpen") || n.Contains("cas") || n.Contains("bcas") || n.Contains("sgeds") || n.Contains("unsharp")) return "SCALED · 锐化";
        if (n.Contains("downscale")) return "MAIN · 下采样";
        if (n.Contains("pixelclip")) return "POST · 抗振铃";
        if (n.Contains("sdr_normalize")) return "色彩 · SDR 亮度归一化";
        return "GLSL 着色器";
    }

    public static ScanResult Scan(string shadersDir, string selection)
    {
        var items = new List<ShaderItem>();
        if (string.IsNullOrEmpty(shadersDir) || !Directory.Exists(shadersDir))
            return new ScanResult(items, "shaders 目录不存在 —— 随包应自带，请检查安装");

        string[] files;
        try { files = Directory.GetFiles(shadersDir, "*.glsl", SearchOption.TopDirectoryOnly); }
        catch (Exception ex) { return new ScanResult(items, "读取失败：" + ex.Message); }

        var enabled = new HashSet<string>(
            (selection ?? string.Empty).Split('|', StringSplitOptions.RemoveEmptyEntries)
                .Select(x => x.Trim()), StringComparer.OrdinalIgnoreCase);

        foreach (var path in files.OrderBy(x => Path.GetFileName(x), StringComparer.OrdinalIgnoreCase))
        {
            string name = Path.GetFileName(path);
            items.Add(new ShaderItem
            {
                File = name,
                Label = name,
                Tip = TipFor(name),
                Enabled = enabled.Contains(name),
            });
        }

        // 用户勾选了但文件不在（升级换包、手工删过）——明确提示，不静默丢勾
        var missing = enabled.Where(e => !items.Any(i => i.File.Equals(e, StringComparison.OrdinalIgnoreCase))).ToList();
        string status = items.Count == 0
            ? "shaders 目录为空 —— 没有可用着色器"
            : $"{items.Count} 个着色器 · 已启用 {items.Count(i => i.Enabled)} 个" +
              (missing.Count > 0 ? " · 注意：勾选的 " + string.Join("、", missing) + " 文件缺失" : "");
        return new ScanResult(items, status);
    }
}
