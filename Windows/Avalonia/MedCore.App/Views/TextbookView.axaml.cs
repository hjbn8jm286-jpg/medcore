using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class TextbookView : UserControl
{
    private readonly List<(string Label, string Path, string Edition, string Title)> _books = new()
    {
        ("人体解剖学（第六版）", Path.Combine(AppContext.BaseDirectory, "Assets", "Textbooks", "anatomy.txt"), "9787524700302", "人体解剖学"),
        ("中医基础理论", Path.Combine(AppContext.BaseDirectory, "Assets", "Textbooks", "tcm.txt"), "9787524703235", "中医基础理论")
    };

    private Textbook? _current;
    private int _page;

    public TextbookView()
    {
        AvaloniaXamlLoader.Load(this);
        var box = this.FindControl<ComboBox>("EditionBox")!;
        box.ItemsSource = _books.Select(b => b.Label).ToList();
        box.SelectedIndex = 0;
    }

    private void OnEditionChanged(object? sender, SelectionChangedEventArgs e)
    {
        var i = this.FindControl<ComboBox>("EditionBox")!.SelectedIndex;
        if (i < 0 || i >= _books.Count) return;
        var b = _books[i];
        _current = File.Exists(b.Path)
            ? TextbookLibrary.Load(b.Path, b.Edition, b.Title)
            : new Textbook { EditionID = b.Edition, Title = b.Title, Pages = new Dictionary<int, string>(), Chapters = Array.Empty<ChapterRef>() };
        this.FindControl<ListBox>("ChapterList")!.ItemsSource = _current.Chapters.Select(c => c.Title).ToList();
        _page = _current.MinPage;
        Render();
    }

    private void OnChapterSelected(object? sender, SelectionChangedEventArgs e)
    {
        if (_current is null) return;
        var i = this.FindControl<ListBox>("ChapterList")!.SelectedIndex;
        if (i < 0 || i >= _current.Chapters.Count) return;
        _page = _current.Chapters[i].Page;
        Render();
    }

    private void OnPrev(object? sender, RoutedEventArgs e) { _page = Math.Max(_current?.MinPage ?? 1, _page - 1); Render(); }
    private void OnNext(object? sender, RoutedEventArgs e) { _page = Math.Min(_current?.MaxPage ?? 1, _page + 1); Render(); }

    private void Render()
    {
        if (_current is null) return;
        this.FindControl<TextBlock>("Body")!.Text = _current.PageText(_page);
        this.FindControl<TextBlock>("PageLabel")!.Text = $"第 {_page} 页";
        this.FindControl<TextBlock>("Position")!.Text = $"{_current.MinPage} – {_current.MaxPage} 页\n共 {_current.Chapters.Count} 章";
    }
}
