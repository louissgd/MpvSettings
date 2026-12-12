using System.Windows.Controls;

namespace MpvSettings.Views;

/// <summary>
/// 画面页：HDR 与色调映射、SDR 屏转 SDR、NVIDIA RTX 视频增强、窗口行为。
/// 着色器清单与缓存清理已拆到独立的「着色器」页（1.1.7），本页不再有实况数据。
/// </summary>
public partial class VideoView : UserControl
{
    public VideoView() => InitializeComponent();
}
