using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Json;
using Avalonia.Input;

namespace MedCore.App.Data;

public sealed class ShortcutStore
{
	private readonly string _path;

	public static ShortcutStore Current { get; private set; } = new ShortcutStore();

	public Dictionary<string, ShortcutChord> Overrides { get; private set; } = new Dictionary<string, ShortcutChord>(StringComparer.Ordinal);

	public event Action? Changed;

	public ShortcutStore(string? dataDirectory = null)
	{
		string dir = dataDirectory ?? Environment.GetEnvironmentVariable("MEDCORE_DATA_DIR") ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MedCore");
		_path = Path.Combine(dir, "shortcuts.v1.json");
		Load();
	}

	public static void Initialize(string dataDirectory)
	{
		Current = new ShortcutStore(dataDirectory);
	}

	private void Load()
	{
		Overrides = new Dictionary<string, ShortcutChord>(StringComparer.Ordinal);
		if (!File.Exists(_path))
		{
			return;
		}
		try
		{
			using JsonDocument doc = JsonDocument.Parse(File.ReadAllText(_path));
			foreach (JsonProperty prop in doc.RootElement.EnumerateObject())
			{
				string? value = prop.Value.GetProperty("key").GetString() ?? "";
				int flags = prop.Value.GetProperty("modifiers").GetInt32();
				if (Enum.TryParse<Key>(value, ignoreCase: true, out var key))
				{
					Overrides[prop.Name] = new ShortcutChord(key, (KeyModifiers)flags);
				}
			}
		}
		catch
		{
			Overrides = new Dictionary<string, ShortcutChord>(StringComparer.Ordinal);
		}
	}

	public void Save()
	{
		Dictionary<string, object> map = new Dictionary<string, object>(StringComparer.Ordinal);
		foreach (var (id, chord) in Overrides)
		{
			map[id] = new
			{
				key = chord.Key.ToString(),
				modifiers = (int)chord.Modifiers
			};
		}
		File.WriteAllText(_path, JsonSerializer.Serialize(map, new JsonSerializerOptions
		{
			WriteIndented = true
		}));
		Changed?.Invoke();
	}

	public void Set(string id, ShortcutChord chord)
	{
		Overrides[id] = chord;
		Save();
	}

	public void ResetAll()
	{
		Overrides.Clear();
		if (File.Exists(_path))
		{
			File.Delete(_path);
		}
		Changed?.Invoke();
	}

	public string? ConflictWith(string id, ShortcutChord chord)
	{
		foreach (var (otherId, def) in ShortcutCatalog.Defaults)
		{
			if (!(otherId == id) && (Overrides.TryGetValue(otherId, out ShortcutChord custom) ? custom : def).Matches(chord.Key, chord.Modifiers))
			{
				return otherId;
			}
		}
		return null;
	}
}
