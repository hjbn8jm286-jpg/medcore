using System.Text;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Platform.Storage;
using MedCore.App.Data;
using MedCore.Core.Data;
using MedCore.Core.Models;

namespace MedCore.App.Views;

public partial class ImportExportView : UserControl
{
    private QuestionDocument.Draft? _draft;

    public ImportExportView()
    {
        InitializeComponent();
        RefreshCounts();
    }

    private void RefreshCounts() =>
        Status.Text = $"私人题库 {App.Store.Private.Count()} 题 · 公共题库 {App.Bank.Count} 题";

    private void OnDraftChanged(object? sender, TextChangedEventArgs e)
    {
        if (ConfirmImport is null) return;
        if (PasteBox.Text == _previewText) return;
        _draft = null;
        ConfirmImport.IsEnabled = false;
        PreviewSummary.Text = "";
    }

    private string? _previewText;

    private void Preview()
    {
        _draft = null;
        ConfirmImport.IsEnabled = false;
        PreviewSummary.Text = "";
        _previewText = PasteBox.Text;
        _draft = QuestionDocument.Preview(_previewText ?? "");
        PreviewSummary.Text = $"可导入 {_draft.Count} 题" + (_draft.Invalid > 0 ? $"，另有 {_draft.Invalid} 条无效记录将跳过。" : "。");
        ConfirmImport.IsEnabled = true;
    }

    private async Task WithFeedback(Func<Task> action)
    {
        if (!Modes.IsEnabled) return;
        Modes.IsEnabled = false;
        Log.Text = "";
        try { await action(); }
        catch (Exception ex) { Log.Text = $"操作未完成：{ex.Message}"; }
        finally { Modes.IsEnabled = true; }
    }

    private async void OnChooseDocument(object? sender, RoutedEventArgs e) =>
        await WithFeedback(async () =>
        {
            var top = TopLevel.GetTopLevel(this);
            if (top is null) return;
            var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                Title = "预览导入",
                FileTypeFilter = [new FilePickerFileType("Word、PDF、文本或题库 JSON") { Patterns = ["*.docx","*.pdf","*.txt","*.json"] }]
            });
            if (files.Count == 0) return;
            await using var stream = await files[0].OpenReadAsync();
            await ReadForPreviewAsync(stream, files[0].Name);
        });

    internal async Task ReadForPreviewAsync(Stream stream, string name)
    {
        _draft = null;
        ConfirmImport.IsEnabled = false;
        PreviewSummary.Text = "";
        PasteBox.Text = await DocumentTextReader.ReadAsync(stream, name);
        Preview();
        Log.Text = $"已读取 {name}";
    }

    private async void OnImportClipboard(object? sender, RoutedEventArgs e) =>
        await WithFeedback(async () =>
        {
            var clipboard = TopLevel.GetTopLevel(this)?.Clipboard;
            if (clipboard is null) return;
            PasteBox.Text = await clipboard.GetTextAsync() ?? "";
            Preview();
        });

    private async void OnPreview(object? sender, RoutedEventArgs e) => await WithFeedback(() =>
    {
        Preview();
        return Task.CompletedTask;
    });

    private async void OnConfirm(object? sender, RoutedEventArgs e) => await WithFeedback(() =>
    {
        if (_draft is null || PasteBox.Text != _previewText) return Task.CompletedTask;
        var result = QuestionExchange.Import(_draft.Json, App.Store.Private);
        _draft = null;
        ConfirmImport.IsEnabled = false;
        PreviewSummary.Text = "";
        Log.Text = $"新增 {result.Inserted} 题，跳过重复 {result.Skipped} 题，无效 {result.Invalid} 题。";
        RefreshCounts();
        return Task.CompletedTask;
    });

    private async void OnExportPrivate(object? sender, RoutedEventArgs e)
    {
        var rows = App.Store.Private.All();
        await SaveFile("json", "medcore-private-questions", () => Encoding.UTF8.GetBytes(QuestionExchange.Export(rows)));
    }

    private async void OnExportAll(object? sender, RoutedEventArgs e)
    {
        var rows = App.Bank.Concat(App.Store.Private.All()).ToArray();
        await SaveFile("json", "medcore-all-questions", () => Encoding.UTF8.GetBytes(QuestionExchange.Export(rows)));
    }

    private async void OnExportDocument(object? sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string format }) return;
        var rows = Scope.SelectedIndex switch
        {
            1 => App.Bank, 2 => App.Bank.Concat(App.Store.Private.All()).ToArray(), _ => App.Store.Private.All()
        };
        if (rows.Count == 0) { Log.Text = "所选范围没有可导出的题目。"; return; }
        bool teacher = Version.SelectedIndex == 1;
        await SaveFile(format, teacher ? "MedCore-教师版" : "MedCore-学生版", () => EncodeDocument(rows, format, teacher));
    }

    internal static byte[] EncodeDocument(IEnumerable<Question> rows, string format, bool teacher)
    {
        var text = QuestionDocument.Format(rows, teacher);
        return format switch { "docx" => DocumentExport.ToDocx(text), "pdf" => SimplePdf.FromPlainText(text),
            _ => throw new NotSupportedException(format) };
    }

    private async Task SaveFile(string format, string fileName, Func<byte[]> getBytes) => await WithFeedback(async () =>
    {
        var top = TopLevel.GetTopLevel(this);
        if (top is null) return;
        var file = await top.StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
        {
            Title = "导出题库", SuggestedFileName = fileName + "." + format, DefaultExtension = format,
            FileTypeChoices = [new FilePickerFileType(format.ToUpperInvariant()) { Patterns = ["*." + format] }]
        });
        if (file is null) return;
        var bytes = await Task.Run(getBytes);
        if (file.TryGetLocalPath() is string destination)
        {
            var temp = Path.Combine(Path.GetDirectoryName(destination)!, $".medcore-{Guid.NewGuid():N}.tmp");
            try { await File.WriteAllBytesAsync(temp, bytes); File.Move(temp, destination, true); }
            finally { File.Delete(temp); }
        }
        else
        {
            await using var output = await file.OpenWriteAsync();
            if (output.CanSeek) output.SetLength(0);
            await output.WriteAsync(bytes);
        }
        Log.Text = $"已导出 {file.Name}";
    });

    private void OnOpenDedup(object? sender, RoutedEventArgs e) => (VisualRoot as MainWindow)?.ShowPage("dedup");
}
