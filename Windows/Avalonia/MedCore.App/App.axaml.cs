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

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        var dataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MedCore");
        Store = new BankStore(dataDir);
        Account = new AccountService(dataDir);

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
