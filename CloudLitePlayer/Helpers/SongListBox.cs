using System.Windows;
using System.Windows.Controls;

namespace CloudLitePlayer.Helpers;

// Leave scrolling room below the final song for the floating player. Earlier
// rows can still pass beneath the glass without shortening the viewport.
public sealed class SongListBox : ListBox
{
    public static readonly DependencyProperty IsLikedSongsViewProperty =
        DependencyProperty.Register(nameof(IsLikedSongsView), typeof(bool), typeof(SongListBox));

    public bool IsLikedSongsView
    {
        get => (bool)GetValue(IsLikedSongsViewProperty);
        set => SetValue(IsLikedSongsViewProperty, value);
    }

    protected override void PrepareContainerForItemOverride(DependencyObject element, object item)
    {
        base.PrepareContainerForItemOverride(element, item);
        if (Items.Count > 0 && ReferenceEquals(item, Items[^1]))
            element.SetValue(MarginProperty, new Thickness(0, 1, 0, 83));
        else
            element.ClearValue(MarginProperty); // A recycled row may have been last.
    }
}
