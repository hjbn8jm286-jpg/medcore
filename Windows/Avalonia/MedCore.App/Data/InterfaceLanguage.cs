using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using Avalonia;
using Avalonia.Controls;
using Avalonia.VisualTree;

namespace MedCore.App.Data;

public static class InterfaceLanguage
{
	public static readonly string[] Codes = new string[11]
	{
		"zh-Hans", "zh-Hant", "en", "fr", "ar", "ru", "es", "pt", "ja", "ko",
		"de"
	};

	private static readonly Dictionary<string, string> AliasKeys = new Dictionary<string, string>(StringComparer.Ordinal)
	{
		["任务栏：运行时显示所选主题；退出后安装包仍显示默认图标。此处不会修改已签名安装目录。"] = "Dock：运行时显示所选主题；退出后原应用仍显示安装包图标。此处不会修改签名包或安装扩展。",
		["教材正文字号"] = "字号"
	};

	private static readonly AttachedProperty<string?> SourceProperty = AvaloniaProperty.RegisterAttached<Control, string>("UiSource", typeof(InterfaceLanguage));

	private static Dictionary<string, Dictionary<string, string>>? _entries;

	private static int _entryCount;

	public static int EntryCount
	{
		get
		{
			EnsureLoaded();
			return _entryCount;
		}
	}

	public static string CurrentCode => Normalize(App.Settings?.Current.UiLanguage);

	public static event Action? Changed;

	public static string Normalize(string? code)
	{
		if (string.IsNullOrWhiteSpace(code))
		{
			return "zh-Hans";
		}
		if (!Codes.Contains(code, StringComparer.Ordinal))
		{
			return "zh-Hans";
		}
		return code;
	}

	public static void EnsureLoaded()
	{
		if (_entries != null)
		{
			return;
		}
		string path = Path.Combine(AppContext.BaseDirectory, "Assets", "interface-localizations.json");
		if (!File.Exists(path))
		{
			_entries = new Dictionary<string, Dictionary<string, string>>(StringComparer.Ordinal);
			_entryCount = 0;
			return;
		}
		using FileStream stream = File.OpenRead(path);
		_entries = new Dictionary<string, Dictionary<string, string>>(JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, string>>>(stream) ?? new Dictionary<string, Dictionary<string, string>>(), StringComparer.Ordinal);
		_entryCount = _entries.Count;
	}

	public static bool HasKey(string key)
	{
		EnsureLoaded();
		if (string.IsNullOrEmpty(key))
		{
			return false;
		}
		if (_entries.ContainsKey(key))
		{
			return true;
		}
		if (AliasKeys.TryGetValue(key, out string alias))
		{
			return _entries.ContainsKey(alias);
		}
		return false;
	}

	public static string Text(string key, string? language = null)
	{
		if (string.IsNullOrEmpty(key))
		{
			return key;
		}
		language = Normalize(language ?? App.Settings?.Current.UiLanguage);
		if (language == "zh-Hans")
		{
			return key;
		}
		EnsureLoaded();
		string lookup = (AliasKeys.TryGetValue(key, out string alias) ? alias : key);
		if (_entries.TryGetValue(lookup, out Dictionary<string, string> map) && map.TryGetValue(language, out var translated) && !string.IsNullOrEmpty(translated))
		{
			return translated;
		}
		return key;
	}

	public static string Format(string key, params object[] arguments)
	{
		string template = Text(key);
		if (arguments.Length == 0)
		{
			return template;
		}
		string converted = ConvertPlaceholders(template);
		try
		{
			return string.Format(CultureInfo.InvariantCulture, converted, arguments);
		}
		catch (FormatException)
		{
			return template;
		}
	}

	public static void NotifyChanged()
	{
		Changed?.Invoke();
	}

	public static void Apply(Visual? root)
	{
		if (root == null)
		{
			return;
		}
		EnsureLoaded();
		foreach (Control item in root.GetVisualDescendants().OfType<Control>().Prepend(root as Control)
			.OfType<Control>())
		{
			ApplyControl(item);
		}
	}

	private static void ApplyControl(Control control)
	{
		TextBlock textBlock = control as TextBlock;
		if (textBlock == null)
		{
			Button button = control as Button;
			if (button == null)
			{
				ListBoxItem listBoxItem = control as ListBoxItem;
				if (listBoxItem == null)
				{
					TextBox textBox = control as TextBox;
					if (textBox != null && !string.IsNullOrEmpty(textBox.Watermark))
					{
						TranslateString(control, textBox.Watermark, (string v) =>
						{
							textBox.Watermark = v;
						}, watermark: true);
					}
				}
				else if (!(listBoxItem.Content is string))
				{
					ComboBoxItem comboBoxItem = control as ComboBoxItem;
					if (comboBoxItem != null && comboBoxItem.Content is string s && !(comboBoxItem.Tag is string) && HasKey(s))
					{
						TranslateString(control, s, (string v) =>
						{
							comboBoxItem.Content = v;
						});
					}
				}
				else
				{
					TranslateString(control, listBoxItem.Content as string, (string v) =>
					{
						listBoxItem.Content = v;
					});
				}
			}
			else if (!(button.Content is string))
			{
				CheckBox checkBox = control as CheckBox;
				if (checkBox != null && checkBox.Content is string)
				{
					TranslateString(control, checkBox.Content as string, (string v) =>
					{
						checkBox.Content = v;
					});
				}
			}
			else
			{
				TranslateString(control, button.Content as string, (string v) =>
				{
					button.Content = v;
				});
			}
			return;
		}
		bool flag;
		switch (textBlock.Name)
		{
		case "BuildValue":
		case "ScopeLabel":
		case "UpdateNote":
		case "EditorSizeLabel":
		case "ConnectionLabel":
		case "DiagnosticsNote":
		case "PersonalModelNote":
		case "TextbookSizeLabel":
		case "NotificationNote":
		case "PermissionResult":
		case "VersionValue":
		case "DataPath":
		case "ReviewKeyNote":
		case "ServerFeedback":
		case "IconSelectionLabel":
		case "Status":
		case "Log":
		case "Busy":
			flag = true;
			break;
		default:
			flag = false;
			break;
		}
		if (!flag)
		{
			TranslateString(control, textBlock.Text, (string v) =>
			{
				textBlock.Text = v;
			});
		}
	}

	private static void TranslateString(Control control, string? current, Action<string> set, bool watermark = false)
	{
		if (string.IsNullOrEmpty(current) && control.GetValue(SourceProperty) == null)
		{
			return;
		}
		string source = control.GetValue(SourceProperty);
		if (source == null)
		{
			if (!HasKey(current))
			{
				return;
			}
			source = current;
			control.SetValue(SourceProperty, source);
		}
		else if (watermark && current != Text(source) && current != source)
		{
			HasKey(current);
		}
		set(Text(source));
	}

	private static string ConvertPlaceholders(string template)
	{
		string result = template;
		int index = 0;
		while (true)
		{
			int at = result.IndexOf("%@", StringComparison.Ordinal);
			int lld = result.IndexOf("%lld", StringComparison.Ordinal);
			int ld = result.IndexOf("%ld", StringComparison.Ordinal);
			int d = IndexOfBarePercentD(result);
			int next = MinPositive(at, lld, ld, d);
			if (next < 0)
			{
				break;
			}
			int len;
			if (next == at)
			{
				len = 2;
			}
			else if (next == lld)
			{
				len = 4;
			}
			else
			{
				len = ((next == ld) ? 3 : 2);
			}
			result = result.Substring(0, next) + "{" + index + "}" + result.Substring(next + len);
			index++;
		}
		return result.Replace("%%", "%", StringComparison.Ordinal);
	}

	private static int IndexOfBarePercentD(string s)
	{
		for (int i = 0; i < s.Length - 1; i++)
		{
			if (s[i] == '%' && s[i + 1] == 'd')
			{
				return i;
			}
		}
		return -1;
	}

	private static int MinPositive(params int[] values)
	{
		int min = -1;
		foreach (int v in values)
		{
			if (v >= 0 && (min < 0 || v < min))
			{
				min = v;
			}
		}
		return min;
	}
}
