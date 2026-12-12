using System.Windows;
using System.Windows.Controls;

namespace MpvSettings.Controls;

/// <summary>
/// 圆角卡片：标题栏带左侧紫色竖条，内容区放若干 OptionRow。
/// </summary>
public class SettingCard : ContentControl
{
    static SettingCard()
    {
        DefaultStyleKeyProperty.OverrideMetadata(typeof(SettingCard),
            new FrameworkPropertyMetadata(typeof(SettingCard)));
    }

    public static readonly DependencyProperty TitleProperty = DependencyProperty.Register(
        nameof(Title), typeof(string), typeof(SettingCard), new PropertyMetadata(string.Empty));

    /// <summary>标题行右侧插槽（计数文字、小按钮）。默认空，不影响普通卡片。</summary>
    public static readonly DependencyProperty HeaderContentProperty = DependencyProperty.Register(
        nameof(HeaderContent), typeof(object), typeof(SettingCard), new PropertyMetadata(null));

    public string Title
    {
        get => (string)GetValue(TitleProperty);
        set => SetValue(TitleProperty, value);
    }

    public object HeaderContent
    {
        get => GetValue(HeaderContentProperty);
        set => SetValue(HeaderContentProperty, value);
    }
}
