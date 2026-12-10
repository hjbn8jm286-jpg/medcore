using Avalonia.Controls;
using Avalonia.Markup.Xaml;

namespace MedCore.App.Views;

/// <summary>从章节目录进入的定向练习窗口，只练该教材该章的题。</summary>
public partial class ChapterPracticeWindow : Window
{
    public ChapterPracticeWindow() : this("", "") { }

    public ChapterPracticeWindow(string textbook, string chapter, IReadOnlyList<MedCore.Core.Models.Question>? source = null)
    {
        AvaloniaXamlLoader.Load(this);
        Title = $"{textbook} · {chapter}";
        this.FindControl<ContentControl>("Host")!.Content = new PracticeView(textbook, chapter, null, source);
    }
}
