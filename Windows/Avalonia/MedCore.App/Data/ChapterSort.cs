using System;
using System.Collections.Generic;
using System.Linq;
using MedCore.Core.Data;

namespace MedCore.App.Data;

public static class ChapterSort
{
	public static IReadOnlyList<string> OrderedTextbooks(IEnumerable<string> textbooks)
	{
		HashSet<string> set = new HashSet<string>(textbooks.Where((string t) => t.Length > 0), StringComparer.Ordinal);
		List<string> ordered = new List<string>();
		foreach (TextbookCatalogBook book in TextbookCatalog.Books)
		{
			if (set.Remove(book.Key))
			{
				ordered.Add(book.Key);
			}
		}
		ordered.AddRange(set.OrderBy((string x) => x, StringComparer.Ordinal));
		return ordered;
	}

	public static IReadOnlyList<string> OrderedChapters(string textbook, IEnumerable<string> chapters)
	{
		List<string> raw = chapters.Where((string text) => text.Length > 0).Distinct(StringComparer.Ordinal).ToList();
		if (ChapterDirectory.IsAnatomy(textbook))
		{
			Dictionary<string, List<string>> byCanon = new Dictionary<string, List<string>>(StringComparer.Ordinal);
			foreach (string c in raw)
			{
				string canon = ChapterDirectory.Canonical(textbook, c);
				if (!byCanon.TryGetValue(canon, out var list))
				{
					list = (byCanon[canon] = new List<string>());
				}
				list.Add(c);
			}
			List<string> ordered = new List<string>();
			foreach (ChapterDirectory.Entry entry in ChapterDirectory.Anatomy)
			{
				if (byCanon.Remove(entry.Title, out var _))
				{
					ordered.Add(entry.Title);
				}
			}
			{
				foreach (KeyValuePair<string, List<string>> item in byCanon.OrderBy((KeyValuePair<string, List<string>> x) => ChapterDirectory.AnatomyRank(x.Key)).ThenBy((KeyValuePair<string, List<string>> x) => x.Key, StringComparer.Ordinal))
				{
					ordered.Add(item.Key);
				}
				return ordered;
			}
		}
		HashSet<string> set = new HashSet<string>(raw, StringComparer.Ordinal);
		List<string> result = new List<string>();
		TextbookCatalogBook catalog = TextbookCatalog.Books.FirstOrDefault((TextbookCatalogBook b) => b.Key == textbook) ?? TextbookCatalog.Books.FirstOrDefault((TextbookCatalogBook b) => ChapterDirectory.IsAnatomy(textbook) && b.Key == "9787524700302");
		if ((object)catalog == null)
		{
			catalog = TextbookCatalog.Books.FirstOrDefault((TextbookCatalogBook b) => ApprovedTextbookCatalog.EditionsFor(textbook).Any((ApprovedEdition e) => e.Isbn == b.Key || e.EditionId == b.Key));
		}
		if ((object)catalog != null)
		{
			foreach (TextbookCatalogChapter ch in catalog.Chapters)
			{
				if (set.Remove(ch.Title))
				{
					result.Add(ch.Title);
				}
			}
		}
		result.AddRange(set.OrderBy(ChapterRank).ThenBy((string x) => x, StringComparer.Ordinal));
		return result;
	}

	public static bool ChapterMatches(string textbook, string selectedCanonical, string itemChapter)
	{
		if (selectedCanonical == itemChapter)
		{
			return true;
		}
		if (!ChapterDirectory.IsAnatomy(textbook))
		{
			return false;
		}
		return ChapterDirectory.Canonical(textbook, itemChapter) == selectedCanonical;
	}

	public static int ChapterRank(string chapter)
	{
		if (chapter.StartsWith("绪论", StringComparison.Ordinal))
		{
			return 0;
		}
		int anatomy = ChapterDirectory.AnatomyRank(chapter);
		if (anatomy < 2147483646)
		{
			return anatomy;
		}
		string[] map = new string[15]
		{
			"第一章", "第二章", "第三章", "第四章", "第五章", "第六章", "第七章", "第八章", "第九章", "第十章",
			"第十一章", "第十二章", "第十三章", "第十四章", "第十五章"
		};
		for (int i = 0; i < map.Length; i++)
		{
			if (chapter.StartsWith(map[i], StringComparison.Ordinal))
			{
				return i + 1;
			}
		}
		return 1000;
	}
}
