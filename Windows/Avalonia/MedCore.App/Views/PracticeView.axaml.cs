using MedCore.App.Data;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using MedCore.Core.Data;
using MedCore.Core.Models;

namespace MedCore.App.Views;

public partial class PracticeView : UserControl
{
    private readonly IReadOnlyList<Question> _source;
    private List<Question> _queue = new();
    private int _index;
    private Question? _current;
    private readonly HashSet<int> _selected = new();
    private bool _answered;
    private Func<string, string> _display = value => value;
    private readonly Random _random = new();

    private readonly List<CheckBox> _checks = new();

    public PracticeView() : this(null, null) { }

    /// <summary>按教材与章节定向练习（从章节目录进入时使用）。</summary>
    public PracticeView(string? textbook, string? chapter) : this(textbook, chapter, null) { }

    /// <summary>考点汇总进入时按知识点名再筛一层（写入搜索框，与 QuestionFilter.Query 对齐）。</summary>
    public PracticeView(string? textbook, string? chapter, string? topic, IReadOnlyList<Question>? source = null, string? initialQuestionId = null)
    {
        _source = source ?? App.Bank;
        AvaloniaXamlLoader.Load(this);
        BuildFilters();
        if (!string.IsNullOrEmpty(textbook))
        {
            var tb = this.FindControl<ComboBox>("TextbookBox")!;
            var i = (tb.ItemsSource as IEnumerable<string>)?.ToList().IndexOf(textbook) ?? -1;
            if (i > 0) tb.SelectedIndex = i;
            RefreshChapters();
            if (!string.IsNullOrEmpty(chapter))
            {
                var cb = this.FindControl<ComboBox>("ChapterBox")!;
                var j = (cb.ItemsSource as IEnumerable<string>)?.ToList().IndexOf(chapter) ?? -1;
                if (j > 0) cb.SelectedIndex = j;
            }
        }
        if (!string.IsNullOrEmpty(topic))
            this.FindControl<TextBox>("SearchBox")!.Text = topic;
        ApplyFilter();
        if (initialQuestionId is not null)
        {
            int selected = _queue.FindIndex(q => q.Id == initialQuestionId);
            if (selected >= 0) Show(selected);
        }
    }

    private void BuildFilters()
    {
        var tb = this.FindControl<ComboBox>("TextbookBox")!;
        tb.ItemsSource = new[] { "全部教材" }.Concat(_source.Select(q => q.Textbook).Distinct().OrderBy(x => x)).ToList();
        tb.SelectedIndex = 0;
        var kb = this.FindControl<ComboBox>("KindBox")!;
        kb.ItemsSource = new[] { "全部题型" }.Concat(_source.Select(q => q.Kind).Distinct().OrderBy(x => x)).ToList();
        kb.SelectedIndex = 0;
    }

    private void RefreshChapters()
    {
        var tb = this.FindControl<ComboBox>("TextbookBox")!;
        var cb = this.FindControl<ComboBox>("ChapterBox")!;
        var book = tb.SelectedItem as string;
        var source = book is null or "全部教材" ? _source : _source.Where(q => q.Textbook == book);
        cb.ItemsSource = new[] { "全部章节" }.Concat(source.Select(q => q.Chapter).Distinct().OrderBy(x => x)).ToList();
        cb.SelectedIndex = 0;
    }

    private QuestionFilter CurrentFilter()
    {
        string? Pick(ComboBox box, string all)
        {
            var v = box.SelectedItem as string;
            return v is null || v == all ? null : v;
        }
        var minDiff = this.FindControl<ComboBox>("KindBox") is null ? (int?)null : null;
        return new QuestionFilter(
            Pick(this.FindControl<ComboBox>("TextbookBox")!, "全部教材"),
            Pick(this.FindControl<ComboBox>("ChapterBox")!, "全部章节"),
            Pick(this.FindControl<ComboBox>("KindBox")!, "全部题型"),
            minDiff,
            this.FindControl<TextBox>("SearchBox")!.Text);
    }

    private void ApplyFilter()
    {
        _queue = CurrentFilter().Apply(_source).OrderBy(_ => _random.Next()).ToList();
        this.FindControl<TextBlock>("CountText")!.Text = $"共 {_queue.Count} 题";
        Show(0);
    }

    private void OnFilterChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (sender is ComboBox b && b.Name == "TextbookBox") RefreshChapters();
        ApplyFilter();
    }

    private void OnSearchKeyUp(object? sender, Avalonia.Input.KeyEventArgs e) => ApplyFilter();

    private void OnResetFilter(object? sender, RoutedEventArgs e)
    {
        this.FindControl<ComboBox>("TextbookBox")!.SelectedIndex = 0;
        RefreshChapters();
        this.FindControl<ComboBox>("KindBox")!.SelectedIndex = 0;
        this.FindControl<TextBox>("SearchBox")!.Text = "";
        ApplyFilter();
    }

    private void Show(int index)
    {
        _current = null;
        _answered = false;
        _checks.Clear();
        _selected.Clear();
        this.FindControl<Border>("Result")!.IsVisible = false;
        this.FindControl<StackPanel>("Subjective")!.IsVisible = false;
        foreach (var name in new[] { "Evidence", "Fav", "Next", "Submit", "SelfRight", "SelfWrong" })
            this.FindControl<Button>(name)!.IsEnabled = _queue.Count > 0;
        var prompt = this.FindControl<TextBlock>("Prompt")!;
        if (_queue.Count == 0)
        {
            prompt.Text = "当前筛选条件下没有题目。";
            this.FindControl<StackPanel>("Options")!.Children.Clear();
            this.FindControl<TextBlock>("Meta")!.Text = "";
            return;
        }
        _index = index % _queue.Count;
        _current = _queue[_index];
        _selected.Clear();
        _answered = false;
        _checks.Clear();

        var level = App.Store.LevelFor(_current) ?? IntelliLevel.Estimate(_current);
        this.FindControl<TextBlock>("Meta")!.Text =
            $"{_current.Textbook} · {_current.Chapter} · {_current.Kind} · {IntelliLevel.Name(level)}   第 {_index + 1}/{_queue.Count} 题";
        _display = ReviewedQuizDisplay.For(_current, InterfaceLanguage.CurrentCode);
        prompt.Text = _display(_current.Prompt);
        this.FindControl<Border>("Result")!.IsVisible = false;

        var subjective = !_current.IsObjective;
        this.FindControl<StackPanel>("Subjective")!.IsVisible = subjective;
        this.FindControl<Button>("SelfRight")!.IsVisible = subjective;
        this.FindControl<Button>("SelfWrong")!.IsVisible = subjective;
        this.FindControl<Border>("Reference")!.IsVisible = false;
        this.FindControl<TextBox>("AnswerInput")!.Text = "";
        this.FindControl<Button>("Submit")!.IsVisible = !subjective;

        var options = this.FindControl<StackPanel>("Options")!;
        options.Children.Clear();
        options.IsVisible = !subjective;
        if (!subjective)
        {
            var multi = _current.Kind == "多选";
            for (var i = 0; i < _current.Options.Count; i++)
            {
                if (multi)
                {
                    var cb = new CheckBox { Content = $"{(char)('A' + i)}. {_display(_current.Options[i])}", Tag = i };
                    cb.IsCheckedChanged += (_, _) =>
                    {
                        if (cb.IsChecked == true) _selected.Add((int)cb.Tag!); else _selected.Remove((int)cb.Tag!);
                    };
                    _checks.Add(cb);
                    options.Children.Add(cb);
                }
                else
                {
                    var rb = new RadioButton { Content = $"{(char)('A' + i)}. {_display(_current.Options[i])}", Tag = i };
                    rb.IsCheckedChanged += (_, _) =>
                    {
                        if (rb.IsChecked == true) { _selected.Clear(); _selected.Add((int)rb.Tag!); }
                    };
                    options.Children.Add(rb);
                }
            }
        }

        var fav = this.FindControl<Button>("Fav")!;
        fav.Content = App.Store.Annotation(_current.Id).Favorite ? "已收藏" : "收藏";
    }

    private void OnSubmit(object? sender, RoutedEventArgs e)
    {
        if (_current is null || _answered) return;
        if (_selected.Count == 0)
        {
            this.FindControl<TextBlock>("Meta")!.Text += "   ← 请先选择答案";
            return;
        }
        _answered = true;
        var correct = _selected.SetEquals(_current.AnswerIndices);
        App.Store.RecordAttempt(_current.Id, _selected.Min(), correct);
        ShowResult(correct);
    }

    private void OnSelfRight(object? sender, RoutedEventArgs e) => SelfAssess(true);
    private void OnSelfWrong(object? sender, RoutedEventArgs e) => SelfAssess(false);

    private void SelfAssess(bool mastered)
    {
        if (_current is null || _answered) return;
        _answered = true;
        App.Store.RecordAttempt(_current.Id, -1, mastered);
        ShowResult(mastered);
    }

    private void ShowResult(bool correct)
    {
        var result = this.FindControl<Border>("Result")!;
        result.IsVisible = true;
        var verdict = this.FindControl<TextBlock>("Verdict")!;
        verdict.Text = correct ? "回答正确" : "回答错误";
        verdict.Foreground = correct ? Brushes.SeaGreen : Brushes.Firebrick;
        this.FindControl<TextBlock>("Explain")!.Text = _display(_current!.Explanation);
    }

    private void OnRevealAnswer(object? sender, RoutedEventArgs e)
    {
        var box = this.FindControl<Border>("Reference")!;
        box.IsVisible = true;
        this.FindControl<TextBlock>("ReferenceText")!.Text =
            _display(string.IsNullOrWhiteSpace(_current?.AnswerText) ? _current?.Explanation ?? "" : _current!.AnswerText!);
    }

    private void OnNext(object? sender, RoutedEventArgs e) => Show(_index + 1);

    private void OnEvidence(object? sender, RoutedEventArgs e)
    {
        if (_current is null) return;
        var list = App.Evidence.For(_current);
        var result = this.FindControl<Border>("Result")!;
        var verdict = this.FindControl<TextBlock>("Verdict")!;
        var explain = this.FindControl<TextBlock>("Explain")!;
        result.IsVisible = true;
        if (list.Count == 0)
        {
            verdict.Text = "教材依据：暂无";
            verdict.Foreground = Brushes.Gray;
            explain.Text = TextbookEvidenceIndex.HoldNote(_current) ?? "待核实（无教材定位）。";
            return;
        }
        verdict.Text = "教材依据";
        verdict.Foreground = Brushes.SteelBlue;
        explain.Text = string.Join("\n\n", list.Select(ev =>
            $"{ev.Display}\n标题：{ev.Heading}\n锚点原文：{ev.Anchor}"));
    }

    private void OnDetach(object? sender, RoutedEventArgs e)
    {
        if (TopLevel.GetTopLevel(this) is not Window owner) return;
        if (_current is not null) new DetachedQuestionWindow(_queue.ToArray(), _current.Id).Show(owner);
    }

    private void OnFavorite(object? sender, RoutedEventArgs e)
    {
        if (_current is null) return;
        var now = !App.Store.Annotation(_current.Id).Favorite;
        App.Store.SetFavorite(_current.Id, now);
        this.FindControl<Button>("Fav")!.Content = now ? "已收藏" : "收藏";
    }
}
