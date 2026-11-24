using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;

namespace MedCore.App.Views;

public partial class PrivateBankView : UserControl
{
    public PrivateBankView()
    {
        AvaloniaXamlLoader.Load(this);
        Reload();
    }

    private void Reload()
    {
        var items = App.Store.Private.All()
            .Select(q => new Row($"{q.Textbook} · {q.Kind}", q.Prompt))
            .ToList();
        this.FindControl<TextBlock>("Subtitle")!.Text = $"共 {items.Count} 道私人题（存于本机 SQLite）";
        this.FindControl<ItemsControl>("List")!.ItemsSource = items;
    }

    private void OnAdd(object? sender, RoutedEventArgs e)
    {
        var msg = this.FindControl<TextBlock>("Message")!;
        msg.Text = "";
        var textbook = this.FindControl<TextBox>("TextbookInput")!.Text?.Trim() ?? "";
        var prompt = this.FindControl<TextBox>("PromptInput")!.Text?.Trim() ?? "";
        var optionsRaw = this.FindControl<TextBox>("OptionsInput")!.Text ?? "";
        var answerRaw = this.FindControl<TextBox>("AnswerInput")!.Text?.Trim() ?? "";
        var explain = this.FindControl<TextBox>("ExplainInput")!.Text ?? "";

        if (textbook.Length == 0) { msg.Text = "请填写教材名称。"; return; }
        if (prompt.Length == 0) { msg.Text = "请填写题干。"; return; }
        var options = optionsRaw.Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (options.Length < 2) { msg.Text = "至少需要两个选项，用 | 分隔。"; return; }
        if (!int.TryParse(answerRaw, out var answer) || answer < 0 || answer >= options.Length)
        { msg.Text = $"正确选项序号需在 0–{options.Length - 1} 之间。"; return; }

        var ok = App.Store.Private.Add(textbook, prompt, options, answer, explain);
        msg.Text = ok ? "已添加。" : "该题目已存在（按教材+题干去重），未重复添加。";
        if (ok)
        {
            this.FindControl<TextBox>("PromptInput")!.Text = "";
            this.FindControl<TextBox>("OptionsInput")!.Text = "";
            this.FindControl<TextBox>("AnswerInput")!.Text = "";
            this.FindControl<TextBox>("ExplainInput")!.Text = "";
            Reload();
        }
    }

    public sealed record Row(string Header, string Body);
}
