using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class SettingsView : UserControl
{
    public SettingsView()
    {
        AvaloniaXamlLoader.Load(this);
        var s = App.Settings.Current;
        this.FindControl<ComboBox>("ThemeBox")!.SelectedIndex = (int)s.Theme;
        this.FindControl<Slider>("EditorSize")!.Value = s.EditorFontSize;
        this.FindControl<Slider>("TextbookSize")!.Value = s.TextbookFontSize;
        this.FindControl<NumericUpDown>("ExamCount")!.Value = s.DefaultExamCount;
        this.FindControl<TextBlock>("EditorSizeLabel")!.Text = $"{s.EditorFontSize:0} px";
        this.FindControl<TextBlock>("TextbookSizeLabel")!.Text = $"{s.TextbookFontSize:0} px";
        this.FindControl<TextBlock>("DataPath")!.Text = App.Store.DataDirectory;
    }

    private void OnThemeChanged(object? sender, SelectionChangedEventArgs e)
    {
        var idx = this.FindControl<ComboBox>("ThemeBox")!.SelectedIndex;
        if (idx < 0) return;
        App.Settings.Current.Theme = (AppTheme)idx;
        App.ApplyTheme(App.Settings.Current.Theme);
    }

    private void OnEditorSizeChanged(object? sender, Avalonia.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        App.Settings.Current.EditorFontSize = Math.Round(e.NewValue);
        var label = this.FindControl<TextBlock>("EditorSizeLabel");
        if (label is not null) label.Text = $"{App.Settings.Current.EditorFontSize:0} px";
    }

    private void OnTextbookSizeChanged(object? sender, Avalonia.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        App.Settings.Current.TextbookFontSize = Math.Round(e.NewValue);
        var label = this.FindControl<TextBlock>("TextbookSizeLabel");
        if (label is not null) label.Text = $"{App.Settings.Current.TextbookFontSize:0} px";
    }

    private void OnExamCountChanged(object? sender, NumericUpDownValueChangedEventArgs e)
    {
        if (e.NewValue is { } v) App.Settings.Current.DefaultExamCount = (int)v;
    }

    private void OnSave(object? sender, RoutedEventArgs e)
    {
        App.Settings.Save();
        this.FindControl<TextBlock>("Message")!.Text = "已保存。";
    }
}
