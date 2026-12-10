using System;
using System.Collections.Generic;
using System.Linq;

namespace MedCore.App.Data;

public static class ChapterDirectory
{
	public sealed record Entry(string Title, IReadOnlyList<string> Aliases, IReadOnlyList<string> Sections);

	public const string AnatomySubject = "人体解剖学";

	public const string AnatomyIsbn = "9787524700302";

	public static IReadOnlyList<Entry> Anatomy { get; } = Array.AsReadOnly(new Entry[10]
	{
		new Entry("绪论", Array.AsReadOnly(new[] { "绪论" }), Array.Empty<string>()),
		new Entry("第一章 运动系统", Array.AsReadOnly(new string[2] { "运动系统", "第一节 运动系统" }), Array.AsReadOnly(new string[4] { "概述", "骨学", "关节学", "肌学" })),
		new Entry("第二章 消化系统", Array.AsReadOnly(new[] { "消化系统" }), Array.AsReadOnly(new string[4] { "概述", "消化管", "消化腺", "腹膜" })),
		new Entry("第三章 呼吸系统", Array.AsReadOnly(new[] { "呼吸系统" }), Array.AsReadOnly(new string[4] { "概述", "肺外呼吸道", "肺", "胸膜和纵隔" })),
		new Entry("第四章 泌尿系统", Array.AsReadOnly(new[] { "泌尿系统" }), Array.AsReadOnly(new string[5] { "概述", "肾", "输尿管", "膀胱", "尿道" })),
		new Entry("第五章 生殖系统", Array.AsReadOnly(new[] { "生殖系统" }), Array.AsReadOnly(new string[3] { "概述", "男性生殖系统", "女性生殖系统" })),
		new Entry("第六章 循环系统", Array.AsReadOnly(new string[2] { "循环系统", "循环系统知识点" }), Array.AsReadOnly(new string[3] { "概述", "心血管系统", "淋巴系统" })),
		new Entry("第七章 内分泌系统", Array.AsReadOnly(new[] { "内分泌系统" }), Array.AsReadOnly(new string[2] { "概述", "内分泌腺" })),
		new Entry("第八章 感觉器", Array.AsReadOnly(new string[2] { "感觉器", "感觉器知识点" }), Array.AsReadOnly(new string[3] { "概述", "视器", "前庭蜗器" })),
		new Entry("第九章 神经系统", Array.AsReadOnly(new[] { "神经系统" }), Array.AsReadOnly(new string[8] { "概述", "脊髓和脊神经", "脑和脑神经", "传导通路", "内脏神经系统", "脊髓和脑的被膜", "脑室和脑脊液", "脊髓和脑的血管" }))
	});

	public static bool IsAnatomy(string? textbook)
	{
		if ((!(textbook == "人体解剖学") && !(textbook == "9787524700302")) || 1 == 0)
		{
			return textbook?.StartsWith("人体解剖学", StringComparison.Ordinal) ?? false;
		}
		return true;
	}

	public static string Canonical(string textbook, string raw)
	{
		string label = raw.Trim();
		if (label.Length == 0)
		{
			return label;
		}
		if (!IsAnatomy(textbook))
		{
			return label;
		}
		if (label.Contains("肌学补充题", StringComparison.Ordinal))
		{
			return "第一章 运动系统 · 第四节 肌学";
		}
		if (label == "感觉器与内分泌系统")
		{
			return "综合复习 · 感觉器与内分泌系统";
		}
		string text = label;
		if ((text == "内脏学" || text == "内脏学总复习") ? true : false)
		{
			return "综合复习 · 内脏学";
		}
		foreach (Entry entry in Anatomy)
		{
			if (entry.Title == label || entry.Aliases.Contains(label))
			{
				text = entry.Title;
			}
			else
			{
				if (!label.StartsWith(entry.Title, StringComparison.Ordinal))
				{
					foreach (string alias in entry.Aliases)
					{
						if (!label.StartsWith(alias, StringComparison.Ordinal) && !label.Contains(alias, StringComparison.Ordinal))
						{
							continue;
						}
						text = entry.Title;
						goto IL_01e2;
					}
					continue;
				}
				text = entry.Title;
			}
			goto IL_01e2;
		}
		foreach (Entry entry2 in Anatomy)
		{
			if (!entry2.Sections.Any((string s) => s == label || label.Contains(s, StringComparison.Ordinal)))
			{
				continue;
			}
			text = entry2.Title;
			goto IL_01e2;
		}
		return label;
		IL_01e2:
		return text;
	}

	public static int AnatomyRank(string canonicalOrRaw)
	{
		string name = canonicalOrRaw.Trim();
		if (name.StartsWith("综合复习", StringComparison.Ordinal))
		{
			return int.MaxValue;
		}
		for (int i = 0; i < Anatomy.Count; i++)
		{
			Entry e = Anatomy[i];
			if (e.Title == name || e.Aliases.Contains(name) || name.StartsWith(e.Title, StringComparison.Ordinal))
			{
				return i;
			}
		}
		return 2147483646;
	}

	public static bool Precedes(string lhs, string rhs)
	{
		int a = AnatomyRank(lhs);
		int b = AnatomyRank(rhs);
		if (a != b)
		{
			return a < b;
		}
		return string.Compare(lhs, rhs, StringComparison.Ordinal) < 0;
	}
}
