using Avalonia.Controls;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using MedCore.Core.Models;

namespace MedCore.App.Views;

public partial class PracticeView : UserControl
{
    private IReadOnlyList<Question> _queue = Array.Empty<Question>();
    private int _index;
    private Question? _current;
    private int _selected = -1;
    private bool _answered;
    private readonly Random _random = new();

    public PracticeView()
    {
        AvaloniaXamlLoader.Load(this);
        _queue = App.Bank.OrderBy(_ => _random.Next()).ToList();
        Show(0);
    }

    private void Show(int index)
    {
        if (_queue.Count == 0)
        {
            this.FindControl<TextBlock>("Prompt")!.Text = "题库为空：请确认 Assets/bank.json 已随包发布。";
            return;
        }
        _index = index % _queue.Count;
        _current = _queue[_index];
        _selected = -1;
        _answered = false;

        var meta = this.FindControl<TextBlock>("Meta")!;
        meta.Text = $"{_current.Textbook} · {_current.Chapter} · {_current.Kind}   第 {_index + 1}/{_queue.Count} 题";
        this.FindControl<TextBlock>("Prompt")!.Text = _current.Prompt;
        this.FindControl<Border>("Result")!.IsVisible = false;

        var options = this.FindControl<StackPanel>("Options")!;
        options.Children.Clear();
        for (var i = 0; i < _current.Options.Count; i++)
        {
            var rb = new RadioButton { Content = $"{(char)('A' + i)}. {_current.Options[i]}", Tag = i };
            rb.IsCheckedChanged += (_, _) => { if (rb.IsChecked == true) _selected = (int)rb.Tag!; };
            options.Children.Add(rb);
        }

        var fav = this.FindControl<Button>("Fav")!;
        fav.Content = App.Store.Annotation(_current.Id).Favorite ? "已收藏" : "收藏";
    }

    private void OnSubmit(object? sender, Avalonia.Interactivity.RoutedEventArgs e)
    {
        if (_current is null || _answered) return;
        if (_selected < 0) { this.FindControl<TextBlock>("Meta")!.Text += "   ← 请先选择答案"; return; }

        _answered = true;
        var correct = _current.AnswerIndices.Contains(_selected);
        App.Store.RecordAttempt(_current.Id, _selected, correct);

        var result = this.FindControl<Border>("Result")!;
        result.IsVisible = true;
        this.FindControl<TextBlock>("Verdict")!.Text = correct ? "回答正确" : "回答错误";
        this.FindControl<TextBlock>("Verdict")!.Foreground = correct ? Brushes.SeaGreen : Brushes.Firebrick;
        this.FindControl<TextBlock>("Explain")!.Text = _current.Explanation;
    }

    private void OnNext(object? sender, Avalonia.Interactivity.RoutedEventArgs e) => Show(_index + 1);

    private void OnFavorite(object? sender, Avalonia.Interactivity.RoutedEventArgs e)
    {
        if (_current is null) return;
        var now = !App.Store.Annotation(_current.Id).Favorite;
        App.Store.SetFavorite(_current.Id, now);
        this.FindControl<Button>("Fav")!.Content = now ? "已收藏" : "收藏";
    }
}
