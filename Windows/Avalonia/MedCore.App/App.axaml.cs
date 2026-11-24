using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App;

public partial class App : Application
{
    public static BankStore Store { get; private set; } = null!;
    public static IReadOnlyList<Core.Models.Question> Bank { get; private set; } = Array.Empty<Core.Models.Question>();
    public static KnowledgeGraph Graph { get; private set; } = new();
    public static TextbookEvidenceIndex Evidence { get; private set; } = null!;
    public static AccountService Account { get; private set; } = null!;
    public static SettingsStore Settings { get; private set; } = null!;
    public static SyncService Sync { get; private set; } = null!;
    public static AiService Ai { get; private set; } = null!;

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public static void ApplyTheme(AppTheme theme)
    {
        var app = Current as App;
        if (app is null) return;
        app.RequestedThemeVariant = theme switch
        {
            AppTheme.Light => Avalonia.Styling.ThemeVariant.Light,
            AppTheme.Dark => Avalonia.Styling.ThemeVariant.Dark,
            _ => Avalonia.Styling.ThemeVariant.Default
        };
    }

    public override void OnFrameworkInitializationCompleted()
    {
        var dataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MedCore");
        Store = new BankStore(dataDir);
        Account = new AccountService(dataDir);
        Settings = new SettingsStore(dataDir);
        Sync = new SyncService(dataDir);
        Ai = new AiService(dataDir);
        ApplyTheme(Settings.Current.Theme);

        var bankPath = Path.Combine(AppContext.BaseDirectory, "Assets", "bank.json");
        Bank = Store.LoadBundledBank(bankPath);
        Store.PopulateLevels(Bank);
        Graph.Build(Bank);
        Evidence = TextbookEvidenceIndex.Load(
            Path.Combine(AppContext.BaseDirectory, "Assets", "verified-links.json"));

        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
            desktop.MainWindow = new MainWindow();

        base.OnFrameworkInitializationCompleted();
    }
}
