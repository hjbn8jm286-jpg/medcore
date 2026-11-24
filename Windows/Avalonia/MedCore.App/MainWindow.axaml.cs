using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Markup.Xaml;
using MedCore.App.Views;
using System.Windows.Input;

namespace MedCore.App;

public partial class MainWindow : Window
{
    public ICommand Nav1 { get; }
    public ICommand Nav2 { get; }
    public ICommand Nav3 { get; }
    public ICommand Nav4 { get; }
    public ICommand Nav5 { get; }
    public ICommand NewWindow { get; }
    public ICommand Quit { get; }

    public MainWindow()
    {
        Nav1 = new SimpleCommand(() => Select(0));
        Nav2 = new SimpleCommand(() => Select(1));
        Nav3 = new SimpleCommand(() => Select(2));
        Nav4 = new SimpleCommand(() => Select(3));
        Nav5 = new SimpleCommand(() => Select(4));
        NewWindow = new SimpleCommand(OpenDetached);
        Quit = new SimpleCommand(Close);

        AvaloniaXamlLoader.Load(this);
        DataContext = this;
        this.FindControl<ListBox>("Nav")!.SelectedIndex = 0;

        // 额外快捷键：F5 刷新当前页，Ctrl+W 关闭本窗口
        KeyDown += (_, e) =>
        {
            if (e.Key == Key.F5) { RefreshCurrent(); e.Handled = true; }
            if (e.Key == Key.W && e.KeyModifiers.HasFlag(KeyModifiers.Control)) { Close(); e.Handled = true; }
        };
    }

    private void Select(int index)
    {
        var nav = this.FindControl<ListBox>("Nav")!;
        if (index >= 0 && index < nav.ItemCount) nav.SelectedIndex = index;
    }

    /// <summary>在独立窗口打开练习，与主窗口并存。</summary>
    private void OpenDetached()
    {
        var w = new DetachedQuestionWindow();
        w.Show(this);
    }

    private void RefreshCurrent()
    {
        var nav = this.FindControl<ListBox>("Nav")!;
        var idx = nav.SelectedIndex;
        nav.SelectedIndex = -1;
        nav.SelectedIndex = idx;
    }

    private sealed class SimpleCommand : ICommand
    {
        private readonly Action _action;
        public SimpleCommand(Action action) => _action = action;
        public event EventHandler? CanExecuteChanged;
        public bool CanExecute(object? parameter) => true;
        public void Execute(object? parameter) => _action();
    }

    private void OnNavChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (sender is not ListBox nav || nav.SelectedItem is not ListBoxItem item) return;
        var host = this.FindControl<ContentControl>("Host")!;
        host.Content = (item.Tag as string) switch
        {
            "mistakes" => new QuestionListView(QuestionListView.Mode.Mistakes),
            "favorites" => new QuestionListView(QuestionListView.Mode.Favorites),
            "library" => new LibraryView(),
            "textbook" => new TextbookView(),
            "private" => new PrivateBankView(),
            "exam" => new ExamView(),
            "knowledge" => new KnowledgeView(),
            "dedup" => new DedupView(),
            "stats" => new StatsView(),
            "io" => new ImportExportView(),
            "account" => new AccountView(),
            "ai" => new AiView(),
            "contribute" => new ContributionView(),
            "settings" => new SettingsView(),
            _ => new PracticeView()
        };
    }
}
