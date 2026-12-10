using MedCore.App.Data;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using Avalonia.Threading;
using MedCore.Core.Algorithms;
using MedCore.Core.Models;

namespace MedCore.App.Views;

public partial class ExamView : UserControl
{
    private ExamPaper? _paper;
    private readonly List<(Question Q, Func<HashSet<int>> Picked)> _answers = new();
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(1) };
    private DateTimeOffset _deadline;
    private int _cutaways;
    private bool _running;
    private Window? _host;

    public ExamView()
    {
        AvaloniaXamlLoader.Load(this);
        var tb = this.FindControl<ComboBox>("TextbookBox")!;
        tb.ItemsSource = new[] { "全部教材" }.Concat(App.Bank.Select(q => q.Textbook).Distinct().OrderBy(x => x)).ToList();
        tb.SelectedIndex = 0;
        _timer.Tick += (_, _) => OnTick();
        AttachedToVisualTree += (_, _) =>
        {
            _host = TopLevel.GetTopLevel(this) as Window;
            if (_host is not null) _host.Deactivated += OnHostDeactivated;
        };
        DetachedFromVisualTree += (_, _) =>
        {
            _timer.Stop();
            if (_host is not null) _host.Deactivated -= OnHostDeactivated;
        };
    }

    private void OnBuild(object? sender, RoutedEventArgs e)
    {
        var book = this.FindControl<ComboBox>("TextbookBox")!.SelectedItem as string;
        var countItem = this.FindControl<ComboBox>("CountBox")!.SelectedItem as ComboBoxItem;
        var count = countItem?.Content?.ToString() switch { "10 题" => 10, "50 题" => 50, _ => 20 };
        var minutes = 60;
        if (this.FindControl<ComboBox>("TimerBox")!.SelectedItem is ComboBoxItem t && t.Tag is string tag)
            int.TryParse(tag, out minutes);

        var attempted = App.Store.AttemptedIds();
        var blueprint = new ExamBlueprint(
            Textbook: book is null or "全部教材" ? null : book,
            Count: count);
        _paper = ExamBuilder.Build(blueprint, App.Bank, attempted);

        this.FindControl<TextBlock>("Meta")!.Text =
            $"{_paper.Title} · {_paper.Questions.Count} 题 · 考试期间第二次切出 MedCore 将立即交卷。";
        this.FindControl<TextBlock>("Score")!.Text = "";
        this.FindControl<Button>("Submit")!.IsEnabled = _paper.Questions.Count > 0;
        this.FindControl<Button>("ExportPdf")!.IsEnabled = _paper.Questions.Count > 0;
        _cutaways = 0;
        _running = _paper.Questions.Count > 0;
        if (_running && minutes > 0)
        {
            _deadline = DateTimeOffset.Now.AddMinutes(minutes);
            _timer.Start();
            OnTick();
        }
        Render();
    }

    private void OnTick()
    {
        if (!_running) { _timer.Stop(); return; }
        var left = _deadline - DateTimeOffset.Now;
        if (left <= TimeSpan.Zero)
        {
            this.FindControl<TextBlock>("TimerLabel")!.Text = "限时：0 分钟";
            Finish(auto: true);
            return;
        }
        this.FindControl<TextBlock>("TimerLabel")!.Text =
            $"限时：{(int)Math.Ceiling(left.TotalMinutes)} 分钟";
    }

    private void OnHostDeactivated(object? sender, EventArgs e)
    {
        if (!_running) return;
        _cutaways++;
        if (_cutaways == 1)
            this.FindControl<TextBlock>("Score")!.Text = "已切出 1 次，再次切出将立即交卷。";
        else if (_cutaways >= 2)
        {
            this.FindControl<TextBlock>("Score")!.Text = "已因第二次切出应用结束考试。";
            Finish(auto: true);
        }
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
            var display = ReviewedQuizDisplay.For(q, InterfaceLanguage.CurrentCode);
            var block = new StackPanel { Spacing = 6 };
            block.Children.Add(new TextBlock
            {
                Text = $"{i + 1}. [{q.Kind}] {display(q.Prompt)}",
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
                        var cb = new CheckBox { Content = $"{(char)('A' + k)}. {display(q.Options[k])}" };
                        cb.IsCheckedChanged += (_, _) => { if (cb.IsChecked == true) picked.Add(idx); else picked.Remove(idx); };
                        block.Children.Add(cb);
                    }
                    else
                    {
                        var rb = new RadioButton { Content = $"{(char)('A' + k)}. {display(q.Options[k])}" };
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

    private async void OnSubmit(object? sender, RoutedEventArgs e)
    {
        if (!_running) return;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is not null)
        {
            var confirm = new Window
            {
                Title = "确认交卷",
                Width = 360,
                Height = 160,
                WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Content = BuildConfirm()
            };
            var ok = await confirm.ShowDialog<bool>(top);
            if (!ok) return;
        }
        Finish(auto: false);
    }

    private Control BuildConfirm()
    {
        var panel = new StackPanel { Margin = new Avalonia.Thickness(20), Spacing = 16 };
        panel.Children.Add(new TextBlock { Text = "确认交卷？", FontSize = 16, TextWrapping = TextWrapping.Wrap });
        panel.Children.Add(new TextBlock { Text = "交卷后不能修改答案。", Foreground = Brushes.Gray, TextWrapping = TextWrapping.Wrap });
        var buttons = new StackPanel { Orientation = Avalonia.Layout.Orientation.Horizontal, Spacing = 10, HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Right };
        var cancel = new Button { Content = "取消" };
        var ok = new Button { Content = "交卷并判分" };
        buttons.Children.Add(cancel);
        buttons.Children.Add(ok);
        panel.Children.Add(buttons);
        cancel.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close(false);
        ok.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close(true);
        return panel;
    }

    private void Finish(bool auto)
    {
        if (_paper is null || !_running) return;
        _running = false;
        _timer.Stop();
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
        var score = this.FindControl<TextBlock>("Score")!;
        var prefix = auto && _cutaways >= 2 ? "已因第二次切出应用结束考试。" + " " : "";
        score.Text = prefix + (objective == 0 ? "本次为自评题型，请对照参考答案" : $"客观题得分 {right}/{objective}");
        this.FindControl<Button>("Submit")!.IsEnabled = false;
    }
}
