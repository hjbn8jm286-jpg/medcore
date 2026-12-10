using Avalonia.Controls;
using Avalonia;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.App.Data;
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

    private readonly List<ListBox> _navLists = new();
    private bool _syncingSelection;
    private readonly List<string> _history = new();
    private int _position = -1;


    public MainWindow()
    {
        Nav1 = new SimpleCommand(() => ShowPage("practice"));
        Nav2 = new SimpleCommand(() => ShowPage("mistakes"));
        Nav3 = new SimpleCommand(() => ShowPage("favorites"));
        Nav4 = new SimpleCommand(() => ShowPage("exam"));
        Nav5 = new SimpleCommand(() => ShowPage("knowledge"));
        NewWindow = new SimpleCommand(OpenDetached);
        Quit = new SimpleCommand(Close);

        InitializeComponent();
        DataContext = this;
        _navLists.Add(this.FindControl<ListBox>("NavStudy")!);
        _navLists.Add(this.FindControl<ListBox>("NavBooks")!);
        _navLists.Add(this.FindControl<ListBox>("NavWork")!);

        ApplyInterfaceLanguage();
        InterfaceLanguage.Changed += OnUiLanguageChanged;
        Closing += (_, _) =>
        {
            InterfaceLanguage.Changed -= OnUiLanguageChanged;
            SaveWindowBounds();
        };

        var initial = "practice";
        var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--page=", StringComparison.Ordinal));
        if (arg is not null) initial = arg["--page=".Length..];
        ShowPage(initial);
        RestoreWindowBounds();
        var icon = IconThemes.LoadWindowIcon(App.Settings.Current.IconTheme);
        if (icon is not null) Icon = icon;

        KeyDown += (_, e) =>
        {
            if (e.Key == Key.F5) { RefreshCurrent(); e.Handled = true; }
            if (e.Key == Key.W && e.KeyModifiers.HasFlag(KeyModifiers.Control)) { Close(); e.Handled = true; }
        };
    }

    private void OnUiLanguageChanged() => ApplyInterfaceLanguage();

    private void ApplyInterfaceLanguage()
    {
        InterfaceLanguage.Apply(this);
        var allBooks = this.FindControl<ListBoxItem>("AllTextbooksItem");
        if (allBooks is not null)
            allBooks.Content = InterfaceLanguage.Format("全部教材（%lld）", SubjectResourcePlan.BuiltIn.Count);
        if (this.FindControl<ContentControl>("Host")?.Content is Control page)
            InterfaceLanguage.Apply(page);
    }

    public void ShowPage(string tag)
    {
        if (string.IsNullOrEmpty(tag)) tag = "practice";
        if (_position < 0 || _history[_position] != tag)
        {
            _history.RemoveRange(_position + 1, _history.Count - _position - 1);
            _history.Add(tag);
            _position++;
        }
        Back.IsEnabled = _position > 0;
        Forward.IsEnabled = _position + 1 < _history.Count;
        _syncingSelection = true;
        try
        {
            foreach (var list in _navLists)
            {
                var match = IndexOfTag(list, tag);
                list.SelectedIndex = match;
            }
        }
        finally
        {
            _syncingSelection = false;
        }
        var host = this.FindControl<ContentControl>("Host")!;
        host.Content = CreatePage(tag);
    }

    private static int IndexOfTag(ListBox nav, string tag)
    {
        for (var i = 0; i < nav.ItemCount; i++)
            if (nav.Items[i] is ListBoxItem li && (li.Tag as string) == tag)
                return i;
        return -1;
    }

    private void OpenDetached()
    {
        var w = new DetachedQuestionWindow();
        w.Show(this);
    }

    private void RefreshCurrent()
    {
        var tag = CurrentTag() ?? "practice";
        ShowPage(tag);
    }

    private string? CurrentTag() => _position >= 0 ? _history[_position] : null;

    private void OnBack(object? sender, RoutedEventArgs e)
    {
        if (_position > 0) ShowPage(_history[--_position]);
    }

    private void OnForward(object? sender, RoutedEventArgs e)
    {
        if (_position + 1 < _history.Count) ShowPage(_history[++_position]);
    }

    private void OnRefresh(object? sender, RoutedEventArgs e) => RefreshCurrent();

    private void OnToolbarPage(object? sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string tag }) ShowPage(tag);
    }

    private void OnToggleSidebar(object? sender, RoutedEventArgs e)
    {
        Sidebar.IsVisible = !Sidebar.IsVisible;
        Shell.ColumnDefinitions[0].Width = new GridLength(Sidebar.IsVisible ? 220 : 0);
        SidebarToggle.Content = InterfaceLanguage.Text(Sidebar.IsVisible ? "隐藏边栏" : "显示边栏");
    }

    private void OnTranslationProgress(object? sender, RoutedEventArgs e)
    {
        var message = $"当前界面语言：{InterfaceLanguage.CurrentCode}\n已载入界面词条：{InterfaceLanguage.EntryCount}";
        var details = new Window { Title = InterfaceLanguage.Text("翻译进度"), Width = 340, Height = 180,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Content = new TextBlock {Text = message, Margin = new Thickness(20)} };
        _ = details.ShowDialog(this);
    }

    private sealed class SimpleCommand : ICommand
    {
        private readonly Action _action;
        public SimpleCommand(Action action) => _action = action;
        public event EventHandler? CanExecuteChanged;
        public bool CanExecute(object? parameter) => true;
        public void Execute(object? parameter) => _action();
    }

    private void RestoreWindowBounds()
    {
        var s = App.Settings.Current;
        if (s.WindowWidth is { } w && s.WindowHeight is { } h && w >= MinWidth && h >= MinHeight)
        {
            Width = w;
            Height = h;
        }
        if (s.WindowX is { } x && s.WindowY is { } y)
        {
            WindowStartupLocation = WindowStartupLocation.Manual;
            Position = new PixelPoint((int)Math.Round(x), (int)Math.Round(y));
        }
        if (s.WindowMaximized) WindowState = WindowState.Maximized;
    }

    private void SaveWindowBounds()
    {
        var s = App.Settings.Current;
        s.WindowMaximized = WindowState == WindowState.Maximized;
        if (WindowState == WindowState.Normal)
        {
            s.WindowWidth = Width;
            s.WindowHeight = Height;
            s.WindowX = Position.X;
            s.WindowY = Position.Y;
        }
        App.Settings.Save();
    }

    private void OnSettingsClicked(object? sender, RoutedEventArgs e) => ShowPage("settings");

    private void OnNavChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_syncingSelection) return;
        if (sender is not ListBox nav || nav.SelectedItem is not ListBoxItem item) return;
        var tag = item.Tag as string;
        if (string.IsNullOrEmpty(tag)) return;
        ShowPage(tag);
    }

    private static object CreatePage(string tag)
    {
        object page = tag switch
        {
            "mistakes" => new QuestionListView(QuestionListView.Mode.Mistakes),
            "favorites" => new QuestionListView(QuestionListView.Mode.Favorites),
            "library" or "installed" => new LibraryView(),
            "practice" or "catalog" => new CatalogHomeView(),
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
        if (page is Control control)
            InterfaceLanguage.Apply(control);
        return page;
    }
}
