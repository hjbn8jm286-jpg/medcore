using System;
using System.CodeDom.Compiler;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;


namespace MedCore.Core.Data;

public static partial class PublicKnowledgePresentation
{
	private static readonly Regex ChapterKeyRx = ChapterKeyRegex();

	private static readonly Regex CategoryPrefixRx = CategoryPrefixRegex();

	private static readonly Regex EvidenceFooterRx = EvidenceFooterRegex();

	private static string Normalized(string value)
	{
		return string.Concat(from c in value.Normalize(NormalizationForm.FormKC)
			where !char.IsWhiteSpace(c)
			select c);
	}

	private static string? ChapterKey(string value)
	{
		string input = Normalized(value);
		Match match = ChapterKeyRx.Match(input);
		if (!match.Success)
		{
			return null;
		}
		return match.Value;
	}

	public static int Rank(string chapter, string textbook, string? editionId = null)
	{
		string text = ChapterKey(chapter);
		if (text == null)
		{
			return int.MaxValue;
		}
		IReadOnlyList<TextbookCatalogChapter> readOnlyList = null;
		if (!string.IsNullOrEmpty(editionId))
		{
			readOnlyList = TextbookCatalog.Books.FirstOrDefault((TextbookCatalogBook b) => b.Key == editionId)?.Chapters;
		}
		if (readOnlyList == null)
		{
			readOnlyList = TextbookCatalog.Books.FirstOrDefault((TextbookCatalogBook b) => b.Key == textbook)?.Chapters;
		}
		if (readOnlyList != null)
		{
			for (int num = 0; num < readOnlyList.Count; num++)
			{
				if (ChapterKey(readOnlyList[num].Title) == text)
				{
					return num;
				}
			}
		}
		string text2;
		if (text.Length < 2)
		{
			text2 = text;
		}
		else
		{
			string text3 = text;
			text2 = text3.Substring(1, text3.Length - 1 - 1);
		}
		string text4 = text2;
		if (int.TryParse(text4, out var result) && result > 0)
		{
			return 1000 + result;
		}
		string text5 = "零一二三四五六七八九";
		if (text4.Length == 1)
		{
			int num2 = text5.IndexOf(text4[0]);
			if (num2 > 0)
			{
				return 1000 + num2;
			}
		}
		string[] array = text4.Split('十');
		if (array.Length == 2)
		{
			int num3 = ((array[0].Length == 0) ? 1 : Math.Max(0, text5.IndexOf(array[0][0])));
			int num4 = ((array[1].Length != 0) ? Math.Max(0, text5.IndexOf(array[1][0])) : 0);
			return 1000 + num3 * 10 + num4;
		}
		return int.MaxValue;
	}

	public static IReadOnlyList<T> Ordered<T>(IEnumerable<T> points, Func<T, string> id, Func<T, string> chapter, Func<T, string> textbook, Func<T, string?> editionId, IReadOnlyDictionary<string, int>? ordinals = null)
	{
		IReadOnlyDictionary<string, int> map = ordinals ?? PublicKnowledgeOrdinals.Map;
		return (from x in points.Select((T p, int index) =>
			{
				string text = editionId(p);
				int item = ((text == "9787524703235" && map.TryGetValue(id(p), out var value)) ? value : int.MaxValue);
				int item2 = Rank(chapter(p), textbook(p), text);
				return (Point: p, Rank: item2, Original: item, Index: index);
			})
			orderby x.Rank, x.Original, x.Index
			select x.Point).ToList();
	}

	private static bool HidesEvidence(string textbook, bool isPublic)
	{
		if (isPublic)
		{
			return Normalized(textbook) == "中医基础理论";
		}
		return false;
	}

	public static string Body(string body, string textbook, bool isPublic)
	{
		if (!isPublic)
		{
			return body;
		}
		string text = CategoryPrefixRx.Replace(body, "");
		if (!HidesEvidence(textbook, isPublic))
		{
			return text;
		}
		return EvidenceFooterRx.Replace(text, "").TrimEnd();
	}

	public static string DocumentBody(string body, string textbook, bool isPublic)
	{
		if (!HidesEvidence(textbook, isPublic))
		{
			return body;
		}
		return Body(body, textbook, isPublic);
	}

	[GeneratedRegex("^第[一二三四五六七八九十百零〇两0-9]+章", RegexOptions.Compiled)]
	private static partial Regex ChapterKeyRegex();

	[GeneratedRegex("(?m)^[ \\t\u3000]*归类[：:][ \\t\u3000]*第[^。\\r\\n]*节[^。\\r\\n]*。[ \\t\u3000]*", RegexOptions.Compiled)]
	private static partial Regex CategoryPrefixRegex();

	[GeneratedRegex("(?m)(?:\\r?\\n[ \\t\u3000]*)*^[ \\t\u3000]*依据[：:][^\\r\\n]*(?:\\r?\\n[ \\t\u3000]*)*\\z", RegexOptions.Compiled)]
	private static partial Regex EvidenceFooterRegex();
}
