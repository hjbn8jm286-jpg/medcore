using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;

namespace MedCore.Core.Data;

public sealed class SyncConflictStore
{
	public sealed record ConflictItem(string Entity, string Id, string Title, string LocalPreview, string CloudPreview, double LocalModifiedAt, double CloudModifiedAt, string LocalPayloadBase64, string CloudPayloadBase64, bool LocalDeleted, bool CloudDeleted);

	public enum Resolution
	{
		Cloud,
		Local,
		Both
	}

	private readonly string _path;

	private readonly List<ConflictItem> _items = new List<ConflictItem>();

	public int Pending { get; private set; }

	public int ConflictCount => _items.Count;

	public IReadOnlyList<ConflictItem> Items => _items;

	public SyncConflictStore(string dataDirectory)
	{
		_path = Path.Combine(dataDirectory, "sync-conflicts.json");
		Load();
	}

	public void SetPending(int pending)
	{
		Pending = Math.Max(0, pending);
		Save();
	}

	public void ReplaceFromCompeting(JsonElement competingRecords)
	{
		_items.Clear();
		if (competingRecords.ValueKind != JsonValueKind.Array)
		{
			Save();
			return;
		}
		foreach (JsonElement item in competingRecords.EnumerateArray())
		{
			string text = Str(item, "entity") ?? "annotation";
			string id = Str(item, "id") ?? Guid.NewGuid().ToString("N");
			string title = ((text == "privateKnowledge") ? TitleFromPayload(Str(item, "localPayload") ?? Str(item, "payload"), "私人知识点冲突") : "私人数据冲突");
			string text2 = Str(item, "localPayload") ?? Str(item, "payload") ?? "";
			string text3 = Str(item, "remotePayload") ?? Str(item, "cloudPayload") ?? "";
			string localPreview = DecodePreview(text2, text, localSide: true);
			string cloudPreview = DecodePreview(text3, text, localSide: false);
			double num = Num(item, "localModifiedAt") ?? Num(item, "modifiedAt").GetValueOrDefault();
			double cloudModifiedAt = Num(item, "remoteModifiedAt") ?? Num(item, "cloudModifiedAt") ?? num;
			bool localDeleted = Bool(item, "localDeleted") || Bool(item, "isDeleted");
			bool cloudDeleted = Bool(item, "remoteDeleted") || Bool(item, "cloudDeleted");
			_items.Add(new ConflictItem(text, id, title, localPreview, cloudPreview, num, cloudModifiedAt, text2, text3, localDeleted, cloudDeleted));
			if (_items.Count >= 100)
			{
				break;
			}
		}
		Save();
	}

	public bool Resolve(string id, Resolution choice, BankStore store)
	{
		int num = _items.FindIndex((ConflictItem x) => x.Id == id);
		if (num < 0)
		{
			return false;
		}
		ConflictItem conflictItem = _items[num];
		if (choice == Resolution.Both && conflictItem.Entity != "privateKnowledge")
		{
			return false;
		}
		try
		{
			switch (choice)
			{
			case Resolution.Cloud:
				ApplySide(store, conflictItem, useCloud: true);
				break;
			case Resolution.Both:
				DuplicateLocalPrivateKnowledge(store, conflictItem);
				ApplySide(store, conflictItem, useCloud: true);
				break;
			case Resolution.Local:
				break;
			}
		}
		catch
		{
			return false;
		}
		_items.RemoveAt(num);
		Save();
		return true;
	}

	private static void DuplicateLocalPrivateKnowledge(BankStore store, ConflictItem item)
	{
		if (!TryParseKnowledge(Decode(item.LocalPayloadBase64), out string title, out string body, out string _, out string _))
		{
			throw new InvalidDataException();
		}
		if (store.SaveKnowledgeEdit(null, title + "（本机副本）", body).Outcome != BankStore.KnowledgeSaveOutcome.Saved && store.SaveKnowledgeEdit(null, title, body).Outcome != BankStore.KnowledgeSaveOutcome.Saved)
		{
			throw new InvalidDataException();
		}
	}

	private static void ApplySide(BankStore store, ConflictItem item, bool useCloud)
	{
		string value = (useCloud ? item.CloudPayloadBase64 : item.LocalPayloadBase64);
		bool flag = (useCloud ? item.CloudDeleted : item.LocalDeleted);
		JsonElement jsonElement = JsonSerializer.SerializeToElement(new Dictionary<string, object>
		{
			["entity"] = item.Entity,
			["id"] = item.Id,
			["isDeleted"] = flag,
			["syncVersion"] = 1,
			["payload"] = value
		});
		SyncApply.Apply(store, new JsonElement[1] { jsonElement });
	}

	private void Load()
	{
		if (!File.Exists(_path))
		{
			return;
		}
		try
		{
			using JsonDocument jsonDocument = JsonDocument.Parse(File.ReadAllText(_path));
			Pending = (jsonDocument.RootElement.TryGetProperty("pending", out var value) ? value.GetInt32() : 0);
			if (!jsonDocument.RootElement.TryGetProperty("items", out var value2) || value2.ValueKind != JsonValueKind.Array)
			{
				return;
			}
			foreach (JsonElement item in value2.EnumerateArray())
			{
				_items.Add(new ConflictItem(Str(item, "entity") ?? "annotation", Str(item, "id") ?? "", Str(item, "title") ?? "私人数据冲突", Str(item, "localPreview") ?? "", Str(item, "cloudPreview") ?? "", Num(item, "localModifiedAt").GetValueOrDefault(), Num(item, "cloudModifiedAt").GetValueOrDefault(), Str(item, "localPayload") ?? "", Str(item, "cloudPayload") ?? "", Bool(item, "localDeleted"), Bool(item, "cloudDeleted")));
			}
		}
		catch
		{
			_items.Clear();
			Pending = 0;
		}
	}

	private void Save()
	{
		var value = new
		{
			pending = Pending,
			items = _items.Select((ConflictItem i) => new
			{
				entity = i.Entity,
				id = i.Id,
				title = i.Title,
				localPreview = i.LocalPreview,
				cloudPreview = i.CloudPreview,
				localModifiedAt = i.LocalModifiedAt,
				cloudModifiedAt = i.CloudModifiedAt,
				localPayload = i.LocalPayloadBase64,
				cloudPayload = i.CloudPayloadBase64,
				localDeleted = i.LocalDeleted,
				cloudDeleted = i.CloudDeleted
			})
		};
		File.WriteAllText(_path, JsonSerializer.Serialize(value, new JsonSerializerOptions
		{
			WriteIndented = true
		}));
	}

	private static string TitleFromPayload(string? b64, string fallback)
	{
		try
		{
			using JsonDocument jsonDocument = JsonDocument.Parse(Decode(b64 ?? ""));
			string text = (jsonDocument.RootElement.TryGetProperty("title", out var value) ? value.GetString() : null);
			return string.IsNullOrWhiteSpace(text) ? fallback : text;
		}
		catch
		{
			return fallback;
		}
	}

	private static bool TryParseKnowledge(string json, out string title, out string body, out string textbook, out string chapter)
	{
		title = (body = (textbook = (chapter = "")));
		try
		{
			using JsonDocument jsonDocument = JsonDocument.Parse(json);
			JsonElement rootElement = jsonDocument.RootElement;
			title = Str(rootElement, "title") ?? Str(rootElement, "name") ?? "";
			body = Str(rootElement, "body") ?? Str(rootElement, "text") ?? "";
			textbook = Str(rootElement, "textbook") ?? "";
			chapter = Str(rootElement, "chapter") ?? "";
			return title.Length > 0 && body.Length > 0;
		}
		catch
		{
			return false;
		}
	}

	private static string Decode(string base64)
	{
		try
		{
			return Encoding.UTF8.GetString(Convert.FromBase64String(base64));
		}
		catch
		{
			return base64;
		}
	}

	private static string DecodePreview(string? b64OrJson, string entity, bool localSide)
	{
		if (string.IsNullOrWhiteSpace(b64OrJson))
		{
			return "该类数据暂未提供内容预览。";
		}
		try
		{
			using JsonDocument jsonDocument = JsonDocument.Parse(Decode(b64OrJson));
			JsonElement root = jsonDocument.RootElement;
			if (root.TryGetProperty("values", out var value) && value.ValueKind == JsonValueKind.Object)
			{
				root = value;
			}
			return entity switch
			{
				"privateKnowledge" => "标题：" + T("title") + "\n" + T("body"), 
				"privateQuestion" => $"题干：{T("prompt")}\n选项：{T("options")}\n答案序号：{T("answer")}\n解析：{T("explanation")}", 
				"annotation" => "备注：" + T("note") + "\n已掌握：" + ((T("mastered") == "1" || T("mastered") == "true") ? "是" : "否"), 
				"mistake" => "错题：" + T("question_id") + "\n变更时间：" + T("updated"), 
				"favorite" => "收藏题目：" + T("question_id"), 
				"attempt" => $"题目：{T("question_id")}\n作答：{T("choice")}\n用时：{T("elapsed")} 秒", 
				_ => localSide ? "本机版本" : "云端版本", 
			};
			string T(string key)
			{
				if (!root.TryGetProperty(key, out var value2) || value2.ValueKind != JsonValueKind.String)
				{
					return "";
				}
				return value2.GetString() ?? "";
			}
		}
		catch
		{
			return "该类数据暂未提供内容预览。";
		}
	}

	private static string? Str(JsonElement e, string name)
	{
		if (!e.TryGetProperty(name, out var value) || value.ValueKind != JsonValueKind.String)
		{
			return null;
		}
		return value.GetString();
	}

	private static double? Num(JsonElement e, string name)
	{
		if (!e.TryGetProperty(name, out var value) || value.ValueKind != JsonValueKind.Number)
		{
			return null;
		}
		return value.GetDouble();
	}

	private static bool Bool(JsonElement e, string name)
	{
		if (!e.TryGetProperty(name, out var value))
		{
			return false;
		}
		return value.ValueKind switch
		{
			JsonValueKind.True => true, 
			JsonValueKind.Number => value.GetInt32() != 0, 
			_ => false, 
		};
	}
}
