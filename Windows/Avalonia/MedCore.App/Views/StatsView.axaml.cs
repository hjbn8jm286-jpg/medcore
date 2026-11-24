using Avalonia.Controls;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class StatsView : UserControl
{
    public StatsView()
    {
        AvaloniaXamlLoader.Load(this);
        var service = new StatsService(App.Store);
        var overall = service.Overall(App.Bank);
        this.FindControl<TextBlock>("Summary")!.Text =
            $"题库 {overall.QuestionTotal} 题 · 已作答 {overall.Attempted} 次 · " +
            $"正确率 {overall.Accuracy:P1} · 错题 {overall.MistakeCount} · 收藏 {overall.FavoriteCount}";

        var rows = service.ByChapter(App.Bank)
            .Select(s => new Row(
                $"{s.Textbook} · {s.Chapter}",
                $"作答 {s.Attempted} 次，正确 {s.Correct} 次",
                $"{s.Accuracy:P0}"))
            .ToList();
        this.FindControl<ItemsControl>("List")!.ItemsSource = rows;
    }

    public sealed record Row(string Header, string Body, string Right);
}
