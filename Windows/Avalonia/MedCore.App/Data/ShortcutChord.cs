using System.Collections.Generic;
using Avalonia.Input;

namespace MedCore.App.Data;

public sealed record ShortcutChord(Key Key, KeyModifiers Modifiers)
{
	public string Label
	{
		get
		{
			List<string> parts = new List<string>();
			if (Modifiers.HasFlag(KeyModifiers.Control))
			{
				parts.Add("Ctrl");
			}
			if (Modifiers.HasFlag(KeyModifiers.Alt))
			{
				parts.Add("Alt");
			}
			if (Modifiers.HasFlag(KeyModifiers.Shift))
			{
				parts.Add("Shift");
			}
			if (Modifiers.HasFlag(KeyModifiers.Meta))
			{
				parts.Add("Win");
			}
			parts.Add(KeyLabel(Key));
			return string.Join("+", parts);
		}
	}

	public bool Matches(Key key, KeyModifiers modifiers)
	{
		KeyModifiers ours = Normalize(Modifiers);
		KeyModifiers theirs = Normalize(modifiers);
		if (key == Key)
		{
			return ours == theirs;
		}
		return false;
	}

	private static KeyModifiers Normalize(KeyModifiers m)
	{
		return m & (KeyModifiers.Alt | KeyModifiers.Control | KeyModifiers.Shift | KeyModifiers.Meta);
	}

	private static string KeyLabel(Key key)
	{
		Key key2 = key;
		switch (key2)
		{
		case Key.Left:
			return "←";
		case Key.Right:
			return "→";
		case Key.Up:
			return "↑";
		case Key.Down:
			return "↓";
		case Key.Return:
			return "Enter";
		case Key.Space:
			return "Space";
		case Key.Tab:
			return "Tab";
		case Key.OemOpenBrackets:
			return "[";
		case Key.OemCloseBrackets:
			return "]";
		case Key.Add:
		case Key.OemPlus:
			return "+";
		case Key.Subtract:
		case Key.OemMinus:
			return "-";
		case Key.D0:
			return "0";
		case Key.D1:
			return "1";
		case Key.D2:
			return "2";
		case Key.D3:
			return "3";
		case Key.D4:
			return "4";
		case Key.D5:
			return "5";
		case Key.D6:
			return "6";
		case Key.D7:
			return "7";
		case Key.D8:
			return "8";
		case Key.D9:
			return "9";
		default:
			if (key < Key.A || key > Key.Z)
			{
				if ((uint)(key2 - 90) <= 11u)
				{
					return key.ToString();
				}
				return key.ToString();
			}
			return key.ToString().ToUpperInvariant();
		}
	}

	public static ShortcutChord? TryFromKeyEvent(Key key, KeyModifiers modifiers)
	{
		KeyModifiers mods = Normalize(modifiers);
		if ((mods & (KeyModifiers.Alt | KeyModifiers.Control | KeyModifiers.Meta)) == 0)
		{
			return null;
		}
		return new ShortcutChord(key, mods);
	}
}
