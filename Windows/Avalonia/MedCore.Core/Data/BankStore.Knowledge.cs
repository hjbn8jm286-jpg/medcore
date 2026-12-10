using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MedCore.Core.Models;
using Microsoft.Data.Sqlite;

namespace MedCore.Core.Data;

public sealed partial class BankStore
{
	public sealed record KnowledgeEdit(string Id, string Title, string Body, long Revision);

	public sealed record KnowledgeCitation(string Textbook, string Edition, string Chapter, int Page, string? QuestionId = null)
	{
		public string Label => Textbook + " · ISBN " + Edition + ((Chapter.Length > 0) ? (" · " + Chapter) : "") + $" · 第 {Page} 页";
	}

	public sealed record WorkspacePrivateKnowledge(string Id, string Title, string Body, string Chapter, string Textbook, string? Edition, string Origin);

	public enum KnowledgeSaveOutcome
	{
		Saved,
		MissingOrChanged,
		Invalid
	}

	public readonly record struct KnowledgeSave(KnowledgeSaveOutcome Outcome, string? Id);

	public sealed record PrivateKnowledgeDocument(string Id, string Title, string Body, string Textbook, string Chapter, string[] QuestionReferences, string Origin, bool IsPublic, string? EditionID);

	public readonly record struct KnowledgeImportResult(int Added, int Skipped);

	public const int MaxKnowledgeFile = 10000000;

	private const int MaxKnowledgeRows = 10000;

	private static readonly JsonSerializerOptions MacKnowledgeJson = new JsonSerializerOptions
	{
		PropertyNamingPolicy = JsonNamingPolicy.CamelCase
	};

	private static readonly HashSet<string> KnowledgeFields = new HashSet<string>(StringComparer.Ordinal)
	{
		"id", "title", "body", "textbook", "chapter", "questionReferences", "origin", "isPublic", "editionID", "medicallyReviewed",
		"reviewSource"
	};

	public IReadOnlyList<WorkspacePrivateKnowledge> ReadPrivateKnowledgeForWorkspace()
	{
		using SqliteCommand sqliteCommand = _db.CreateCommand();
		sqliteCommand.CommandText = "SELECT id,title,body,chapter,textbook,edition_id,origin FROM private_knowledge WHERE deleted=0 ORDER BY updated DESC,id LIMIT 10001";
		using SqliteDataReader sqliteDataReader = sqliteCommand.ExecuteReader();
		List<WorkspacePrivateKnowledge> list = new List<WorkspacePrivateKnowledge>();
		while (sqliteDataReader.Read())
		{
			list.Add(new WorkspacePrivateKnowledge(sqliteDataReader.GetString(0), sqliteDataReader.GetString(1), sqliteDataReader.GetString(2), sqliteDataReader.GetString(3), sqliteDataReader.GetString(4), sqliteDataReader.IsDBNull(5) ? null : sqliteDataReader.GetString(5), sqliteDataReader.GetString(6)));
		}
		return list;
	}

	public KnowledgeEdit? ReadKnowledgeEdit(string id)
	{
		using SqliteCommand sqliteCommand = _db.CreateCommand();
		sqliteCommand.CommandText = "SELECT title,body,revision FROM private_knowledge WHERE id=$id AND deleted=0";
		sqliteCommand.Parameters.AddWithValue("$id", id);
		using SqliteDataReader sqliteDataReader = sqliteCommand.ExecuteReader();
		return sqliteDataReader.Read() ? new KnowledgeEdit(id, sqliteDataReader.GetString(0), sqliteDataReader.GetString(1), sqliteDataReader.GetInt64(2)) : null;
	}

	public KnowledgeSave SaveKnowledgeEdit(KnowledgeEdit? source, string title, string body, KnowledgeCitation? citation = null)
	{
		title = title.Trim();
		if ((object)citation != null)
		{
			if ((object)source != null || citation.Edition.Length != 13 || !citation.Edition.All(char.IsAsciiDigit) || citation.Page < 1 || string.IsNullOrWhiteSpace(citation.Textbook) || citation.Textbook.Length > 400 || citation.Chapter.Length > 400 || (citation.QuestionId?.Length ?? 0) > 512 || string.IsNullOrWhiteSpace(body))
			{
				return new KnowledgeSave(KnowledgeSaveOutcome.Invalid, null);
			}
			body = body.TrimEnd() + "\n\n摘录来源：" + citation.Label;
		}
		if (!ValidKnowledgeText(title, body))
		{
			return new KnowledgeSave(KnowledgeSaveOutcome.Invalid, null);
		}
		string text = source?.Id ?? Guid.NewGuid().ToString("D").ToUpperInvariant();
		using SqliteCommand sqliteCommand = _db.CreateCommand();
		sqliteCommand.CommandText = (((object)source == null) ? "INSERT INTO private_knowledge(id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision,edition_id) VALUES($id,$title,$body,$book,$chapter,$refs,'manual',$now,0,1,$edition)" : "UPDATE private_knowledge SET title=$title,body=$body,updated=$now,revision=revision+1 WHERE id=$id AND deleted=0 AND revision=$revision");
		sqliteCommand.Parameters.AddWithValue("$id", text);
		sqliteCommand.Parameters.AddWithValue("$title", title);
		sqliteCommand.Parameters.AddWithValue("$body", body);
		sqliteCommand.Parameters.AddWithValue("$now", (double)DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
		if ((object)source != null)
		{
			sqliteCommand.Parameters.AddWithValue("$revision", source.Revision);
		}
		else
		{
			sqliteCommand.Parameters.AddWithValue("$book", citation?.Textbook ?? "");
			sqliteCommand.Parameters.AddWithValue("$chapter", citation?.Chapter ?? "");
			SqliteParameterCollection parameters = sqliteCommand.Parameters;
			string text2 = citation?.QuestionId;
			parameters.AddWithValue("$refs", JsonSerializer.Serialize((text2 == null || text2.Length <= 0) ? Array.Empty<string>() : new string[1] { text2 }));
			sqliteCommand.Parameters.AddWithValue("$edition", ((object)citation?.Edition) ?? ((object)DBNull.Value));
		}
		return (sqliteCommand.ExecuteNonQuery() == 1) ? new KnowledgeSave(KnowledgeSaveOutcome.Saved, text) : new KnowledgeSave(KnowledgeSaveOutcome.MissingOrChanged, null);
	}

	public bool SoftDeletePrivateKnowledge(string id)
	{
		using SqliteCommand sqliteCommand = _db.CreateCommand();
		sqliteCommand.CommandText = "UPDATE private_knowledge SET deleted=1,updated=$now,revision=revision+1 WHERE id=$id AND deleted=0";
		sqliteCommand.Parameters.AddWithValue("$id", id);
		sqliteCommand.Parameters.AddWithValue("$now", (double)DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
		return sqliteCommand.ExecuteNonQuery() == 1;
	}

	internal static bool ValidKnowledgeText(string title, string body)
	{
		if (!string.IsNullOrWhiteSpace(title) && !string.IsNullOrWhiteSpace(body) && title.Length <= 12000 && body.Length <= 10000000 && StringInfo.ParseCombiningCharacters(title).Length <= 500)
		{
			return StringInfo.ParseCombiningCharacters(body).Length <= 100000;
		}
		return false;
	}

	private static void CheckKnowledge(PrivateKnowledgeDocument d)
	{
		bool flag = !ValidKnowledgeText(d.Title, d.Body) || string.IsNullOrWhiteSpace(d.Id) || d.Id.Length > 256 || d.Textbook.Length > 1600 || d.Chapter.Length > 1600 || (d.EditionID?.Length ?? 0) > 256 || d.IsPublic;
		if (!flag)
		{
			string origin = d.Origin;
			bool flag2 = ((origin == "manual" || origin == "imported") ? true : false);
			flag = !flag2;
		}
		if (flag || d.QuestionReferences.Length > 1000 || d.QuestionReferences.Any((string q) => string.IsNullOrWhiteSpace(q) || q.Length > 512))
		{
			throw new InvalidDataException("Invalid private knowledge fields");
		}
	}

	public static IReadOnlyList<PrivateKnowledgeDocument> DecodeMacPrivateKnowledge(ReadOnlyMemory<byte> utf8)
	{
		int length = utf8.Length;
		if ((length < 1 || length > 10000000) ? true : false)
		{
			throw new InvalidDataException("Invalid private knowledge size");
		}
		if (utf8.Span.StartsWith("\ufeff"u8))
		{
			utf8 = utf8.Slice(3);
		}
		using JsonDocument jsonDocument = JsonDocument.Parse(utf8, new JsonDocumentOptions
		{
			MaxDepth = 8
		});
		bool flag = jsonDocument.RootElement.ValueKind != JsonValueKind.Array;
		if (!flag)
		{
			length = jsonDocument.RootElement.GetArrayLength();
			bool flag2 = ((length < 1 || length > 10000) ? true : false);
			flag = flag2;
		}
		if (flag)
		{
			throw new InvalidDataException("Expected an array of private knowledge");
		}
		List<PrivateKnowledgeDocument> list = new List<PrivateKnowledgeDocument>();
		foreach (JsonElement item2 in jsonDocument.RootElement.EnumerateArray())
		{
			JsonElement item = item2;
			if (item.ValueKind != JsonValueKind.Object)
			{
				throw new InvalidDataException("Expected a knowledge record");
			}
			HashSet<string> hashSet = new HashSet<string>(StringComparer.Ordinal);
			foreach (JsonProperty item3 in item.EnumerateObject())
			{
				if (!hashSet.Add(item3.Name) || !KnowledgeFields.Contains(item3.Name))
				{
					throw new InvalidDataException("Ambiguous knowledge fields");
				}
			}
			if (item.TryGetProperty("isPublic", out var value) && value.ValueKind != JsonValueKind.False)
			{
				throw new InvalidDataException("Public records cannot be imported as private notes");
			}
			string[] array = Array.Empty<string>();
			if (item.TryGetProperty("questionReferences", out var value2) && value2.ValueKind != JsonValueKind.Null)
			{
				if (value2.ValueKind != JsonValueKind.Array || value2.GetArrayLength() > 1000)
				{
					throw new InvalidDataException("Invalid question links");
				}
				array = value2.EnumerateArray().Select((JsonElement x) =>
				{
					if (x.ValueKind != JsonValueKind.String)
					{
						throw new InvalidDataException("Invalid question link");
					}
					return x.GetString();
				}).ToArray();
			}
			string text = S("title") ?? "";
			string text2 = S("body") ?? "";
			string text3 = S("textbook") ?? "";
			string text4 = S("chapter") ?? "";
			string text5 = S("editionID");
			string text6 = S("id");
			byte[] array2 = (string.IsNullOrWhiteSpace(text6) ? SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
			{
				t = text,
				b = text2,
				book = text3,
				ch = text4,
				edition = text5,
				links = array
			})) : null);
			string id;
			if (array2 != null)
			{
				id = new Guid(array2.AsSpan(0, 16)).ToString("D").ToUpperInvariant();
			}
			else
			{
				id = (Guid.TryParseExact(text6, "D", out var result) ? result.ToString("D").ToUpperInvariant() : text6);
			}
			PrivateKnowledgeDocument privateKnowledgeDocument = new PrivateKnowledgeDocument(id, text, text2, text3, text4, array, S("origin") ?? "imported", IsPublic: false, text5);
			CheckKnowledge(privateKnowledgeDocument);
			list.Add(privateKnowledgeDocument);
			string? S(string name)
			{
				if (item.TryGetProperty(name, out var value3) && value3.ValueKind != JsonValueKind.Null)
				{
					if (value3.ValueKind != JsonValueKind.String)
					{
						throw new InvalidDataException("Invalid text field");
					}
					return value3.GetString();
				}
				return null;
			}
		}
		return list.AsReadOnly();
	}

	public KnowledgeImportResult ImportMacPrivateKnowledge(IReadOnlyList<PrivateKnowledgeDocument> rows)
	{
		int count = rows.Count;
		if ((count < 1 || count > 10000) ? true : false)
		{
			throw new InvalidDataException("Invalid number of private notes");
		}
		foreach (PrivateKnowledgeDocument row in rows)
		{
			CheckKnowledge(row);
		}
		using SqliteTransaction sqliteTransaction = _db.BeginTransaction();
		using SqliteCommand sqliteCommand = _db.CreateCommand();
		sqliteCommand.Transaction = sqliteTransaction;
		sqliteCommand.CommandText = "INSERT INTO private_knowledge(id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision,edition_id) SELECT $id,$title,$body,$book,$chapter,$refs,$origin,$updated,0,1,$edition WHERE NOT EXISTS (SELECT 1 FROM private_knowledge WHERE id=$id COLLATE NOCASE) ON CONFLICT(id) DO NOTHING";
		string[] array = new string[9] { "$id", "$title", "$body", "$book", "$chapter", "$refs", "$origin", "$updated", "$edition" };
		foreach (string parameterName in array)
		{
			sqliteCommand.Parameters.AddWithValue(parameterName, "");
		}
		int num = 0;
		foreach (PrivateKnowledgeDocument row2 in rows)
		{
			sqliteCommand.Parameters["$id"].Value = row2.Id;
			sqliteCommand.Parameters["$title"].Value = row2.Title;
			sqliteCommand.Parameters["$body"].Value = row2.Body;
			sqliteCommand.Parameters["$book"].Value = row2.Textbook;
			sqliteCommand.Parameters["$chapter"].Value = row2.Chapter;
			sqliteCommand.Parameters["$refs"].Value = JsonSerializer.Serialize(row2.QuestionReferences);
			sqliteCommand.Parameters["$origin"].Value = row2.Origin;
			sqliteCommand.Parameters["$updated"].Value = (double)DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;
			sqliteCommand.Parameters["$edition"].Value = ((object)row2.EditionID) ?? ((object)DBNull.Value);
			num += sqliteCommand.ExecuteNonQuery();
		}
		sqliteTransaction.Commit();
		return new KnowledgeImportResult(num, rows.Count - num);
	}

	public byte[] ExportMacPrivateKnowledge()
	{
		using SqliteCommand sqliteCommand = _db.CreateCommand();
		sqliteCommand.CommandText = "SELECT id,title,body,textbook,chapter,question_refs,origin,edition_id FROM private_knowledge WHERE deleted=0 ORDER BY id LIMIT 10001";
		using SqliteDataReader sqliteDataReader = sqliteCommand.ExecuteReader();
		using MemoryStream memoryStream = new MemoryStream();
		using (Utf8JsonWriter utf8JsonWriter = new Utf8JsonWriter(memoryStream))
		{
			utf8JsonWriter.WriteStartArray();
			int num = 0;
			while (sqliteDataReader.Read())
			{
				PrivateKnowledgeDocument privateKnowledgeDocument = new PrivateKnowledgeDocument(sqliteDataReader.GetString(0), sqliteDataReader.GetString(1), sqliteDataReader.GetString(2), sqliteDataReader.GetString(3), sqliteDataReader.GetString(4), JsonSerializer.Deserialize<string[]>(sqliteDataReader.GetString(5)) ?? Array.Empty<string>(), sqliteDataReader.GetString(6), IsPublic: false, sqliteDataReader.IsDBNull(7) ? null : sqliteDataReader.GetString(7));
				CheckKnowledge(privateKnowledgeDocument);
				JsonSerializer.Serialize(utf8JsonWriter, privateKnowledgeDocument, MacKnowledgeJson);
				utf8JsonWriter.Flush();
				if (++num > 10000 || memoryStream.Length >= 10000000)
				{
					throw new InvalidDataException("Knowledge export exceeds private file limit");
				}
			}
			utf8JsonWriter.WriteEndArray();
			utf8JsonWriter.Flush();
		}
		return memoryStream.ToArray();
	}
}
