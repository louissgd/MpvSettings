using System;
using System.Runtime.InteropServices;

namespace MpvSettings.Services;

/// <summary>
/// 只读的显示器环境快照：给 1.2.1「音乐卡片 · 大（2200×1200）」档位做置灰判据。
///
/// 用 CCD 之外的 EnumDisplayMonitors / GetMonitorInfo 取主屏物理像素：
///   · 不受进程 DPI 感知模式影响（WPF 的 SystemParameters 给的是 DIP，150% 缩放下会把 2560 读成 1707）；
///   · 多屏机器只看「主屏」，与 mpv 双击开窗时遵循的系统主显示器一致；
///   · 纯只读，任何失败都当作「不满足大档位条件」，绝不抛异常、不写配置。
///
/// 阈值来自用户需求：低于 2560×1440 时「大」置灰。宽高必须同时达标。
/// </summary>
public static class DisplayInfo
{
    private const int MONITORINFOF_PRIMARY = 0x1;

    public static bool SupportsLargeMusicWindow => PrimaryWidth >= 2560 && PrimaryHeight >= 1440;

    private static int PrimaryWidth
    {
        get
        {
            var mi = GetPrimary();
            return mi.HasValue ? mi.Value.rcMonitor.Right - mi.Value.rcMonitor.Left : 0;
        }
    }

    private static int PrimaryHeight
    {
        get
        {
            var mi = GetPrimary();
            return mi.HasValue ? mi.Value.rcMonitor.Bottom - mi.Value.rcMonitor.Top : 0;
        }
    }

    private static MONITORINFO? GetPrimary()
    {
        try
        {
            MONITORINFO? found = null;
            EnumProc cb = (hMonitor, _, _, _) =>
            {
                var mi = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
                if (GetMonitorInfo(hMonitor, ref mi) && (mi.dwFlags & MONITORINFOF_PRIMARY) != 0)
                {
                    found = mi;
                    return false;   // 找到主屏就停止枚举
                }
                return true;
            };
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, cb, IntPtr.Zero);
            return found;
        }
        catch { return null; }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MONITORINFO
    {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public int dwFlags;
    }

    private delegate bool EnumProc(IntPtr hMonitor, IntPtr hdcMonitor, IntPtr lprcMonitor, IntPtr dwData);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, EnumProc lpfnEnum, IntPtr dwData);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);
}
