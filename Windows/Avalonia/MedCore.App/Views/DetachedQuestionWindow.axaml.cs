using Avalonia.Controls;
using Avalonia.Markup.Xaml;

namespace MedCore.App.Views;

/// <summary>独立窗口练习。与 macOS 版的「拖到窗口外 / 在独立窗口打开」对应。</summary>
public partial class DetachedQuestionWindow : Window
{
    public DetachedQuestionWindow() : this(null, null) { }

    public DetachedQuestionWindow(IReadOnlyList<MedCore.Core.Models.Question>? questions, string? selectedId)
    {
        AvaloniaXamlLoader.Load(this);
        this.FindControl<ContentControl>("Host")!.Content = new PracticeView(null, null, null, questions, selectedId);
    }
}
