using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.Core.Algorithms;

namespace MedCore.App.Views;

public partial class DedupView : UserControl
{
    public DedupView()
    {
        AvaloniaXamlLoader.Load(this);
        this.FindControl<TextBlock>("Subtitle")!.Text =
            "按内容哈希与题干相似度查找重复题目。默认阈值 86%。";
    }

    private void OnScan(object? sender, RoutedEventArgs e)
    {
        var scope = this.FindControl<ComboBox>("ScopeBox")!.SelectedIndex;
        var source = scope == 1
            ? App.Store.Private.All()
            : (IEnumerable<Core.Models.Question>)App.Bank;

        var pairs = SmartDedup.FindDuplicates(source);
        var items = pairs.Take(500)
            .Select(p => new Row($"{p.Reason}", $"A: {p.A.Prompt}\nB: {p.B.Prompt}"))
            .ToList();

        this.FindControl<TextBlock>("Subtitle")!.Text = $"发现 {pairs.Count} 组疑似重复";
        this.FindControl<ItemsControl>("List")!.ItemsSource = items;
    }

    public sealed record Row(string Header, string Body);
}
