using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class AiView : UserControl
{
    public AiView()
    {
        AvaloniaXamlLoader.Load(this);
        var box = this.FindControl<ComboBox>("ModelBox")!;
        box.ItemsSource = AiService.Models.ToList();
        box.SelectedItem = App.Ai.Model;
        UpdateStatus();
    }

    private void UpdateStatus()
    {
        this.FindControl<TextBlock>("KeyStatus")!.Text = App.Ai.Ready
            ? $"已设置 Key（{Mask(App.Ai.ApiKey!)}），当前模型 {App.Ai.Model}"
            : "尚未设置 Key。前往 platform.deepseek.com 获取后填入。";
    }

    private static string Mask(string key) => key.Length <= 8 ? "****" : key[..4] + "…" + key[^4..];
    private string T(string name) => this.FindControl<TextBox>(name)!.Text?.Trim() ?? "";
    private void Say(string text) => this.FindControl<TextBlock>("Answer")!.Text = text;

    private void OnSaveKey(object? sender, RoutedEventArgs e)
    {
        App.Ai.SaveKey(this.FindControl<TextBox>("KeyBox")!.Text ?? "");
        this.FindControl<TextBox>("KeyBox")!.Text = "";
        UpdateStatus();
    }

    private void OnClearKey(object? sender, RoutedEventArgs e) { App.Ai.SaveKey(""); UpdateStatus(); }

    private void OnModelChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (this.FindControl<ComboBox>("ModelBox")!.SelectedItem is string m) App.Ai.Model = m;
    }

    private async Task Run(Func<Task<AiReply>> action)
    {
        if (!App.Ai.Ready) { Say("请先设置 API Key。"); return; }
        Say("正在生成…");
        this.FindControl<TextBlock>("Usage")!.Text = "";
        try
        {
            var r = await action();
            Say(r.Content);
            this.FindControl<TextBlock>("Usage")!.Text =
                $"{r.Model} · 输入 {r.PromptTokens} / 输出 {r.CompletionTokens} tokens";
        }
        catch (Exception ex) { Say(ex.Message); }
    }

    private async void OnAsk(object? sender, RoutedEventArgs e)
    {
        var q = T("AskQuestion");
        if (q.Length == 0) { Say("请填写问题。"); return; }
        await Run(() => App.Ai.AskAsync(q, T("AskContext")));
    }

    private async void OnQuiz(object? sender, RoutedEventArgs e)
    {
        var ex = T("QuizExcerpt");
        if (ex.Length == 0) { Say("请填写教材片段。"); return; }
        await Run(() => App.Ai.GenerateQuizAsync(ex, T("QuizRequirement")));
    }

    private async void OnExplain(object? sender, RoutedEventArgs e)
    {
        var opts = T("ExpOptions").Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (opts.Length < 2) { Say("至少两个选项，用 | 分隔。"); return; }
        if (!int.TryParse(T("ExpAnswer"), out var a) || a < 0 || a >= opts.Length) { Say("答案序号超出范围。"); return; }
        await Run(() => App.Ai.ExplainQuestionAsync(T("ExpPrompt"), opts, new[] { a }, T("ExpEvidence")));
    }

    private async void OnSuggestExam(object? sender, RoutedEventArgs e)
    {
        var book = T("ExamTextbook");
        var chapter = T("ExamChapter");
        var available = App.Bank.Count(q => (book.Length == 0 || q.Textbook == book) &&
                                            (chapter.Length == 0 || q.Chapter == chapter));
        await Run(() => App.Ai.SuggestExamAsync(book.Length == 0 ? "全部教材" : book,
                                                chapter.Length == 0 ? "全部章节" : chapter, available));
    }

    private async void OnMatchChapter(object? sender, RoutedEventArgs e)
    {
        var point = T("MatchPoint");
        if (point.Length == 0) { Say("请填写知识点。"); return; }
        var chapters = App.Bank.Select(q => q.Chapter).Where(c => c.Length > 0).Distinct().ToList();
        await Run(() => App.Ai.MatchChapterAsync(point, chapters));
    }

    private async void OnReview(object? sender, RoutedEventArgs e)
    {
        var opts = T("RevOptions").Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (opts.Length < 2) { Say("至少两个选项。"); return; }
        int.TryParse(T("RevAnswer"), out var a);
        await Run(() => App.Ai.ReviewContributionAsync(T("RevPrompt"), opts, a, T("RevExplain")));
    }

    private async void OnEvidence(object? sender, RoutedEventArgs e)
    {
        if (T("EvPrompt").Length == 0 || T("EvText").Length == 0) { Say("请填写题干与教材原文。"); return; }
        await Run(() => App.Ai.CheckEvidenceAsync(T("EvPrompt"), T("EvText")));
    }
}
