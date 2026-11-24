using Avalonia.Controls;
using Avalonia.Markup.Xaml;
using MedCore.App.Views;

namespace MedCore.App;

public partial class MainWindow : Window
{
    public MainWindow()
    {
        AvaloniaXamlLoader.Load(this);
        var nav = this.FindControl<ListBox>("Nav")!;
        nav.SelectedIndex = 0;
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
            "settings" => new SettingsView(),
            _ => new PracticeView()
        };
    }
}
