using System.Windows;
using System.Windows.Controls;

namespace CloudLitePlayer.Helpers;

public sealed class SongListBox : ListBox
{
    public static readonly DependencyProperty BatchActiveProperty = DependencyProperty.RegisterAttached(
        "BatchActive", typeof(bool), typeof(SongListBox),
        new FrameworkPropertyMetadata(false, FrameworkPropertyMetadataOptions.Inherits));

    public static bool GetBatchActive(DependencyObject element) => (bool)element.GetValue(BatchActiveProperty);
    public static void SetBatchActive(DependencyObject element, bool value) => element.SetValue(BatchActiveProperty, value);

    public static readonly DependencyProperty IsLikedSongsViewProperty =
        DependencyProperty.Register(nameof(IsLikedSongsView), typeof(bool), typeof(SongListBox));

    public bool IsLikedSongsView
    {
        get => (bool)GetValue(IsLikedSongsViewProperty);
        set => SetValue(IsLikedSongsViewProperty, value);
    }
}
