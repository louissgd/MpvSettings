using System.Windows;
using System.Windows.Controls;

namespace MpvSettings.Views;

public partial class PlaybackView : UserControl
{
    public PlaybackView() => InitializeComponent();

    private MainWindow Host => Window.GetWindow(this) as MainWindow;

    /// <summary>1.2.3：清理 watch_later 里已保存的播放进度（与「保留播放进度」开关解耦）。</summary>
    private void ClearWatchLater_Click(object sender, RoutedEventArgs e) => Host?.ClearWatchLater();

    private void EditSubStyle_Click(object sender, RoutedEventArgs e)
    {
        // 草稿由 MainWindow 注入为 DataContext；把同一个实例交给弹窗，
        // 保证弹窗里的改动立刻反映到主界面草稿，点「确定」时一起进写盘计划。
        if (DataContext is not Models.SettingsDraft draft) return;
        var win = new SubtitleStyleWindow(draft)
        {
            Owner = Window.GetWindow(this),
        };
        win.ShowDialog();
    }
}
