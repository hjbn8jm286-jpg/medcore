using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;

namespace MedCore.App.Views;

public partial class LibraryView : UserControl
{
    private List<string> _books = new();

    public LibraryView()
    {
        AvaloniaXamlLoader.Load(this);
        _books = App.Bank.Select(q => q.Textbook).Where(t => t.Length > 0)
            .Distinct().OrderBy(t => t, StringComparer.Ordinal).ToList();

        var list = this.FindControl<ListBox>("BookList")!;
        list.ItemsSource = _books.Select(b => $"{b}（{App.Bank.Count(q => q.Textbook == b)} 题）").ToList();
        this.FindControl<TextBlock>("BookSummary")!.Text = $"共 {_books.Count} 本教材 · {App.Bank.Count} 题";
        if (_books.Count > 0) list.SelectedIndex = 0;
    }

    private void OnBookChanged(object? sender, SelectionChangedEventArgs e)
    {
        var idx = this.FindControl<ListBox>("BookList")!.SelectedIndex;
        if (idx < 0 || idx >= _books.Count) return;
        var book = _books[idx];

        var chapters = App.Bank.Where(q => q.Textbook == book)
            .GroupBy(q => q.Chapter)
            .OrderBy(g => ChapterOrder(g.Key))
            .ThenBy(g => g.Key, StringComparer.Ordinal)
            .Select(g => new Row(g.Key, $"{g.Count()} 题 · 知识点 {g.Select(q => q.Knowledge).Where(k => k.Length > 0).Distinct().Count()} 个"))
            .ToList();

        this.FindControl<TextBlock>("ChapterTitle")!.Text = $"{book} · 章节目录";
        this.FindControl<TextBlock>("ChapterSummary")!.Text = $"{chapters.Count} 个章节";
        this.FindControl<ItemsControl>("ChapterList")!.ItemsSource = chapters;
    }

    /// <summary>按「绪论 → 第一章 → … → 第九章」排序，而不是字典序。</summary>
    private static int ChapterOrder(string chapter)
    {
        if (chapter.StartsWith("绪论")) return 0;
        var map = new[] { "第一章", "第二章", "第三章", "第四章", "第五章", "第六章", "第七章", "第八章", "第九章", "第十章" };
        for (var i = 0; i < map.Length; i++)
            if (chapter.StartsWith(map[i])) return i + 1;
        return 99;
    }

    private void OnPractice(object? sender, RoutedEventArgs e)
    {
        if (sender is not Button b || b.Tag is not string chapter) return;
        var idx = this.FindControl<ListBox>("BookList")!.SelectedIndex;
        if (idx < 0) return;
        var book = _books[idx];
        if (TopLevel.GetTopLevel(this) is not Window owner) return;
        new ChapterPracticeWindow(book, chapter).Show(owner);
    }

    public sealed record Row(string Name, string Detail);
}
