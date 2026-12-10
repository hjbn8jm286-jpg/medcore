using System.Text.Json;
using System.Text.Json.Serialization;

namespace MedCore.Core.Data;

public enum AppTheme { System, Light, Dark }

public sealed class AppSettings
{
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public AppTheme Theme { get; set; } = AppTheme.System;
    public double EditorFontSize { get; set; } = 14;
    public double TextbookFontSize { get; set; } = 15;
    public int DefaultExamCount { get; set; } = 20;
    public bool ConfirmBeforeExit { get; set; } = false;
    public bool SmartMode { get; set; } = true;
    public bool RememberSearch { get; set; } = true;
    public bool ShowKnowledgeSeparators { get; set; }
    public bool DailyReminder { get; set; }
    public int ReminderMinutes { get; set; } = 20 * 60;
    public bool ChapterInstallReminder { get; set; }
    public bool ReceiveAnnouncements { get; set; }
    public string PersonalAiEndpoint { get; set; } = "";
    public string PersonalAiModel { get; set; } = "";
    public bool PersonalAiEnabled { get; set; }
    /// <summary>0=DeepSeek, 1=Gemini, 2=Qwen</summary>
    public int ReviewProvider { get; set; }
    public double? WindowX { get; set; }
    public double? WindowY { get; set; }
    public double? WindowWidth { get; set; }
    public double? WindowHeight { get; set; }
    public bool WindowMaximized { get; set; }
    public string ServerAddress { get; set; } = "https://api.getmedcore.com";
    public string UiLanguage { get; set; } = "zh-Hans";
    public string IconTheme { get; set; } = "Jade";
    public string UpdateManifestUrl { get; set; } = "";
    public string UpdatePublicKey { get; set; } = "";
    public string PublisherPublicKey { get; set; } = "";
}

/// <summary>本地设置持久化。与 macOS 版 MedCoreSettings 对应，存 JSON 于应用数据目录。</summary>
public sealed class SettingsStore
{
    private readonly string _path;
    public AppSettings Current { get; private set; } = new();

    public SettingsStore(string dataDirectory)
    {
        _path = Path.Combine(dataDirectory, "settings.json");
        Load();
    }

    private void Load()
    {
        if (!File.Exists(_path)) return;
        try
        {
            Current = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(_path)) ?? new AppSettings();
        }
        catch { Current = new AppSettings(); }
        Current.EditorFontSize = Math.Clamp(Current.EditorFontSize, 10, 32);
        Current.TextbookFontSize = Math.Clamp(Current.TextbookFontSize, 10, 32);
        Current.DefaultExamCount = Math.Clamp(Current.DefaultExamCount, 5, 200);
        Current.ReminderMinutes = Math.Clamp(Current.ReminderMinutes, 0, 23 * 60 + 59);
        Current.ReviewProvider = Math.Clamp(Current.ReviewProvider, 0, 2);
    }

    public void Save()
    {
        File.WriteAllText(_path, JsonSerializer.Serialize(Current, new JsonSerializerOptions { WriteIndented = true }));
    }
}
