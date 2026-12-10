using System.Collections.Generic;
using System.Linq;
using Avalonia.Input;

namespace MedCore.App.Data;

public static class ShortcutCatalog
{
	public const string StorageFile = "shortcuts.v1.json";

	public static IReadOnlyList<(string Id, ShortcutChord Default)> Defaults { get; } = Array.AsReadOnly(new (string, ShortcutChord)[36]
	{
		("题库资源", Ctrl(Key.D1)),
		("错题复习", Ctrl(Key.D2)),
		("我的收藏", Ctrl(Key.D3)),
		("知识点", Ctrl(Key.D4)),
		("教材资源库", Ctrl(Key.D5)),
		("个人管理", Ctrl(Key.D6)),
		("组卷模考", CtrlShift(Key.T)),
		("查找", Ctrl(Key.F)),
		("设置", Ctrl(Key.OemComma)),
		("打开题目文件…", Ctrl(Key.O)),
		("导入题目", CtrlShift(Key.I)),
		("导出题目…", CtrlShift(Key.E)),
		("打印题目…", Ctrl(Key.P)),
		("展开或收起筛选", CtrlShift(Key.F)),
		("上一题", Ctrl(Key.OemOpenBrackets)),
		("下一题", Ctrl(Key.OemCloseBrackets)),
		("新建私人知识点", CtrlShift(Key.N)),
		("当前题加入错题本", Ctrl(Key.OemPlus)),
		("归档当前题", Alt(Key.A)),
		("显示或隐藏归档题", Ctrl(Key.S)),
		("批注当前题…", Alt(Key.N)),
		("打开章节筛选", Alt(Key.F)),
		("刷新当前页面", Ctrl(Key.R)),
		("后退", Ctrl(Key.Left)),
		("前进", Ctrl(Key.Right)),
		("编辑外部文档", CtrlShift(Key.O)),
		("收藏题目", Ctrl(Key.D)),
		("保存知识点", CtrlShift(Key.S)),
		("新窗口", Ctrl(Key.N)),
		("关闭窗口", Ctrl(Key.W)),
		("退出", Ctrl(Key.Q)),
		("剪切", Ctrl(Key.X)),
		("复制", Ctrl(Key.C)),
		("粘贴", Ctrl(Key.V)),
		("全选", Ctrl(Key.A)),
		("粘贴并匹配样式", CtrlAltShift(Key.V))
	});

	private static ShortcutChord Ctrl(Key k)
	{
		return new ShortcutChord(k, KeyModifiers.Control);
	}

	private static ShortcutChord Alt(Key k)
	{
		return new ShortcutChord(k, KeyModifiers.Alt);
	}

	private static ShortcutChord CtrlShift(Key k)
	{
		return new ShortcutChord(k, KeyModifiers.Control | KeyModifiers.Shift);
	}

	private static ShortcutChord CtrlAltShift(Key k)
	{
		return new ShortcutChord(k, KeyModifiers.Alt | KeyModifiers.Control | KeyModifiers.Shift);
	}

	public static ShortcutChord Resolve(string id, IReadOnlyDictionary<string, ShortcutChord>? overrides = null)
	{
		if (overrides == null)
		{
			overrides = ShortcutStore.Current.Overrides;
		}
		if (overrides.TryGetValue(id, out ShortcutChord custom))
		{
			return custom;
		}
		return Defaults.FirstOrDefault(((string Id, ShortcutChord Default) d) => d.Id == id).Default ?? Ctrl(Key.None);
	}

	public static string? CommandFor(Key key, KeyModifiers modifiers, IReadOnlyDictionary<string, ShortcutChord>? overrides = null)
	{
		if (overrides == null)
		{
			overrides = ShortcutStore.Current.Overrides;
		}
		foreach (var (id, def) in Defaults)
		{
			if ((overrides.TryGetValue(id, out ShortcutChord custom) ? custom : def).Matches(key, modifiers))
			{
				return id;
			}
		}
		if (key == Key.F5 && Normalize(modifiers) == KeyModifiers.None)
		{
			return "刷新当前页面";
		}
		return null;
	}

	private static KeyModifiers Normalize(KeyModifiers m)
	{
		return m & (KeyModifiers.Alt | KeyModifiers.Control | KeyModifiers.Shift | KeyModifiers.Meta);
	}
}
