using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using Avalonia.Platform.Storage;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class TextbookView : UserControl
{
    private Textbook? _current;
    private int _page;
    private readonly Dictionary<string, string> _localPaths = new(StringComparer.Ordinal);

    public TextbookView()
    {
        AvaloniaXamlLoader.Load(this);
        var box = this.FindControl<ComboBox>("EditionBox")!;
        box.ItemsSource = TextbookCatalog.Books.Select(b => b.Key).ToList();
        if (TextbookCatalog.Books.Count > 0) box.SelectedIndex = 0;
        else this.FindControl<TextBlock>("Body")!.Text = "此版教材尚无已确认原文。";
    }

    private void OnEditionChanged(object? sender, SelectionChangedEventArgs e)
    {
        var i = this.FindControl<ComboBox>("EditionBox")!.SelectedIndex;
        if (i < 0 || i >= TextbookCatalog.Books.Count) return;
        var book = TextbookCatalog.Books[i];
        var isbn = LooksLikeIsbn(book.Key) ? book.Key : "";
        this.FindControl<TextBlock>("IsbnLabel")!.Text = string.IsNullOrEmpty(isbn)
            ? "仅本机阅读"
            : $"ISBN {isbn} · 仅本机阅读";
        this.FindControl<ListBox>("ChapterList")!.ItemsSource =
            book.Chapters.Select(c => c.Title + (c.Sections.Count == 0 ? "" : "  " + string.Join("；", c.Sections))).ToList();
        _current = null;
        this.FindControl<Button>("OpenReader")!.IsEnabled = false;
        _page = 0;
        this.FindControl<TextBlock>("Body")!.Text = "尚未导入本机教材原文。";
        this.FindControl<TextBlock>("PageLabel")!.Text = "";
        this.FindControl<TextBlock>("Position")!.Text = "";
        if (!_localPaths.TryGetValue(book.Key, out var originalPath) && isbn.Length > 0)
            originalPath = MedCore.App.Data.LocalTextbookOriginal.FindExistingFile(isbn);
        if (originalPath is not null && File.Exists(originalPath))
            LoadOriginal(originalPath, isbn, book.Key);
    }

    private async void OnOpenOriginal(object? sender, RoutedEventArgs e)
    {
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new Avalonia.Platform.Storage.FilePickerOpenOptions
        {
            Title = "显示原文",
            AllowMultiple = false,
            FileTypeFilter = new[]
            {
                new Avalonia.Platform.Storage.FilePickerFileType("教材原文") { Patterns = new[] { "*.txt" } }
            }
        });
        var file = files.Count > 0 ? files[0] : null;
        if (file is null) return;
        var path = file.TryGetLocalPath();
        if (string.IsNullOrEmpty(path) || !File.Exists(path))
        {
            this.FindControl<TextBlock>("Body")!.Text = "此版教材原文未能载入：无法读取所选文件。";
            return;
        }
        var i = this.FindControl<ComboBox>("EditionBox")!.SelectedIndex;
        var book = i >= 0 && i < TextbookCatalog.Books.Count ? TextbookCatalog.Books[i] : null;
        var isbn = book is not null && LooksLikeIsbn(book.Key) ? book.Key : "";
        if (book is null) return;
        _localPaths[book.Key] = path;
        LoadOriginal(path, isbn, book.Key);
    }

    private void LoadOriginal(string path, string editionId, string title)
    {
        try
        {
            _current = TextbookLibrary.Load(path, editionId, title);
        }
        catch
        {
            this.FindControl<TextBlock>("Body")!.Text = $"此版教材原文未能载入：{path}";
            _current = null;
            this.FindControl<Button>("OpenReader")!.IsEnabled = false;
            return;
        }
        this.FindControl<Button>("OpenReader")!.IsEnabled = _current.Pages.Count > 0;
        if (_current.Pages.Count == 0)
        {
            this.FindControl<TextBlock>("Body")!.Text = "读取失败，未当作零题打开原文。请重选范围后重试。";
            return;
        }
        _page = _current.MinPage;
        Render();
    }

    private void OnChapterSelected(object? sender, SelectionChangedEventArgs e)
    {
        if (_current is null)
        {
            this.FindControl<TextBlock>("Body")!.Text = "尚未导入本机教材原文。";
            return;
        }
        var i = this.FindControl<ListBox>("ChapterList")!.SelectedIndex;
        var bookIndex = this.FindControl<ComboBox>("EditionBox")!.SelectedIndex;
        if (i < 0 || bookIndex < 0 || bookIndex >= TextbookCatalog.Books.Count) return;
        var title = TextbookCatalog.Books[bookIndex].Chapters[i].Title;
        var page = _current.PageOfChapter(title);
        if (page is null)
        {
            this.FindControl<TextBlock>("Body")!.Text = "本机有此版原文，但该章/节未找到唯一可靠标题定位。未跳转到第1页；可从教材原文入口按页码或查找正文。";
            return;
        }
        _page = page.Value;
        Render();
    }

    private void OnShowReader(object? sender, RoutedEventArgs e)
    {
        if (_current is not null && TopLevel.GetTopLevel(this) is Window owner)
            new TextbookOriginalWindow(_current, _page).Show(owner);
    }

    private void OnPrev(object? sender, RoutedEventArgs e)
    {
        if (_current is null) return;
        _page = Math.Max(_current.MinPage, _page - 1);
        Render();
    }

    private void OnNext(object? sender, RoutedEventArgs e)
    {
        if (_current is null) return;
        _page = Math.Min(_current.MaxPage, _page + 1);
        Render();
    }

    private void Render()
    {
        if (_current is null) return;
        var text = _current.PageText(_page);
        this.FindControl<TextBlock>("Body")!.Text = string.IsNullOrWhiteSpace(text) ? "此页原文待补，未推断缺失内容。" : text;
        this.FindControl<TextBlock>("PageLabel")!.Text = $"第 {_page} 页";
        this.FindControl<TextBlock>("Position")!.Text = $"{_current.MinPage} – {_current.MaxPage} 页";
    }

    private static bool LooksLikeIsbn(string key) =>
        key.StartsWith("978", StringComparison.Ordinal) && key.All(c => char.IsDigit(c) || c == '-');
}
