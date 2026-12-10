using MedCore.App.Data;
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
            .Select(q => new Row(q.Id, $"{q.Textbook} · {q.Chapter}", ReviewedQuizDisplay.For(q, InterfaceLanguage.CurrentCode)(q.Prompt))).ToList();

        this.FindControl<TextBlock>("Title")!.Text = mode == Mode.Mistakes ? "错题复习" : "我的收藏";
        var visibleIds = App.Bank.Select(question => question.Id).ToHashSet();
        int unavailable = ids.Count(id => !visibleIds.Contains(id));
        this.FindControl<TextBlock>("Subtitle")!.Text = unavailable == 0
            ? $"共 {items.Count} 题"
            : $"可查看 {items.Count} 题，另有 {unavailable} 条记录的题目未在当前题库中加载。";
        this.FindControl<ItemsControl>("List")!.ItemsSource = items;
    }

    private void OnOpenQuestion(object? sender, Avalonia.Interactivity.RoutedEventArgs e)
    {
        if (sender is not Button {Tag: string id} || TopLevel.GetTopLevel(this) is not Window owner) return;
        var question = App.Bank.FirstOrDefault(q => q.Id == id);
        if (question is not null) new DetachedQuestionWindow(new[] {question}, id).Show(owner);
    }

    public sealed record Row(string Id, string Header, string Body);
}
