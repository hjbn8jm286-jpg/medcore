using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using MedCore.Core.Algorithms;
using MedCore.Core.Models;

namespace MedCore.App.Views;

public partial class ExamView : UserControl
{
    private ExamPaper? _paper;
    private readonly List<(Question Q, Func<HashSet<int>> Picked)> _answers = new();

    public ExamView()
    {
        AvaloniaXamlLoader.Load(this);
        var tb = this.FindControl<ComboBox>("TextbookBox")!;
        tb.ItemsSource = new[] { "全部教材" }.Concat(App.Bank.Select(q => q.Textbook).Distinct().OrderBy(x => x)).ToList();
        tb.SelectedIndex = 0;
    }

    private void OnBuild(object? sender, RoutedEventArgs e)
    {
        var book = this.FindControl<ComboBox>("TextbookBox")!.SelectedItem as string;
        var countItem = this.FindControl<ComboBox>("CountBox")!.SelectedItem as ComboBoxItem;
        var count = countItem?.Content?.ToString() switch { "10 题" => 10, "50 题" => 50, _ => 20 };

        var attempted = App.Store.AttemptedIds();
        var blueprint = new ExamBlueprint(
            Textbook: book is null or "全部教材" ? null : book,
            Count: count);
        _paper = ExamBuilder.Build(blueprint, App.Bank, attempted);

        this.FindControl<TextBlock>("Meta")!.Text =
            $"{_paper.Title} · {_paper.Questions.Count} 题 · 生成于 {_paper.Created:HH:mm}";
        this.FindControl<TextBlock>("Score")!.Text = "";
        this.FindControl<Button>("Submit")!.IsEnabled = _paper.Questions.Count > 0;
        this.FindControl<Button>("ExportPdf")!.IsEnabled = _paper.Questions.Count > 0;
        Render();
    }

    private void Render()
    {
        var panel = this.FindControl<StackPanel>("Paper")!;
        panel.Children.Clear();
        _answers.Clear();
        if (_paper is null) return;

        for (var i = 0; i < _paper.Questions.Count; i++)
        {
            var q = _paper.Questions[i];
            var block = new StackPanel { Spacing = 6 };
            block.Children.Add(new TextBlock
            {
                Text = $"{i + 1}. [{q.Kind}] {q.Prompt}",
                TextWrapping = TextWrapping.Wrap,
                FontWeight = FontWeight.SemiBold
            });

            var picked = new HashSet<int>();
            if (q.IsObjective)
            {
                var multi = q.Kind == "多选";
                for (var k = 0; k < q.Options.Count; k++)
                {
                    var idx = k;
                    if (multi)
                    {
                        var cb = new CheckBox { Content = $"{(char)('A' + k)}. {q.Options[k]}" };
                        cb.IsCheckedChanged += (_, _) => { if (cb.IsChecked == true) picked.Add(idx); else picked.Remove(idx); };
                        block.Children.Add(cb);
                    }
                    else
                    {
                        var rb = new RadioButton { Content = $"{(char)('A' + k)}. {q.Options[k]}" };
                        rb.GroupName = $"exam_{i}";
                        rb.IsCheckedChanged += (_, _) => { if (rb.IsChecked == true) { picked.Clear(); picked.Add(idx); } };
                        block.Children.Add(rb);
                    }
                }
            }
            else
            {
                block.Children.Add(new TextBlock { Text = "（自评题型，交卷后按参考答案自行核对）", Foreground = Brushes.Gray });
            }

            _answers.Add((q, () => picked));
            panel.Children.Add(block);
        }
    }

    private async void OnExportPdf(object? sender, RoutedEventArgs e)
    {
        if (_paper is null) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var file = await top.StorageProvider.SaveFilePickerAsync(new Avalonia.Platform.Storage.FilePickerSaveOptions
        {
            Title = "导出试卷 PDF",
            SuggestedFileName = "medcore-exam.pdf",
            DefaultExtension = "pdf",
            FileTypeChoices = new[]
            {
                new Avalonia.Platform.Storage.FilePickerFileType("PDF") { Patterns = new[] { "*.pdf" } }
            }
        });
        if (file is null) return;
        var bytes = MedCore.Core.Data.PdfExport.Export(_paper.Title, _paper.Questions);
        await using var stream = await file.OpenWriteAsync();
        await stream.WriteAsync(bytes);
        this.FindControl<TextBlock>("Meta")!.Text += $"   · 已导出 PDF（{bytes.Length} 字节）";
    }

    private void OnSubmit(object? sender, RoutedEventArgs e)
    {
        if (_paper is null) return;
        var right = 0;
        var objective = 0;
        foreach (var (q, picked) in _answers)
        {
            if (!q.IsObjective) continue;
            objective++;
            var ok = picked().SetEquals(q.AnswerIndices);
            if (ok) right++;
            App.Store.RecordAttempt(q.Id, picked().Count > 0 ? picked().Min() : -1, ok);
        }
        this.FindControl<TextBlock>("Score")!.Text =
            objective == 0 ? "本次为自评题型，请对照参考答案" : $"客观题得分 {right}/{objective}";
        this.FindControl<Button>("Submit")!.IsEnabled = false;
    }
}
