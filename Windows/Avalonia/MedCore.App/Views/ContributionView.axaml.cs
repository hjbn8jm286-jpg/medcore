using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;
using MedCore.Core.Models;

namespace MedCore.App.Views;

public partial class ContributionView : UserControl
{
    private static readonly ContributionService Service = new();

    public ContributionView()
    {
        AvaloniaXamlLoader.Load(this);
        UpdateStatus();
    }

    private void UpdateStatus()
    {
        var signedIn = App.Account.Session is not null;
        this.FindControl<TextBlock>("Status")!.Text = signedIn
            ? "已登录，可提交与查看投稿。提交内容会进入人工审核队列。"
            : "未登录：投稿需要账号，请先到「账号」页登录。";
    }

    private void Say(string text) => this.FindControl<TextBlock>("Message")!.Text = text;

    private async void OnSubmit(object? sender, RoutedEventArgs e)
    {
        var session = App.Account.Session;
        if (session is null) { Say("请先登录。"); return; }
        if (this.FindControl<CheckBox>("Rights")!.IsChecked != true) { Say("请勾选授权确认。"); return; }

        var source = this.FindControl<TextBox>("Source")!.Text?.Trim() ?? "";
        if (source.Length == 0) { Say("请填写来源与授权说明。"); return; }

        var textbook = this.FindControl<TextBox>("Textbook")!.Text?.Trim() ?? "";
        var chapter = this.FindControl<TextBox>("Chapter")!.Text?.Trim() ?? "";
        var prompt = this.FindControl<TextBox>("Prompt")!.Text?.Trim() ?? "";
        var optionsRaw = this.FindControl<TextBox>("Options")!.Text ?? "";
        var explanation = this.FindControl<TextBox>("Explanation")!.Text?.Trim() ?? "";
        var knowledge = this.FindControl<TextBox>("Knowledge")!.Text ?? "";
        var answerRaw = this.FindControl<TextBox>("Answer")!.Text?.Trim() ?? "";

        var options = optionsRaw.Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (textbook.Length == 0 || chapter.Length == 0 || prompt.Length == 0) { Say("教材、章节、题干都必须填写。"); return; }
        if (options.Length < 2) { Say("至少两个选项，用 | 分隔。"); return; }
        if (explanation.Length == 0) { Say("解析必须填写（服务端要求）。"); return; }
        if (!int.TryParse(answerRaw, out var answer) || answer < 0 || answer >= options.Length)
        { Say($"正确选项序号需在 0–{options.Length - 1}。"); return; }

        var q = new Question
        {
            Id = "contrib", Textbook = textbook, Chapter = chapter, Prompt = prompt,
            Options = options, AnswerIndices = new[] { answer }, Explanation = explanation,
            Knowledge = knowledge, Kind = "单选"
        };

        Say("正在提交…");
        try
        {
            var result = await Service.SubmitQuestionAsync(session.AccessToken, q, source);
            Say($"已提交，状态：{ContributionService.StateLabel(result.State)}（编号 {result.Id[..Math.Min(8, result.Id.Length)]}）");
            await ReloadAsync();
        }
        catch (Exception ex) { Say(ex.Message); }
    }

    private async void OnRefresh(object? sender, RoutedEventArgs e) => await ReloadAsync();

    private async Task ReloadAsync()
    {
        var session = App.Account.Session;
        if (session is null) return;
        try
        {
            var items = await Service.MineAsync(session.AccessToken);
            this.FindControl<ItemsControl>("List")!.ItemsSource = items
                .Select(i => new Row($"{ContributionService.StateLabel(i.State)} · {i.Title}",
                                      string.IsNullOrEmpty(i.Reason) ? $"编号 {i.Id}" : $"原因：{i.Reason}"))
                .ToList();
        }
        catch (Exception ex) { Say(ex.Message); }
    }

    public sealed record Row(string Header, string Body);
}
