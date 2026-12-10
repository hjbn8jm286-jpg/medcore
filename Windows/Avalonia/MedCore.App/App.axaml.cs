using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using MedCore.App.Data;
using MedCore.Core.Data;

namespace MedCore.App;

public partial class App : Application
{
    internal static string UserDataDirectory { get; private set; } = "";
    public static BankStore Store { get; private set; } = null!;
    public static IReadOnlyList<Core.Models.Question> Bank { get; private set; } = Array.Empty<Core.Models.Question>();
    public static IReadOnlyList<BundledKnowledge> OfficialKnowledge { get; private set; } = Array.Empty<BundledKnowledge>();
    public static IReadOnlyList<OfficialPackage> OfficialPackages { get; private set; } = Array.Empty<OfficialPackage>();
    public static KnowledgeGraph Graph { get; private set; } = new();
    public static TextbookEvidenceIndex Evidence { get; private set; } = null!;
    public static AccountService Account { get; private set; } = null!;
    public static SettingsStore Settings { get; private set; } = null!;
    public static SyncService Sync { get; private set; } = null!;
    public static SyncConflictStore SyncConflicts { get; private set; } = null!;
    public static AiService Ai { get; private set; } = null!;
    public static PrivateFolderSync PrivateFolderSync { get; private set; } = null!;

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
        var dataDir = Environment.GetEnvironmentVariable("MEDCORE_DATA_DIR");
        if (string.IsNullOrWhiteSpace(dataDir))
            dataDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MedCore");
        UserDataDirectory = dataDir;
        Directory.CreateDirectory(dataDir);
        Account = new AccountService(dataDir);
        Settings = new SettingsStore(dataDir);
        Ai = new AiService(dataDir);
        OpenProfile();
        Account.SessionChanged += OnSessionChanged;
        if (Environment.GetEnvironmentVariable("MEDCORE_DISABLE_PROTOCOL_REGISTRATION") != "1")
            ProtocolRegistration.EnsureMedCoreScheme();
        ShortcutStore.Initialize(dataDir);
        ApprovedTextbookCatalog.Load(Path.Combine(AppContext.BaseDirectory, "Assets", "ApprovedTextbooks.json"));
        ApplyTheme(Settings.Current.Theme);
        Settings.Current.IconTheme = IconThemes.Normalize(Settings.Current.IconTheme);

        var officialDir = Path.Combine(AppContext.BaseDirectory, "Assets", "OfficialBank");
        var officialBank = OfficialBankLoader.Load(officialDir);
        PublicKnowledgeOrdinals.Load(officialDir);
        Bank = officialBank.Questions;
        TextbookCatalog.Load(Path.Combine(officialDir, "EditionContents.json"));
        OfficialKnowledge = PublicKnowledgePresentation.Ordered(
            officialBank.Knowledge,
            k => k.Id,
            k => k.Chapter,
            k => officialBank.Packages.FirstOrDefault(p => p.PackageId == k.PackageId)?.Title ?? "",
            k => officialBank.Packages.FirstOrDefault(p => p.PackageId == k.PackageId)?.CatalogEditionId);
        OfficialPackages = officialBank.Packages;
        Store.PopulateLevels(Bank);
        Graph.Build(Bank);
        Evidence = TextbookEvidenceIndex.Load(Path.Combine(officialDir, "verified-links.json"));

        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            desktop.MainWindow = new MainWindow();
            IconThemes.ApplyToWindows(Settings.Current.IconTheme);
            _ = TryCompleteAppleLoginFromArgsAsync();
        }

        base.OnFrameworkInitializationCompleted();
    }

    private static void OpenProfile()
    {
        var path = Account.ProfileDirectory(UserDataDirectory, Account.Session);
        var previous = Store;
        var next = new BankStore(path);
        try
        {
            next.PopulateLevels(Bank);
            var sync = new SyncService(path);
            var conflicts = new SyncConflictStore(path);
            var folder = new PrivateFolderSync(path);
            Store = next;
            Sync = sync;
            SyncConflicts = conflicts;
            PrivateFolderSync = folder;
        }
        catch { next.Dispose(); throw; }
        previous?.Dispose();
    }

    private static void OnSessionChanged()
    {
        var path = Account.ProfileDirectory(UserDataDirectory, Account.Session);
        if (string.Equals(Store.DataDirectory, path, StringComparison.OrdinalIgnoreCase)) return;
        OpenProfile();
        if (Current?.ApplicationLifetime is not IClassicDesktopStyleApplicationLifetime desktop) return;
        var old = desktop.Windows.ToArray();
        var main = new MainWindow();
        desktop.MainWindow = main;
        main.Show();
        main.ShowPage("account");
        foreach (var window in old) window.Close();
        if (Account.Session is not null && main.FindControl<ContentControl>("Host")?.Content is Views.AccountView accountView)
            _ = accountView.AutoRestoreAsync();
    }

    /// <summary>处理 <c>medcore://apple-login</c> 协议唤起。</summary>
    public static async Task TryCompleteAppleLoginFromArgsAsync()
    {
        foreach (var arg in Environment.GetCommandLineArgs().Skip(1))
        {
            if (!AppleSignInProvider.TryParseCallback(arg, out var uri) || uri is null) continue;
            try
            {
                var session = await Account.Apple.CompleteFromCallbackAsync(uri);
                Account.ApplySession(session);
            }
            catch
            {
                // 回调失败时保留本地登录态；用户可在账号页重试
            }
            break;
        }
    }

    /// <summary>关闭并重新打开私人库。恢复备份后必须调用，避免占用旧连接。</summary>
    public static void ReopenPrivateStore()
    {
        var dataDir = Store.DataDirectory;
        try { Store.Dispose(); } catch { /* already closed */ }
        Store = new BankStore(dataDir);
        Store.PopulateLevels(Bank);
    }

    /// <summary>
    /// 用备份文件替换私人库：先写安全备份、关闭连接、覆盖 private-v2.sqlite、清理 WAL、再开库。
    /// </summary>
    public static string ReplacePrivateStoreFromBackup(string backupSqlitePath, string safetySqlitePath)
    {
        Store.RestoreSnapshot(backupSqlitePath, safetySqlitePath, Bank);
        ReopenPrivateStore();
        return safetySqlitePath;
    }
}
