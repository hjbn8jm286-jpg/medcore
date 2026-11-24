using Avalonia.Controls;
using Avalonia.Markup.Xaml;

namespace MedCore.App.Views;

public partial class QuestionListView : UserControl
{
    public enum Mode { Mistakes, Favorites }

    public QuestionListView() : this(Mode.Mistakes) { }

    public QuestionListView(Mode mode)
    {
        AvaloniaXamlLoader.Load(this);
        var ids = mode == Mode.Mistakes ? App.Store.MistakeIds() : App.Store.FavoriteIds();
        var items = App.Bank.Where(q => ids.Contains(q.Id))
            .Select(q => new Row($"{q.Textbook} · {q.Chapter}", q.Prompt)).ToList();

        this.FindControl<TextBlock>("Title")!.Text = mode == Mode.Mistakes ? "错题复习" : "我的收藏";
        this.FindControl<TextBlock>("Subtitle")!.Text = $"共 {items.Count} 题";
        this.FindControl<ItemsControl>("List")!.ItemsSource = items;
    }

    public sealed record Row(string Header, string Body);
}
