using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using MedCore.Core.Data;

namespace MedCore.App.Data;

public static class ApprovedTextbookCatalog
{
	private static IReadOnlyList<ApprovedEdition> _all = Array.Empty<ApprovedEdition>();

	private static IReadOnlyDictionary<string, IReadOnlyList<ApprovedEdition>> _bySubject = new Dictionary<string, IReadOnlyList<ApprovedEdition>>();

	public static void Load(string path)
	{
		if (!File.Exists(path))
		{
			_all = Array.Empty<ApprovedEdition>();
			_bySubject = new Dictionary<string, IReadOnlyList<ApprovedEdition>>();
			return;
		}
		using JsonDocument doc = JsonDocument.Parse(File.ReadAllText(path));
		List<ApprovedEdition> list = new List<ApprovedEdition>();
		foreach (JsonElement el in doc.RootElement.EnumerateArray())
		{
			string subject = el.GetProperty("subject").GetString() ?? "";
			string authors = el.GetProperty("authors").GetString() ?? "";
			string isbn = el.GetProperty("isbn").GetString() ?? "";
			string label = el.GetProperty("editionLabel").GetString() ?? "";
			string source = (el.TryGetProperty("source", out var s) ? (s.GetString() ?? "") : "");
			string id;
			if (el.TryGetProperty("editionID", out var eid))
			{
				id = eid.GetString() ?? "";
			}
			else
			{
				id = ((isbn.Length > 0) ? isbn : (subject + "/" + authors));
			}
			if (subject.Length != 0)
			{
				list.Add(new ApprovedEdition(subject, authors, isbn, id, label, source));
			}
		}
		_all = list;
		_bySubject = list.GroupBy((ApprovedEdition e) => e.Subject, StringComparer.Ordinal).ToDictionary((Func<IGrouping<string, ApprovedEdition>, string>)((IGrouping<string, ApprovedEdition> g) => g.Key), (Func<IGrouping<string, ApprovedEdition>, IReadOnlyList<ApprovedEdition>>)((IGrouping<string, ApprovedEdition> g) => g.ToArray()), (IEqualityComparer<string>?)StringComparer.Ordinal);
	}

	public static IReadOnlyList<ApprovedEdition> EditionsFor(string subject)
	{
		if (!_bySubject.TryGetValue(subject, out IReadOnlyList<ApprovedEdition> list))
		{
			return Array.Empty<ApprovedEdition>();
		}
		return list;
	}

	public static IReadOnlyList<TextbookCatalogChapter> ChaptersFor(ApprovedEdition edition)
	{
		if (!string.IsNullOrEmpty(edition.Isbn))
		{
			TextbookCatalogBook byIsbn = TextbookCatalog.Books.FirstOrDefault((TextbookCatalogBook b) => b.Key == edition.Isbn);
			if ((object)byIsbn != null && byIsbn.Chapters.Count > 0)
			{
				return byIsbn.Chapters;
			}
		}
		TextbookCatalogBook bySubject = TextbookCatalog.Books.FirstOrDefault((TextbookCatalogBook b) => b.Key == edition.Subject);
		if ((object)bySubject != null && bySubject.Chapters.Count > 0)
		{
			return bySubject.Chapters;
		}
		return Array.Empty<TextbookCatalogChapter>();
	}
}
