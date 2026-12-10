using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using Avalonia.Platform.Storage;
using MedCore.App.Data;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class KnowledgeView : UserControl
{
    private sealed record Item(string Id, string Title, string Body, string Chapter, bool IsPublic, string Origin);

    private readonly List<Item> _public = new();
    private readonly List<Item> _private = new();
    private List<Item> _filtered = new();
    private List<Item> _shown = new();
    private bool _privateScope;
    private int _pageSize = 50;

    public KnowledgeView()
    {
        AvaloniaXamlLoader.Load(this);
        _public.AddRange(App.OfficialKnowledge.Select(x =>
            new Item(x.Id, x.Title, x.Body, x.Chapter, true, "public")));
        this.FindControl<ComboBox>("ScopeBox")!.SelectedIndex = 0;
        this.FindControl<TextBlock>("Subtitle")!.Text =
            $"公共知识点 {_public.Count} · {App.Bank.Count} 道题参与关联";
        ApplyScope();
    }

    private void OnScopeChanged(object? sender, SelectionChangedEventArgs e) => ApplyScope();

    private void ApplyScope()
    {
        var idx = this.FindControl<ComboBox>("ScopeBox")?.SelectedIndex ?? 0;
        _privateScope = idx == 1;
        this.FindControl<StackPanel>("PrivateActions")!.IsVisible = _privateScope;
        this.FindControl<Button>("ImagesButton")!.IsVisible = !_privateScope;
        if (_privateScope) ReloadPrivate();
        this.FindControl<TextBlock>("ScopeNote")!.Text = _privateScope
            ? "私人知识点"
            : (_public.Count == 0
                ? "当前范围尚无已安装的公共知识点"
                : "公共知识点 · 只读");
        this.FindControl<TextBlock>("Empty")!.Text = _privateScope ? "暂无私人知识点" : "暂无公共知识点";
        _pageSize = 50;
        FilterAndRender();
    }

    private async void OnImages(object? sender, RoutedEventArgs e)
    {
        if (_privateScope) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        await new KnowledgeImageWindow("zh-Hans").ShowDialog(top);
    }

    private async void OnMoreMenu(object? sender, RoutedEventArgs e)
    {
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var menu = new ContextMenu();
        var sel = Selected();
        var topics = new MenuItem { Header = "考点汇总" };
        topics.Click += (_, _) =>
        {
            var initial = App.Bank.Select(q => q.Textbook).FirstOrDefault(t => t.Length > 0);
            _ = new TopicSummaryWindow(initial).ShowDialog(top);
        };
        menu.Items.Add(topics);
        var pdf = new MenuItem { Header = "本条 PDF" };
        pdf.Click += (_, _) => ExportSelectedPdf();
        pdf.IsEnabled = sel is not null && (sel.IsPublic || sel.Body.Length > 0 || sel.Title.Length > 0);
        menu.Items.Add(pdf);
        if (_privateScope)
        {
            menu.Items.Add(new Separator());
            var edit = new MenuItem { Header = "编辑", IsEnabled = sel is { IsPublic: false } };
            edit.Click += OnEdit;
            menu.Items.Add(edit);
            var import = new MenuItem { Header = "从文件导入…" };
            import.Click += OnImport;
            menu.Items.Add(import);
            var camera = new MenuItem { Header = "拍照提取文字" };
            camera.Click += OnPhotoExtract;
            menu.Items.Add(camera);
        }
        menu.Items.Add(new Separator());
        var export = new MenuItem { Header = "导出私人知识点…", IsEnabled = _privateScope };
        export.Click += OnExport;
        menu.Items.Add(export);
        if (sender is Control anchor)
            menu.Open(anchor);
    }

    private void ExportSelectedPdf()
    {
        var item = Selected();
        var note = this.FindControl<TextBlock>("Message")!;
        if (item is null)
        {
            note.Text = "请先选择知识点。";
            return;
        }
        try
        {
            var body = string.IsNullOrEmpty(item.Body) ? item.Chapter : item.Body;
            var text = string.Join("\n\n", new[] { item.Title, item.Chapter, body }
                .Where(s => !string.IsNullOrWhiteSpace(s)));
            var path = SimplePdf.WriteTemp(text, "知识点");
            SimplePdf.Open(path);
            note.Text = "已打开本条 PDF。";
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException)
        {
            note.Text = "无法打开 PDF。";
        }
    }

    private async void OnPhotoExtract(object? sender, RoutedEventArgs e)
    {
        if (!_privateScope) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var note = this.FindControl<TextBlock>("Message")!;
        try
        {
            var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                Title = "拍照提取文字",
                AllowMultiple = false,
                FileTypeFilter = new[]
                {
                    new FilePickerFileType("图片")
                    {
                        Patterns = new[] { "*.png", "*.jpg", "*.jpeg", "*.bmp", "*.tif", "*.tiff", "*.webp" }
                    }
                }
            });
            if (files.Count != 1) return;
            await using var stream = await files[0].OpenReadAsync();
            using var ms = new MemoryStream();
            await stream.CopyToAsync(ms);
            var extracted = await QuestionOcr.RecognizeAsync(ms.ToArray());
            var reviewed = await new OcrReviewWindow(extracted).ShowDialog<string?>(top);
            if (string.IsNullOrWhiteSpace(reviewed)) return;
            var chunks = SplitKnowledgeBlocks(reviewed);
            var added = 0;
            foreach (var (title, body) in chunks)
            {
                var result = App.Store.SaveKnowledgeEdit(null, title, body);
                if (result.Outcome == BankStore.KnowledgeSaveOutcome.Saved) added++;
            }
            note.Text = added > 0 ? $"已导入 {added} 条" : "未写入知识点。";
            ReloadPrivate();
            FilterAndRender();
        }
        catch (Exception ex) when (ex is InvalidDataException or IOException or UnauthorizedAccessException
                                       or NotSupportedException or PlatformNotSupportedException
                                       or Microsoft.Data.Sqlite.SqliteException)
        {
            note.Text = ex.Message;
        }
    }

    static List<(string Title, string Body)> SplitKnowledgeBlocks(string text)
    {
        var blocks = text.Replace("\r\n", "\n").Replace('\r', '\n')
            .Split(new[] { "\n---\n", "\n---" }, StringSplitOptions.None);
        var list = new List<(string, string)>();
        foreach (var block in blocks)
        {
            var lines = block.Trim().Split('\n');
            if (lines.Length == 0 || string.IsNullOrWhiteSpace(lines[0])) continue;
            var title = lines[0].Trim();
            var body = lines.Length > 1 ? string.Join("\n", lines.Skip(1)).Trim() : "";
            if (title.Length == 0) continue;
            if (body.Length == 0) body = title;
            list.Add((title, body));
        }
        return list;
    }

    private void ReloadPrivate()
    {
        _private.Clear();
        foreach (var p in App.Store.ReadPrivateKnowledgeForWorkspace())
        {
            _private.Add(new Item(p.Id, p.Title, p.Body, p.Chapter, false, p.Origin));
        }
    }

    private void OnSearch(object? sender, KeyEventArgs e)
    {
        _pageSize = 50;
        FilterAndRender();
    }

    private void OnMore(object? sender, RoutedEventArgs e)
    {
        _pageSize += 50;
        FilterAndRender(keepSelection: true);
    }

    private void FilterAndRender(bool keepSelection = false)
    {
        var selectedId = keepSelection && this.FindControl<ListBox>("List")!.SelectedIndex is >= 0 and var i && i < _shown.Count
            ? _shown[i].Id : null;
        IEnumerable<Item> source = _privateScope ? _private : _public;
        var q = this.FindControl<TextBox>("Search")!.Text?.Trim() ?? "";
        _filtered = (q.Length == 0
            ? source
            : source.Where(x => x.Title.Contains(q, StringComparison.OrdinalIgnoreCase)
                             || x.Body.Contains(q, StringComparison.OrdinalIgnoreCase)
                             || x.Chapter.Contains(q, StringComparison.OrdinalIgnoreCase))).ToList();
        _shown = _filtered.Take(_pageSize).ToList();
        this.FindControl<TextBlock>("Empty")!.IsVisible = _filtered.Count == 0;
        this.FindControl<Button>("MoreButton")!.IsVisible = _shown.Count < _filtered.Count;
        this.FindControl<ListBox>("List")!.ItemsSource = _shown
            .Select(x =>
            {
                var tag = x.IsPublic ? "公共只读" : x.Origin == "imported" ? "外部导入" : "自行编写";
                return string.IsNullOrEmpty(x.Chapter) ? $"{x.Title}\n{tag}" : $"{x.Title}\n{x.Chapter} · {tag}";
            })
            .ToList();
        if (selectedId is not null)
        {
            var idx = _shown.FindIndex(x => x.Id == selectedId);
            if (idx >= 0) this.FindControl<ListBox>("List")!.SelectedIndex = idx;
            else ClearDetail();
        }
        else ClearDetail();
    }

    private void ClearDetail()
    {
        this.FindControl<TextBlock>("DetailTitle")!.Text = "请选择知识点";
        this.FindControl<TextBlock>("DetailTitle")!.Opacity = 0.55;
        this.FindControl<TextBlock>("DetailKind")!.Text = "";
        this.FindControl<TextBlock>("DetailBody")!.Text = "";
        this.FindControl<StackPanel>("DetailActions")!.IsVisible = false;
    }

    private Item? Selected()
    {
        var i = this.FindControl<ListBox>("List")!.SelectedIndex;
        return i >= 0 && i < _shown.Count ? _shown[i] : null;
    }

    private void OnSelect(object? sender, SelectionChangedEventArgs e) => RenderSelectedDetail();

    private void RenderSelectedDetail()
    {
        var item = Selected();
        if (item is null) { ClearDetail(); return; }
        this.FindControl<TextBlock>("DetailTitle")!.Text = item.Title;
        this.FindControl<TextBlock>("DetailTitle")!.Opacity = 1;
        this.FindControl<TextBlock>("DetailKind")!.Text = item.IsPublic ? "公共知识点 · 只读" : "私人知识点";
        this.FindControl<TextBlock>("DetailBody")!.Text =
            string.IsNullOrEmpty(item.Body) ? item.Chapter : item.Body;
        this.FindControl<StackPanel>("DetailActions")!.IsVisible = !item.IsPublic;
    }

    private async void OnNew(object? sender, RoutedEventArgs e)
    {
        if (!_privateScope) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var id = await new PrivateKnowledgeEditorWindow(App.Store, null).ShowDialog<string?>(top);
        if (id is null) return;
        this.FindControl<TextBlock>("Message")!.Text = "已保存私人知识点";
        ReloadPrivate();
        FilterAndRender();
        SelectId(id);
    }

    private async void OnEdit(object? sender, RoutedEventArgs e)
    {
        var item = Selected();
        if (item is null || item.IsPublic) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var edit = App.Store.ReadKnowledgeEdit(item.Id);
        if (edit is null)
        {
            this.FindControl<TextBlock>("Message")!.Text = "这条知识点已不存在。";
            ReloadPrivate();
            FilterAndRender();
            return;
        }
        var id = await new PrivateKnowledgeEditorWindow(App.Store, edit).ShowDialog<string?>(top);
        if (id is null) return;
        this.FindControl<TextBlock>("Message")!.Text = "已保存私人知识点";
        ReloadPrivate();
        FilterAndRender();
        SelectId(id);
    }

    private async void OnDelete(object? sender, RoutedEventArgs e)
    {
        var item = Selected();
        if (item is null || item.IsPublic) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var confirm = new Window
        {
            Title = "删除私人知识点？",
            Width = 420,
            Height = 180,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Content = BuildDeleteConfirm()
        };
        if (!await confirm.ShowDialog<bool>(top)) return;
        if (!App.Store.SoftDeletePrivateKnowledge(item.Id))
        {
            this.FindControl<TextBlock>("Message")!.Text = "这条知识点已不存在。";
        }
        else
        {
            this.FindControl<TextBlock>("Message")!.Text = "已删除私人知识点";
        }
        ReloadPrivate();
        FilterAndRender();
    }

    private static Control BuildDeleteConfirm()
    {
        var panel = new StackPanel { Margin = new Avalonia.Thickness(20), Spacing = 14 };
        panel.Children.Add(new TextBlock
        {
            Text = "删除私人知识点？",
            FontSize = 16,
            FontWeight = Avalonia.Media.FontWeight.SemiBold
        });
        panel.Children.Add(new TextBlock
        {
            Text = "删除只影响私人记录，不会修改公共资料。",
            TextWrapping = Avalonia.Media.TextWrapping.Wrap
        });
        var buttons = new StackPanel
        {
            Orientation = Avalonia.Layout.Orientation.Horizontal,
            Spacing = 10,
            HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Right
        };
        var cancel = new Button { Content = "取消" };
        var ok = new Button { Content = "删除" };
        buttons.Children.Add(cancel);
        buttons.Children.Add(ok);
        panel.Children.Add(buttons);
        cancel.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close(false);
        ok.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close(true);
        return panel;
    }

    private async void OnImport(object? sender, RoutedEventArgs e)
    {
        if (!_privateScope) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var note = this.FindControl<TextBlock>("Message")!;
        try
        {
            var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                Title = "导入私人知识点",
                AllowMultiple = false,
                FileTypeFilter = new[]
                {
                    new FilePickerFileType("MedCore JSON")
                    {
                        Patterns = new[] { "*.json" },
                        MimeTypes = new[] { "application/json" }
                    }
                }
            });
            if (files.Count != 1) return;
            await using var stream = await files[0].OpenReadAsync();
            using var data = new MemoryStream();
            await stream.CopyToAsync(data);
            if (data.Length is < 1 or > BankStore.MaxKnowledgeFile)
                throw new InvalidDataException();
            var rows = BankStore.DecodeMacPrivateKnowledge(data.ToArray());
            var modal = new Window
            {
                Title = "确认导入私人知识点",
                Width = 620,
                Height = 445,
                WindowStartupLocation = WindowStartupLocation.CenterOwner
            };
            var shell = new DockPanel { Margin = new Avalonia.Thickness(18), LastChildFill = true };
            var text = new TextBlock
            {
                Text = $"待导入 {rows.Count} · 重复记录会跳过，不覆盖原笔记。",
                Margin = new Avalonia.Thickness(0, 0, 0, 10),
                TextWrapping = Avalonia.Media.TextWrapping.Wrap
            };
            DockPanel.SetDock(text, Dock.Top);
            shell.Children.Add(text);
            var proceed = new Button { Content = "确认导入", IsDefault = true };
            var cancel = new Button { Content = "取消", IsCancel = true };
            proceed.Click += (_, _) => modal.Close(true);
            cancel.Click += (_, _) => modal.Close(false);
            var bar = new StackPanel
            {
                Margin = new Avalonia.Thickness(0, 12, 0, 0),
                Orientation = Avalonia.Layout.Orientation.Horizontal,
                Spacing = 10,
                HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Right,
                Children = { cancel, proceed }
            };
            DockPanel.SetDock(bar, Dock.Bottom);
            shell.Children.Add(bar);
            shell.Children.Add(new ListBox { ItemsSource = rows.Select(r => r.Title).ToArray() });
            modal.Content = shell;
            if (!await modal.ShowDialog<bool>(top)) return;
            var result = App.Store.ImportMacPrivateKnowledge(rows);
            note.Text = $"已导入 {result.Added} · 已跳过 {result.Skipped}";
            ReloadPrivate();
            FilterAndRender();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException
                                       or Microsoft.Data.Sqlite.SqliteException or NotSupportedException
                                       or InvalidDataException)
        {
            note.Text = "导入失败。请检查 JSON 文件；原笔记未更改。";
        }
    }

    private async void OnExport(object? sender, RoutedEventArgs e)
    {
        if (!_privateScope) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var note = this.FindControl<TextBlock>("Message")!;
        try
        {
            var file = await top.StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                Title = "导出私人知识点",
                SuggestedFileName = "MedCore私人知识点.json",
                DefaultExtension = "json",
                FileTypeChoices = new[]
                {
                    new FilePickerFileType("MedCore JSON")
                    {
                        Patterns = new[] { "*.json" },
                        MimeTypes = new[] { "application/json" }
                    }
                }
            });
            if (file is null) return;
            var data = App.Store.ExportMacPrivateKnowledge();
            var path = file.TryGetLocalPath();
            if (string.IsNullOrEmpty(path))
            {
                await using var stream = await file.OpenWriteAsync();
                await stream.WriteAsync(data);
            }
            else
            {
                await File.WriteAllBytesAsync(path, data);
            }
            note.Text = "已导出私人知识点 JSON。";
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException
                                       or Microsoft.Data.Sqlite.SqliteException or NotSupportedException
                                       or InvalidDataException)
        {
            note.Text = "导出失败。请选择可写入的本地文件夹。";
        }
    }

    private void SelectId(string id)
    {
        while (true)
        {
            var idx = _shown.FindIndex(x => x.Id == id);
            if (idx >= 0)
            {
                this.FindControl<ListBox>("List")!.SelectedIndex = idx;
                RenderSelectedDetail();
                return;
            }
            if (_shown.Count >= _filtered.Count) return;
            _pageSize += 50;
            FilterAndRender(keepSelection: false);
        }
    }
}
