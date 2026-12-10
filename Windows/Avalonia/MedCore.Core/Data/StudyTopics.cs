using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

public static class StudyTopics
{
	public sealed record Row(string Id, string Name, string Chapter, int Count);

	private static readonly char[] Separators = new char[7] { '#', '、', ',', ';', '；', '|', '\n' };

	public static IReadOnlyList<string> Names(string text)
	{
		if (string.IsNullOrWhiteSpace(text))
		{
			return Array.Empty<string>();
		}
		HashSet<string> hashSet = new HashSet<string>(StringComparer.Ordinal);
		List<string> list = new List<string>();
		string[] array = text.Normalize(NormalizationForm.FormKC).Split(Separators);
		for (int i = 0; i < array.Length; i++)
		{
			string text2 = array[i].Trim();
			string text3 = ((text2 == "女性生殖系统") ? "女性生殖器" : text2);
			if (text3.Length != 0 && hashSet.Add(text3))
			{
				list.Add(text3);
			}
		}
		return list;
	}

	public static IReadOnlyList<string> Textbooks(IEnumerable<Question> bank)
	{
		return (from q in bank
			select q.Textbook into t
			where t.Length > 0
			select t).Distinct(StringComparer.Ordinal).OrderBy((string t) => t, StringComparer.Ordinal).ToList();
	}

	public static IReadOnlyList<Row> ForTextbook(IEnumerable<Question> bank, string textbook)
	{
		Dictionary<(string, string), int> dictionary = new Dictionary<(string, string), int>();
		foreach (Question item in bank)
		{
			if (!string.Equals(item.Textbook, textbook, StringComparison.Ordinal))
			{
				continue;
			}
			IReadOnlyList<string> readOnlyList = Names(item.Knowledge);
			if (readOnlyList.Count == 0 && item.Chapter.Length > 0)
			{
				readOnlyList = new string[1] { item.Chapter };
			}
			foreach (string item2 in readOnlyList)
			{
				(string, string) key = (item.Chapter, item2);
				dictionary[key] = ((!dictionary.TryGetValue(key, out var value)) ? 1 : (value + 1));
			}
		}
		return dictionary.Select((KeyValuePair<(string Chapter, string Name), int> kv) => new Row(KnowledgeGraph.MakeId(textbook, kv.Key.Chapter, kv.Key.Name), kv.Key.Name, kv.Key.Chapter, kv.Value)).OrderBy((Row r) => r.Chapter, StringComparer.Ordinal).ThenBy((Row r) => r.Name, StringComparer.Ordinal)
			.ToList();
	}
}
