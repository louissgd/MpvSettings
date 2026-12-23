using System;
using System.Collections.Generic;
using System.IO;

namespace MpvSettings.Services;

/// <summary>
/// 1.2.3：播放进度目录（portable_config\watch_later）的统计与清理。
///
/// 与 mpv 的 watch-later 机制对应：
///   - 目录：&lt;ConfigDir&gt;\watch_later，与 ConfigLocator.WatchLaterDir 同一位置
///   - 里面是一层平铺的条目文件（文件名是媒体路径的 MD5，另有 17 字节的父目录 redirect entry），
///     删除全部文件即可清空已保存进度；目录本身留着，mpv 重启后照常写入
///   - 删除只影响「下次打开从哪一帧开始」，不改任何设置
///   - 只扫一层、不递归；被 mpv 占用的文件算失败，不中断其余删除
/// </summary>
public static class WatchLaterService
{
    public sealed record StatResult(int Files, long Bytes)
    {
        public double Kilobytes => Bytes / 1024.0;
        public bool IsEmpty => Files == 0;
    }

    public sealed record PurgeResult(int Deleted, int Failed, long FreedBytes);

    /// <summary>统计进度文件数量与总体积。目录不存在时返回 0/0，不抛异常。</summary>
    public static StatResult Stat(string dir)
    {
        if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir))
            return new StatResult(0, 0);

        int count = 0;
        long bytes = 0;
        try
        {
            foreach (var path in Directory.EnumerateFiles(dir, "*", SearchOption.TopDirectoryOnly))
            {
                count++;
                try { bytes += new FileInfo(path).Length; }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }

        return new StatResult(count, bytes);
    }

    /// <summary>删除目录下全部进度文件。被占用的文件算进 Failed，不中断其余删除。</summary>
    public static PurgeResult Purge(string dir)
    {
        if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir))
            return new PurgeResult(0, 0, 0);

        int deleted = 0, failed = 0;
        long freed = 0;
        var paths = new List<string>();
        try
        {
            foreach (var path in Directory.EnumerateFiles(dir, "*", SearchOption.TopDirectoryOnly))
                paths.Add(path);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }

        foreach (var path in paths)
        {
            long size = 0;
            try { size = new FileInfo(path).Length; }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }

            try
            {
                File.Delete(path);
                deleted++;
                freed += size;
            }
            catch (IOException) { failed++; }
            catch (UnauthorizedAccessException) { failed++; }
        }
        return new PurgeResult(deleted, failed, freed);
    }
}
