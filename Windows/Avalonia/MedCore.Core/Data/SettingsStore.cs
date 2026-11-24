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
    }

    public void Save()
    {
        File.WriteAllText(_path, JsonSerializer.Serialize(Current, new JsonSerializerOptions { WriteIndented = true }));
    }
}
