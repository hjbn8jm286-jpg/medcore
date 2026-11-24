using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class ImportExportView : UserControl
{
    public ImportExportView()
    {
        AvaloniaXamlLoader.Load(this);
        this.FindControl<TextBlock>("Status")!.Text =
            $"私人题库 {App.Store.Private.Count()} 题 · 公共题库 {App.Bank.Count} 题";
    }

    private async void OnExportPrivate(object? sender, RoutedEventArgs e)
    {
        var json = QuestionExchange.Export(App.Store.Private.All());
        await Save(json, "medcore-private-questions.json");
    }

    private async void OnExportAll(object? sender, RoutedEventArgs e)
    {
        var json = QuestionExchange.Export(App.Bank);
        await Save(json, "medcore-all-questions.json");
    }

    private async Task Save(string json, string suggested)
    {
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var file = await top.StorageProvider.SaveFilePickerAsync(new Avalonia.Platform.Storage.FilePickerSaveOptions
        {
            Title = "导出题库",
            SuggestedFileName = suggested,
            DefaultExtension = "json",
            FileTypeChoices = new[]
            {
                new Avalonia.Platform.Storage.FilePickerFileType("JSON") { Patterns = new[] { "*.json" } }
            }
        });
        if (file is null) return;
        await using var stream = await file.OpenWriteAsync();
        await using var writer = new StreamWriter(stream);
        await writer.WriteAsync(json);
        this.FindControl<TextBlock>("Log")!.Text = $"已导出到 {file.Name}（{json.Length} 字符）";
    }

    private async void OnImportClipboard(object? sender, RoutedEventArgs e)
    {
        var top = TopLevel.GetTopLevel(this);
        var text = top is null ? null : await top.Clipboard!.GetTextAsync();
        if (string.IsNullOrWhiteSpace(text))
        {
            this.FindControl<TextBlock>("Log")!.Text = "剪贴板为空。";
            return;
        }
        DoImport(text);
    }

    private void OnImportText(object? sender, RoutedEventArgs e) =>
        DoImport(this.FindControl<TextBox>("PasteBox")!.Text ?? "");

    private void DoImport(string json)
    {
        var log = this.FindControl<TextBlock>("Log")!;
        try
        {
            var result = QuestionExchange.Import(json, App.Store.Private);
            log.Text = $"导入完成：新增 {result.Inserted} 题，跳过重复 {result.Skipped} 题，无效 {result.Invalid} 题。";
            this.FindControl<TextBlock>("Status")!.Text =
                $"私人题库 {App.Store.Private.Count()} 题 · 公共题库 {App.Bank.Count} 题";
        }
        catch (Exception ex)
        {
            log.Text = ex.Message;
        }
    }
}
