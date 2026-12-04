using System;
using System.Reflection;

namespace MpvSettings.Services;

/// <summary>
/// 版本号的唯一来源：csproj 的 InformationalVersion（剥掉 SourceLink 追加的 +commit 后缀）。
/// </summary>
/// <remarks>
/// 1.1.1 修：关于页标题原本手写 "MPV 简单设置 1.1.0"，升到 1.1.1 时漏改，
/// 而标题栏读程序集显示 "· v1.1.1"，同一个窗口里两个版本号自相矛盾。
/// 现在标题栏、关于页、备份清单三处都从这里取，升版只改 csproj。
/// </remarks>
public static class AppInfo
{
    /// <summary>纯版本号，形如 1.1.1。</summary>
    public static string Version { get; } = ReadVersion();

    /// <summary>关于页标题文案，形如 "MPV 简单设置 1.1.1"。</summary>
    public static string VersionLabel { get; } = "MPV 简单设置 " + Version;

    private static string ReadVersion()
    {
        var asm = typeof(AppInfo).Assembly;
        var v = asm.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
        if (string.IsNullOrWhiteSpace(v)) v = asm.GetName().Version?.ToString() ?? "0.0.0";
        int plus = v.IndexOf('+');
        return (plus > 0 ? v.Substring(0, plus) : v).Trim();
    }
}
