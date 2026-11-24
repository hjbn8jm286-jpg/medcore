using Avalonia.Controls;
using Avalonia.Markup.Xaml;

namespace MedCore.App.Views;

public partial class LibraryView : UserControl
{
    public LibraryView()
    {
        AvaloniaXamlLoader.Load(this);
        var groups = App.Bank
            .GroupBy(q => (q.Textbook, q.Chapter))
            .OrderBy(g => g.Key.Textbook).ThenBy(g => g.Key.Chapter)
            .Select(g => new Row(g.Key.Textbook, g.Key.Chapter, $"{g.Count()} 题"))
            .ToList();

        this.FindControl<TextBlock>("Subtitle")!.Text =
            $"{groups.Count} 个章节 · {App.Bank.Count} 道题";
        this.FindControl<ItemsControl>("List")!.ItemsSource = groups;
    }

    public sealed record Row(string Header, string Chapter, string Body);
}
