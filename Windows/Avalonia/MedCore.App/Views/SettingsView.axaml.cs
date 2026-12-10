using System.Diagnostics;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Text;
using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using MedCore.App.Data;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class SettingsView : UserControl
{
    private bool _loading;
    private AppUpdateService.Release? _availableRelease;

    public SettingsView()
    {
        AvaloniaXamlLoader.Load(this);
        this.FindControl<TextBlock>("VersionValue")!.Text = AppUpdateService.InstalledVersion;
        this.FindControl<TextBlock>("BuildValue")!.Text = AppUpdateService.InstalledBuild.ToString();
        _loading = true;
        var s = App.Settings.Current;
        SelectLanguage(s.UiLanguage);
        this.FindControl<ComboBox>("ThemeBox")!.SelectedIndex = (int)s.Theme;
        BuildIconThemePanel(IconThemes.Normalize(s.IconTheme));
        this.FindControl<TextBox>("UpdateManifestBox")!.Text = s.UpdateManifestUrl ?? "";
        this.FindControl<TextBox>("UpdateKeyBox")!.Text = s.UpdatePublicKey ?? "";
        this.FindControl<Slider>("EditorSize")!.Value = s.EditorFontSize;
        this.FindControl<Slider>("TextbookSize")!.Value = s.TextbookFontSize;
        this.FindControl<NumericUpDown>("ExamCount")!.Value = s.DefaultExamCount;
        this.FindControl<TextBlock>("EditorSizeLabel")!.Text = $"{s.EditorFontSize:0} px";
        this.FindControl<TextBlock>("TextbookSizeLabel")!.Text = $"{s.TextbookFontSize:0} px";
        this.FindControl<CheckBox>("SmartModeBox")!.IsChecked = s.SmartMode;
        this.FindControl<CheckBox>("RememberSearchBox")!.IsChecked = s.RememberSearch;
        this.FindControl<CheckBox>("SeparatorsBox")!.IsChecked = s.ShowKnowledgeSeparators;
        this.FindControl<TextBox>("ServerBox")!.Text = string.IsNullOrWhiteSpace(s.ServerAddress)
            ? AccountService.DefaultBaseUrl
            : s.ServerAddress;
        this.FindControl<TextBox>("PublisherKeyBox")!.Text = s.PublisherPublicKey ?? "";
        this.FindControl<TextBox>("PersonalEndpointBox")!.Text = s.PersonalAiEndpoint ?? "";
        this.FindControl<TextBox>("PersonalModelBox")!.Text = s.PersonalAiModel ?? "";
        this.FindControl<ComboBox>("ReviewProviderBox")!.SelectedIndex = Math.Clamp(s.ReviewProvider, 0, 2);
        this.FindControl<CheckBox>("DailyReminderBox")!.IsChecked = s.DailyReminder;
        this.FindControl<CheckBox>("ChapterInstallBox")!.IsChecked = s.ChapterInstallReminder;
        this.FindControl<CheckBox>("AnnouncementBox")!.IsChecked = s.ReceiveAnnouncements;
        this.FindControl<NumericUpDown>("ReminderHour")!.Value = s.ReminderMinutes / 60;
        this.FindControl<NumericUpDown>("ReminderMinute")!.Value = s.ReminderMinutes % 60;
        this.FindControl<StackPanel>("ReminderTimeRow")!.IsVisible = s.DailyReminder;
        this.FindControl<TextBlock>("DataPath")!.Text = App.Store.DataDirectory;
        this.FindControl<TextBlock>("ConnectionLabel")!.Text = NetworkInterface.GetIsNetworkAvailable() ? "已连接" : "离线";
        RefreshPrivateFolderLabel();
        UpdateSmartExtrasVisibility();
        RefreshReviewKeyNote();
        RefreshPersonalModelNote();
        _loading = false;
        var nav = this.FindControl<ListBox>("Nav")!;
        nav.SelectedIndex = 0;
        ShowPage("study");
        ApplyInterfaceLanguage();
        InterfaceLanguage.Changed += OnUiLanguageChanged;
        DetachedFromVisualTree += (_, _) => InterfaceLanguage.Changed -= OnUiLanguageChanged;
    }

    private void OnUiLanguageChanged() => ApplyInterfaceLanguage();

    private void ApplyInterfaceLanguage()
    {
        InterfaceLanguage.Apply(this);
        var theme = IconThemes.Normalize(App.Settings.Current.IconTheme);
        this.FindControl<TextBlock>("IconSelectionLabel")!.Text =
            InterfaceLanguage.Format("当前选择：%@ · %@", IconThemes.TitleOf(theme), theme);
        RefreshPersonalModelNote();
        RefreshReviewKeyNote();
        this.FindControl<TextBlock>("ConnectionLabel")!.Text = NetworkInterface.GetIsNetworkAvailable()
            ? "已连接"
            : InterfaceLanguage.Text("离线");
    }

    private async void OnShowShortcuts(object? sender, RoutedEventArgs e)
    {
        if (TopLevel.GetTopLevel(this) is Window owner)
            await new ShortcutSettingsWindow().ShowDialog(owner);
    }

    private void OnNavChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (this.FindControl<ListBox>("Nav")?.SelectedItem is not ListBoxItem item) return;
        ShowPage(item.Tag as string ?? "study");
    }

    private void ShowPage(string tag)
    {
        this.FindControl<StackPanel>("PageStudy")!.IsVisible = tag == "study";
        this.FindControl<StackPanel>("PageIntelligence")!.IsVisible = tag == "intelligence";
        this.FindControl<StackPanel>("PageAppearance")!.IsVisible = tag == "appearance";
        this.FindControl<StackPanel>("PageAccount")!.IsVisible = tag == "account";
        this.FindControl<StackPanel>("PagePermissions")!.IsVisible = tag == "permissions";
        this.FindControl<StackPanel>("PageAbout")!.IsVisible = tag == "about";
    }

    private void Persist()
    {
        if (_loading) return;
        App.Settings.Save();
    }

    private void UpdateSmartExtrasVisibility()
    {
        this.FindControl<StackPanel>("SmartExtras")!.IsVisible =
            this.FindControl<CheckBox>("SmartModeBox")!.IsChecked == true;
    }

    private void RefreshPersonalModelNote()
    {
        var s = App.Settings.Current;
        var note = this.FindControl<TextBlock>("PersonalModelNote")!;
        if (string.IsNullOrWhiteSpace(s.PersonalAiModel) || string.IsNullOrWhiteSpace(s.PersonalAiEndpoint))
            note.Text = "";
        else
        {
            var host = Uri.TryCreate(s.PersonalAiEndpoint, UriKind.Absolute, out var uri) ? uri.Host : s.PersonalAiEndpoint;
            note.Text = s.PersonalAiEnabled ? $"{s.PersonalAiModel} · {host}" : "已保存，未启用";
        }
    }

    private void RefreshReviewKeyNote()
    {
        var path = ReviewKeyPath(App.Settings.Current.ReviewProvider);
        this.FindControl<TextBlock>("ReviewKeyNote")!.Text = File.Exists(path)
            ? InterfaceLanguage.Text("已配置密钥")
            : InterfaceLanguage.Text("尚未配置密钥");
    }

    private static string ReviewKeyPath(int provider) =>
        Path.Combine(App.Store.DataDirectory, $"review-key-{provider}.txt");

    private void SelectLanguage(string code)
    {
        var box = this.FindControl<ComboBox>("LanguageBox")!;
        for (var i = 0; i < box.ItemCount; i++)
        {
            if (box.Items[i] is ComboBoxItem item && (item.Tag as string) == code)
            {
                box.SelectedIndex = i;
                return;
            }
        }
        box.SelectedIndex = 0;
    }

    private void OnLanguageChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        if (this.FindControl<ComboBox>("LanguageBox")!.SelectedItem is not ComboBoxItem item) return;
        App.Settings.Current.UiLanguage = InterfaceLanguage.Normalize(item.Tag as string);
        Persist();
        ApplyInterfaceLanguage();
        InterfaceLanguage.NotifyChanged();
    }

    private void OnThemeChanged(object? sender, SelectionChangedEventArgs e)
    {
        var idx = this.FindControl<ComboBox>("ThemeBox")!.SelectedIndex;
        if (idx < 0) return;
        App.Settings.Current.Theme = (AppTheme)idx;
        App.ApplyTheme(App.Settings.Current.Theme);
        Persist();
    }

    private void BuildIconThemePanel(string selected)
    {
        selected = IconThemes.Normalize(selected);
        App.Settings.Current.IconTheme = selected;
        var preview = this.FindControl<Image>("IconPreview")!;
        preview.Source = IconThemes.LoadBitmap(selected);
        this.FindControl<TextBlock>("IconSelectionLabel")!.Text =
            InterfaceLanguage.Format("当前选择：%@ · %@", IconThemes.TitleOf(selected), selected);
        var panel = this.FindControl<WrapPanel>("IconThemePanel")!;
        panel.Children.Clear();
        foreach (var theme in IconThemes.Themes)
        {
            var bmp = IconThemes.LoadBitmap(theme);
            if (bmp is null) continue;
            var card = new Border
            {
                Margin = new Avalonia.Thickness(4),
                Padding = new Avalonia.Thickness(8),
                CornerRadius = new Avalonia.CornerRadius(12),
                BorderThickness = new Avalonia.Thickness(theme == selected ? 2 : 0),
                BorderBrush = theme == selected ? Brushes.DodgerBlue : null,
                Background = theme == selected
                    ? new SolidColorBrush(Color.FromArgb(30, 30, 144, 255))
                    : new SolidColorBrush(Color.FromArgb(16, 128, 128, 128))
            };
            var stack = new StackPanel { Spacing = 5, HorizontalAlignment = HorizontalAlignment.Center };
            stack.Children.Add(new Image { Source = bmp, Width = 82, Height = 82 });
            stack.Children.Add(new TextBlock
            {
                Text = IconThemes.TitleOf(theme),
                HorizontalAlignment = HorizontalAlignment.Center
            });
            stack.Children.Add(new TextBlock
            {
                Text = theme,
                FontSize = 11,
                Foreground = Brushes.Gray,
                HorizontalAlignment = HorizontalAlignment.Center
            });
            stack.Children.Add(new TextBlock
            {
                Text = theme == selected ? "已选择" : "选择",
                FontSize = 11,
                HorizontalAlignment = HorizontalAlignment.Center
            });
            card.Child = stack;
            var captured = theme;
            card.PointerPressed += (_, _) => SelectIconTheme(captured);
            panel.Children.Add(card);
        }
    }

    private void SelectIconTheme(string theme)
    {
        theme = IconThemes.Normalize(theme);
        App.Settings.Current.IconTheme = theme;
        Persist();
        IconThemes.ApplyToWindows(theme);
        BuildIconThemePanel(theme);
        this.FindControl<TextBlock>("IconDesktopNote")!.Text =
            InterfaceLanguage.Text("桌面：本次尚未检查。可点下方按钮应用并验证。");
    }

    private void OnUpdateShortcutIcon(object? sender, RoutedEventArgs e)
    {
        var note = this.FindControl<TextBlock>("IconDesktopNote")!;
        var theme = IconThemes.Normalize(App.Settings.Current.IconTheme);
        IconThemes.ApplyToWindows(theme);
        DesktopShortcutIcon.TryApply(theme, out var detailKey);
        note.Text = InterfaceLanguage.Text(detailKey);
    }

    private void OnEditorSizeChanged(object? sender, Avalonia.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        App.Settings.Current.EditorFontSize = Math.Round(e.NewValue);
        var label = this.FindControl<TextBlock>("EditorSizeLabel");
        if (label is not null) label.Text = $"{App.Settings.Current.EditorFontSize:0} px";
        Persist();
    }

    private void OnTextbookSizeChanged(object? sender, Avalonia.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        App.Settings.Current.TextbookFontSize = Math.Round(e.NewValue);
        var label = this.FindControl<TextBlock>("TextbookSizeLabel");
        if (label is not null) label.Text = $"{App.Settings.Current.TextbookFontSize:0} px";
        Persist();
    }

    private void OnExamCountChanged(object? sender, NumericUpDownValueChangedEventArgs e)
    {
        if (e.NewValue is { } v) App.Settings.Current.DefaultExamCount = (int)v;
        Persist();
    }

    private void OnSmartModeChanged(object? sender, RoutedEventArgs e)
    {
        App.Settings.Current.SmartMode = this.FindControl<CheckBox>("SmartModeBox")!.IsChecked == true;
        UpdateSmartExtrasVisibility();
        Persist();
    }

    private void OnRememberSearchChanged(object? sender, RoutedEventArgs e)
    {
        App.Settings.Current.RememberSearch = this.FindControl<CheckBox>("RememberSearchBox")!.IsChecked == true;
        Persist();
    }

    private void OnSeparatorsChanged(object? sender, RoutedEventArgs e)
    {
        App.Settings.Current.ShowKnowledgeSeparators = this.FindControl<CheckBox>("SeparatorsBox")!.IsChecked == true;
        Persist();
    }

    private void OnOpenAccount(object? sender, RoutedEventArgs e) =>
        (VisualRoot as MainWindow)?.ShowPage("account");

    private async void OnTestTextbookApi(object? sender, RoutedEventArgs e)
    {
        var feedback = this.FindControl<TextBlock>("ServerFeedback")!;
        var button = this.FindControl<Button>("TestApiButton")!;
        var address = this.FindControl<TextBox>("ServerBox")!.Text?.Trim() ?? "";
        if (string.IsNullOrEmpty(address) ||
            !Uri.TryCreate(address, UriKind.Absolute, out var baseUri) ||
            baseUri.Scheme != Uri.UriSchemeHttps)
        {
            feedback.Text = "请输入有效的 HTTPS 地址";
            return;
        }

        button.Content = "正在测试…";
        button.IsEnabled = false;
        feedback.Text = "";
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(12) };
            var url = new Uri(baseUri, "v1/textbooks/anatomy/catalog");
            using var resp = await http.GetAsync(url);
            var body = await resp.Content.ReadAsStringAsync();
            if (!resp.IsSuccessStatusCode)
            {
                feedback.Text = $"HTTP {(int)resp.StatusCode}";
                return;
            }
            using var doc = JsonDocument.Parse(body);
            var root = doc.RootElement;
            var title = root.TryGetProperty("title", out var t) ? t.GetString() : null;
            if (title != "人体解剖学")
            {
                feedback.Text = "身份不一致";
                return;
            }
            var chapters = root.TryGetProperty("chapters", out var c) && c.ValueKind == JsonValueKind.Array
                ? c.GetArrayLength() : 0;
            feedback.Text = InterfaceLanguage.Format("教材 API 连接成功 · %@ 个章节包", chapters);
        }
        catch (Exception ex)
        {
            feedback.Text = ex.Message;
        }
        finally
        {
            button.Content = InterfaceLanguage.Text("测试教材 API");
            button.IsEnabled = true;
        }
    }

    private void OnSaveAddress(object? sender, RoutedEventArgs e)
    {
        var feedback = this.FindControl<TextBlock>("ServerFeedback")!;
        var value = this.FindControl<TextBox>("ServerBox")!.Text?.Trim() ?? "";
        if (!string.IsNullOrEmpty(value))
        {
            if (!Uri.TryCreate(value, UriKind.Absolute, out var url) ||
                url.Scheme != Uri.UriSchemeHttps ||
                !string.IsNullOrEmpty(url.UserInfo) ||
                !string.IsNullOrEmpty(url.Query))
            {
                feedback.Text = "请输入 HTTPS 地址，地址中不可包含账号、密码或查询参数。";
                return;
            }
        }
        App.Settings.Current.ServerAddress = value;
        App.Settings.Current.PublisherPublicKey = this.FindControl<TextBox>("PublisherKeyBox")!.Text?.Trim() ?? "";
        App.Settings.Save();
        feedback.Text = string.IsNullOrEmpty(value) ? "地址已移除" : "地址已保存";
    }

    private void OnDailyReminderChanged(object? sender, RoutedEventArgs e)
    {
        var on = this.FindControl<CheckBox>("DailyReminderBox")!.IsChecked == true;
        App.Settings.Current.DailyReminder = on;
        this.FindControl<StackPanel>("ReminderTimeRow")!.IsVisible = on;
        Persist();
        this.FindControl<TextBlock>("NotificationNote")!.Text =
            on ? "请在 MedCore 应用中设置通知。" : "";
    }

    private void OnReminderTimeChanged(object? sender, NumericUpDownValueChangedEventArgs e)
    {
        if (_loading) return;
        var hour = (int)(this.FindControl<NumericUpDown>("ReminderHour")!.Value ?? 20);
        var minute = (int)(this.FindControl<NumericUpDown>("ReminderMinute")!.Value ?? 0);
        App.Settings.Current.ReminderMinutes = hour * 60 + minute;
        Persist();
    }

    private void OnChapterInstallChanged(object? sender, RoutedEventArgs e)
    {
        App.Settings.Current.ChapterInstallReminder = this.FindControl<CheckBox>("ChapterInstallBox")!.IsChecked == true;
        Persist();
    }

    private void OnAnnouncementChanged(object? sender, RoutedEventArgs e)
    {
        App.Settings.Current.ReceiveAnnouncements = this.FindControl<CheckBox>("AnnouncementBox")!.IsChecked == true;
        Persist();
    }

    private void OnTestNotification(object? sender, RoutedEventArgs e)
    {
        this.FindControl<TextBlock>("NotificationNote")!.Text = "请在 MedCore 应用中设置通知。";
    }

    private void OnOpenNotifications(object? sender, RoutedEventArgs e)
    {
        try
        {
            Process.Start(new ProcessStartInfo("ms-settings:notifications") { UseShellExecute = true });
            this.FindControl<TextBlock>("NotificationNote")!.Text = "请在系统设置的通知中允许 MedCore 发送通知。";
        }
        catch
        {
            this.FindControl<TextBlock>("NotificationNote")!.Text = "请在 MedCore 应用中设置通知。";
        }
    }

    private async void OnRequestPermissions(object? sender, RoutedEventArgs e)
    {
        var result = this.FindControl<TextBlock>("PermissionResult")!;
        result.Text = "…";
        try
        {
            result.Text = await SystemPermissions.RequestAndSummarizeAsync();
        }
        catch
        {
            result.Text = "相机 ×    麦克风 ×    语音识别 ×";
        }
        this.FindControl<TextBlock>("NotificationNote")!.Text =
            InterfaceLanguage.Text("请在 MedCore 应用中设置通知。");
        if (!InterfaceLanguage.HasKey("请在 MedCore 应用中设置通知。"))
            this.FindControl<TextBlock>("NotificationNote")!.Text = "请在 MedCore 应用中设置通知。";
    }

    private void RefreshPrivateFolderLabel()
    {
        var folder = App.PrivateFolderSync.FolderPath;
        this.FindControl<TextBlock>("PrivateFolderLabel")!.Text = string.IsNullOrEmpty(folder)
            ? InterfaceLanguage.Text("尚未选择同步文件夹。")
            : folder;
        if (string.IsNullOrEmpty(folder) && !InterfaceLanguage.HasKey("尚未选择同步文件夹。"))
            this.FindControl<TextBlock>("PrivateFolderLabel")!.Text = "";
        this.FindControl<TextBlock>("PrivateFolderStatus")!.Text = App.PrivateFolderSync.Status;
    }

    private async void OnChoosePrivateFolder(object? sender, RoutedEventArgs e)
    {
        var top = TopLevel.GetTopLevel(this);
        if (top is null) return;
        var folders = await top.StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
        {
            Title = InterfaceLanguage.Text("选择 iCloud Drive 同步文件夹…"),
            AllowMultiple = false
        });
        if (folders.Count == 0) return;
        var path = folders[0].TryGetLocalPath();
        if (string.IsNullOrEmpty(path)) return;
        App.PrivateFolderSync.SetFolder(path);
        var status = App.PrivateFolderSync.Synchronize(App.Store.Private);
        RefreshPrivateFolderLabel();
        this.FindControl<TextBlock>("PrivateFolderStatus")!.Text = status;
    }

    private void OnOpenPrivacy(object? sender, RoutedEventArgs e)
    {
        try
        {
            Process.Start(new ProcessStartInfo("ms-settings:privacy") { UseShellExecute = true });
        }
        catch
        {
            this.FindControl<TextBlock>("PermissionResult")!.Text = "请在系统隐私与安全性设置中允许 MedCore。";
        }
    }

    private async void OnCheckUpdate(object? sender, RoutedEventArgs e)
    {
        var note = this.FindControl<TextBlock>("UpdateNote")!;
        var download = this.FindControl<Button>("DownloadUpdateButton")!;
        var check = this.FindControl<Button>("CheckUpdateButton")!;
        _availableRelease = null;
        download.IsVisible = false;
        note.Text = "正在检查…";
        check.IsEnabled = false;
        try
        {
            var s = App.Settings.Current;
            var result = await AppUpdateService.CheckAsync(s.UpdateManifestUrl, s.UpdatePublicKey);
            switch (result)
            {
                case AppUpdateService.Outcome.NoPublicRelease:
                    note.Text = "暂无公开更新包";
                    break;
                case AppUpdateService.Outcome.UpToDate:
                    note.Text = "当前版本已是最新";
                    break;
                case AppUpdateService.Outcome.Available avail:
                    _availableRelease = avail.Release;
                    note.Text = avail.Release.Version;
                    download.Content = "下载新版 · " + avail.Release.Version;
                    download.IsVisible = true;
                    break;
                case AppUpdateService.Outcome.UnsupportedSystem unsupported:
                    note.Text = "新版需要 Windows " + unsupported.Minimum + " 或更高版本";
                    break;
                default:
                    note.Text = "暂时无法检查更新，请稍后重试";
                    break;
            }
        }
        finally
        {
            check.IsEnabled = true;
        }
    }

    private void OnDownloadUpdate(object? sender, RoutedEventArgs e)
    {
        if (_availableRelease is null) return;
        var url = AppUpdateService.DownloadUrl(_availableRelease);
        try
        {
            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
        }
        catch
        {
            this.FindControl<TextBlock>("UpdateNote")!.Text = "无法打开下载链接";
        }
    }

    private void OnSaveUpdateSettings(object? sender, RoutedEventArgs e)
    {
        App.Settings.Current.UpdateManifestUrl =
            this.FindControl<TextBox>("UpdateManifestBox")!.Text?.Trim() ?? "";
        App.Settings.Current.UpdatePublicKey =
            this.FindControl<TextBox>("UpdateKeyBox")!.Text?.Trim() ?? "";
        Persist();
        this.FindControl<TextBlock>("UpdateNote")!.Text = "已保存更新设置";
    }

    private async void OnExportDiagnostics(object? sender, RoutedEventArgs e)
    {
        var note = this.FindControl<TextBlock>("DiagnosticsNote")!;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var file = await top.StorageProvider.SaveFilePickerAsync(new Avalonia.Platform.Storage.FilePickerSaveOptions
        {
            Title = "导出诊断报告…",
            SuggestedFileName = "MedCore-诊断报告-1.0.3.json",
            DefaultExtension = "json",
            FileTypeChoices = new[]
            {
                new Avalonia.Platform.Storage.FilePickerFileType("JSON") { Patterns = new[] { "*.json" } }
            }
        });
        if (file is null) return;
        try
        {
            var report = new
            {
                appVersion = AppUpdateService.InstalledVersion,
                build = AppUpdateService.InstalledBuild.ToString(),
                platform = Environment.OSVersion.VersionString,
                locale = "zh-Hans",
                questionTotal = App.Bank.Count,
                knowledgeTotal = App.OfficialKnowledge.Count,
                packageTotal = App.OfficialPackages.Count,
                dataDirectory = App.Store.DataDirectory
            };
            var json = JsonSerializer.Serialize(report, new JsonSerializerOptions { WriteIndented = true });
            var path = file.TryGetLocalPath();
            if (!string.IsNullOrEmpty(path))
                await File.WriteAllTextAsync(path, json, Encoding.UTF8);
            else
            {
                await using var stream = await file.OpenWriteAsync();
                var bytes = Encoding.UTF8.GetBytes(json);
                await stream.WriteAsync(bytes);
            }
            note.Text = "已导出：" + (file.Name ?? "MedCore-诊断报告-1.0.3.json");
        }
        catch
        {
            note.Text = "导出失败，请稍后重试。";
        }
    }

    private void OnReviewProviderChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        var idx = this.FindControl<ComboBox>("ReviewProviderBox")!.SelectedIndex;
        if (idx < 0) return;
        App.Settings.Current.ReviewProvider = idx;
        Persist();
        RefreshReviewKeyNote();
    }

    private void OnSaveReviewKey(object? sender, RoutedEventArgs e)
    {
        var key = this.FindControl<TextBox>("ReviewKeyBox")!.Text?.Trim() ?? "";
        if (string.IsNullOrEmpty(key) && App.Settings.Current.ReviewProvider == 0)
        {
            this.FindControl<TextBlock>("ReviewKeyNote")!.Text = "请填写个人 API Key。";
            return;
        }
        if (!string.IsNullOrEmpty(key))
            File.WriteAllText(ReviewKeyPath(App.Settings.Current.ReviewProvider), key);
        this.FindControl<TextBox>("ReviewKeyBox")!.Text = "";
        this.FindControl<TextBlock>("ReviewKeyNote")!.Text = "配置已保存";
    }

    private void OnClearReviewKey(object? sender, RoutedEventArgs e)
    {
        var path = ReviewKeyPath(App.Settings.Current.ReviewProvider);
        if (File.Exists(path)) File.Delete(path);
        this.FindControl<TextBox>("ReviewKeyBox")!.Text = "";
        this.FindControl<TextBlock>("ReviewKeyNote")!.Text = "已删除";
    }

    private async void OnQueryPersonalModels(object? sender, RoutedEventArgs e)
    {
        var note = this.FindControl<TextBlock>("PersonalModelNote")!;
        if (!App.Settings.Current.SmartMode)
        {
            note.Text = "请先开启全智能模式。";
            return;
        }
        var address = this.FindControl<TextBox>("PersonalEndpointBox")!.Text?.Trim() ?? "";
        var key = this.FindControl<TextBox>("PersonalKeyBox")!.Text?.Trim() ?? "";
        if (string.IsNullOrEmpty(key) && !string.IsNullOrEmpty(App.Ai.ApiKey))
            key = App.Ai.ApiKey!;
        if (string.IsNullOrEmpty(key))
        {
            note.Text = "请填写个人 API Key。";
            return;
        }
        if (!Uri.TryCreate(address, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps)
        {
            note.Text = "接口地址无效。";
            return;
        }
        note.Text = "正在查询…";
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(12) };
            using var req = new HttpRequestMessage(HttpMethod.Get, Combine(uri, "models"));
            req.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", key);
            using var resp = await http.SendAsync(req);
            if (!resp.IsSuccessStatusCode)
            {
                note.Text = $"模型列表请求返回 HTTP {(int)resp.StatusCode}。请检查地址与密钥，或手动填写模型 ID。";
                return;
            }
            var body = await resp.Content.ReadAsStringAsync();
            using var doc = JsonDocument.Parse(body);
            var count = 0;
            if (doc.RootElement.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Array)
                count = data.GetArrayLength();
            note.Text = count == 0
                ? "服务商未返回模型，可手动填写模型 ID。"
                : $"已返回 {count} 个模型，可手动选择模型 ID。";
        }
        catch (Exception ex)
        {
            note.Text = ex.Message;
        }
    }

    private void OnSavePersonalModel(object? sender, RoutedEventArgs e)
    {
        var note = this.FindControl<TextBlock>("PersonalModelNote")!;
        var address = this.FindControl<TextBox>("PersonalEndpointBox")!.Text?.Trim() ?? "";
        var model = this.FindControl<TextBox>("PersonalModelBox")!.Text?.Trim() ?? "";
        var key = this.FindControl<TextBox>("PersonalKeyBox")!.Text?.Trim() ?? "";
        if (!Uri.TryCreate(address, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps)
        {
            note.Text = "接口地址无效。";
            return;
        }
        if (string.IsNullOrEmpty(model))
        {
            note.Text = "请填写 HTTPS 接口地址和模型 ID，密钥单独填写。";
            return;
        }
        if (!string.IsNullOrEmpty(key))
            App.Ai.SaveKey(key);
        else if (!App.Ai.Ready)
        {
            note.Text = "请填写个人 API Key。";
            return;
        }
        App.Settings.Current.PersonalAiEndpoint = uri.AbsoluteUri;
        App.Settings.Current.PersonalAiModel = model;
        App.Settings.Current.PersonalAiEnabled = true;
        App.Settings.Current.SmartMode = true;
        this.FindControl<CheckBox>("SmartModeBox")!.IsChecked = true;
        this.FindControl<TextBox>("PersonalKeyBox")!.Text = "";
        App.Settings.Save();
        note.Text = "模型配置已保存";
        RefreshPersonalModelNote();
    }

    private void OnClearPersonalModel(object? sender, RoutedEventArgs e)
    {
        App.Settings.Current.PersonalAiEndpoint = "";
        App.Settings.Current.PersonalAiModel = "";
        App.Settings.Current.PersonalAiEnabled = false;
        App.Settings.Save();
        this.FindControl<TextBox>("PersonalEndpointBox")!.Text = "";
        this.FindControl<TextBox>("PersonalModelBox")!.Text = "";
        this.FindControl<TextBox>("PersonalKeyBox")!.Text = "";
        this.FindControl<TextBlock>("PersonalModelNote")!.Text = "已删除";
    }

    private static Uri Combine(Uri baseUri, string relative)
    {
        var text = baseUri.AbsoluteUri.TrimEnd('/') + "/" + relative.TrimStart('/');
        return new Uri(text);
    }
}
