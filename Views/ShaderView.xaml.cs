using System.Windows;
using System.Windows.Controls;
using MpvSettings.Models;

namespace MpvSettings.Views;

/// <summary>
/// 着色器页。从「画面」页拆出来：那页卡片多、内容超长，着色器列表和缓存清理挤在最下面，
/// 页面一条滚动条、列表一条滚动条，滚轮在两者之间来回抢焦点。
/// 这里整页高度固定为视口高度，只有列表内部滚动。
/// </summary>
public partial class ShaderView : UserControl
{
    /// <summary>一行 list 的高度：内容 28 + 底部分隔线 1。取整改高度时按它对齐。</summary>
    private const double RowHeight = 29;

    /// <summary>极矮窗口的兜底：着色器卡至少留这么高，再矮就只能牺牲列表行数。</summary>
    private const double MinCardHeight = 160;

    public ShaderView()
    {
        InitializeComponent();
        // 卡片高度 → 列表高度 → 行数，三级都要重算；LayoutUpdated 里算很便宜，
        // 数值不变就直接返回（两个 Fit 都带 epsilon 判断，不会自己触发自己）。
        LayoutUpdated += (_, _) => { FitCardHeight(); FitListHeight(); };
        Loaded += (_, _) => { FitCardHeight(); FitListHeight(); };
    }

    private MainWindow Host => Window.GetWindow(this) as MainWindow;
    private SettingsDraft Draft => DataContext as SettingsDraft;

    /// <summary>
    /// 整页只有一张卡，卡片高度直接等于本页高度——不再依赖任何兄弟元素的实测高度，
    /// 也就不会再出现「漏减某个 Margin 导致整页比视口高、底部空一截」那类问题。
    /// 为什么要显式钉：页面级 ScrollViewer 在 Disabled 下按内容的 DesiredSize 排布，
    /// 卡片如果不给高度就按自然高度收着，下面的留白就成了整页的空洞。
    /// </summary>
    private void FitCardHeight()
    {
        double total = ActualHeight;
        if (total <= 0) return;                     // 还没量到，等下一次布局
        double h = Math.Max(MinCardHeight, total - ShaderCard.Margin.Bottom);
        if (!double.IsNaN(ShaderCard.Height) && Math.Abs(ShaderCard.Height - h) < 0.5) return;
        ShaderCard.Height = h;
    }

    private void FitListHeight()
    {
        // ListRow 是 Grid 的 * 行：它拿到的是「卡片里除说明段和底部留白之外」的全部高度，
        // 与 ScrollViewer 自己的高度无关，所以取整后不会反复震荡。
        // 用 MaxHeight 而不是 Height：列表项少时不留大片空白，窗口拉高时上限跟着变大
        // （也就是列表自动多吃空间），只在高度下限时按整行收口。
        double available = ListRow.ActualHeight;
        if (available < RowHeight) return;
        double fits = Math.Floor(available / RowHeight) * RowHeight;
        if (!double.IsNaN(ShaderScroll.MaxHeight) && Math.Abs(ShaderScroll.MaxHeight - fits) < 0.5) return;
        ShaderScroll.MaxHeight = fits;
    }

    /// <summary>重新统计缓存目录 + 重建着色器清单。切进本页时由主窗口调用。</summary>
    public void RefreshAll()
    {
        var host = Host;
        if (host is null) return;

        var stat = host.CacheStat();
        CacheText.Text = Services.ShaderCacheService.InfoText(stat);
        // 空的时候按钮灰掉：没有文件可删，点下去只会弹一个「已经是空的」
        ClearCacheBtn.IsEnabled = !stat.IsEmpty;

        RefreshShaderList();
    }

    private void RefreshShaderList()
    {
        var host = Host;
        if (host is null) return;
        var scan = host.ShaderScan();
        ShaderList.ItemsSource = scan.Items;
        ShaderCountText.Text = scan.StatusText;
    }

    private void ShaderCheck_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not CheckBox cb || cb.DataContext is not Services.ShaderItem item) return;
        Draft?.ToggleShader(item.File, cb.IsChecked == true);
        // 只更新计数，不重扫（重扫会重建开关，丢掉当前焦点）。
        int total = ShaderList.Items.Count;
        int on = 0;
        foreach (var obj in ShaderList.Items)
            if (obj is Services.ShaderItem si && si.Enabled) on++;
        ShaderCountText.Text = $"{total} 个着色器 · 已启用 {on} 个";
    }

    /// <summary>底部「全关」：清空清单并整表重扫，保证开关显示跟着回位。</summary>
    private void ShaderDisableAll_Click(object sender, RoutedEventArgs e)
    {
        if (Draft is null) return;
        Draft.ShaderSelection = string.Empty;
        RefreshShaderList();
    }

    private void ClearCache_Click(object sender, RoutedEventArgs e)
    {
        Host?.ClearShaderCache();
        RefreshAll();
    }
}
