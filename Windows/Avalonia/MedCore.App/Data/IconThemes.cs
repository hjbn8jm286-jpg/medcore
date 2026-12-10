using System;
using System.Collections.Generic;
using System.IO;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media.Imaging;

namespace MedCore.App.Data;

public static class IconThemes
{
	public const string PreferenceKey = "appearance.icon";

	public static readonly string[] Themes = new string[12]
	{
		"Jade", "Ink", "Seal", "Indigo", "Ivory", "Silver", "Silk", "Frost", "Folio", "Meridian",
		"Academy", "Shanhai"
	};

	public static readonly IReadOnlyDictionary<string, string> Titles = new Dictionary<string, string>(StringComparer.Ordinal)
	{
		["Jade"] = "青玉",
		["Ink"] = "墨色",
		["Seal"] = "朱印",
		["Indigo"] = "靛蓝",
		["Ivory"] = "象牙",
		["Silver"] = "银辉",
		["Silk"] = "绢粉",
		["Frost"] = "霜白",
		["Folio"] = "书金",
		["Meridian"] = "经络",
		["Academy"] = "学府",
		["Shanhai"] = "山海"
	};

	public static string Normalize(string? theme)
	{
		if (string.IsNullOrWhiteSpace(theme) || !Themes.Contains(theme, StringComparer.Ordinal))
		{
			return "Jade";
		}
		return theme;
	}

	public static string TitleOf(string theme)
	{
		string t;
		return InterfaceLanguage.Text(Titles.TryGetValue(Normalize(theme), out t) ? t : Normalize(theme));
	}

	public static string? FilePath(string theme)
	{
		theme = Normalize(theme);
		string path = Path.Combine(AppContext.BaseDirectory, "Assets", "IconThemes", theme + ".png");
		if (!File.Exists(path))
		{
			return null;
		}
		return path;
	}

	public static Bitmap? LoadBitmap(string theme)
	{
		string path = FilePath(theme);
		if (path == null)
		{
			return null;
		}
		return new Bitmap(path);
	}

	public static WindowIcon? LoadWindowIcon(string theme)
	{
		string path = FilePath(theme);
		if (path == null)
		{
			return null;
		}
		using FileStream stream = File.OpenRead(path);
		return new WindowIcon(stream);
	}

	public static void ApplyToWindows(string theme)
	{
		WindowIcon icon = LoadWindowIcon(theme);
		if (icon == null || !(Application.Current?.ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop))
		{
			return;
		}
		foreach (Window window in desktop.Windows)
		{
			window.Icon = icon;
		}
	}
}
