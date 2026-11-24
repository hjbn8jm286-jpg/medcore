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

    private static string Mask(string key) =>
        key.Length <= 8 ? "****" : key[..4] + "…" + key[^4..];

    private void OnSaveKey(object? sender, RoutedEventArgs e)
    {
        App.Ai.SaveKey(this.FindControl<TextBox>("KeyBox")!.Text ?? "");
        this.FindControl<TextBox>("KeyBox")!.Text = "";
        UpdateStatus();
    }

    private void OnClearKey(object? sender, RoutedEventArgs e)
    {
        App.Ai.SaveKey("");
        UpdateStatus();
    }

    private void OnModelChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (this.FindControl<ComboBox>("ModelBox")!.SelectedItem is string m) App.Ai.Model = m;
    }

    private void OnFillFromQuestion(object? sender, RoutedEventArgs e)
    {
        var q = App.Bank.FirstOrDefault();
        if (q is null) return;
        this.FindControl<TextBox>("ContextBox")!.Text =
            $"题干：{q.Prompt}\n选项：{string.Join("；", q.Options)}\n解析：{q.Explanation}";
        this.FindControl<TextBox>("QuestionBox")!.Text = "请解释这道题的考点，并指出错误选项为什么错。";
    }

    private async void OnAsk(object? sender, RoutedEventArgs e)
    {
        var question = this.FindControl<TextBox>("QuestionBox")!.Text?.Trim() ?? "";
        if (question.Length == 0) { this.FindControl<TextBlock>("Answer")!.Text = "请先填写问题。"; return; }
        var context = this.FindControl<TextBox>("ContextBox")!.Text;
        this.FindControl<TextBlock>("Answer")!.Text = "正在生成…";
        this.FindControl<TextBlock>("Usage")!.Text = "";
        try
        {
            var reply = await App.Ai.AskAsync(question, context);
            this.FindControl<TextBlock>("Answer")!.Text = reply.Content;
            this.FindControl<TextBlock>("Usage")!.Text =
                $"{reply.Model} · 输入 {reply.PromptTokens} / 输出 {reply.CompletionTokens} tokens";
        }
        catch (Exception ex)
        {
            this.FindControl<TextBlock>("Answer")!.Text = ex.Message;
        }
    }
}
