using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Markup.Xaml;

namespace MedCore.App.Views;

public partial class KnowledgeView : UserControl
{
    private List<(Core.Data.KnowledgeNode Node, int Count)> _all = new();

    public KnowledgeView()
    {
        AvaloniaXamlLoader.Load(this);
        _all = App.Graph.Summary()
            .Select(x => (x.Node, x.Count))
            .OrderByDescending(x => x.Count).ToList();
        this.FindControl<TextBlock>("Subtitle")!.Text =
            $"{_all.Count} 个知识点 · {App.Bank.Count} 道题参与关联";
        Render(_all);
    }

    private void OnSearch(object? sender, KeyEventArgs e)
    {
        var q = this.FindControl<TextBox>("Search")!.Text?.Trim() ?? "";
        var filtered = q.Length == 0
            ? _all
            : _all.Where(x => x.Node.Name.Contains(q, StringComparison.OrdinalIgnoreCase)
                           || x.Node.Chapter.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
        Render(filtered);
    }

    private void Render(List<(Core.Data.KnowledgeNode Node, int Count)> items)
    {
        this.FindControl<ItemsControl>("List")!.ItemsSource = items.Take(500)
            .Select(x => new Row($"{x.Node.Name}", $"{x.Node.Textbook} · {x.Node.Chapter} · {x.Count} 道题"))
            .ToList();
    }

    public sealed record Row(string Header, string Body);
}
