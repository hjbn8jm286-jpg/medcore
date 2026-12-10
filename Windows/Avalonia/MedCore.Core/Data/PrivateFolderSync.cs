using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

public sealed class PrivateFolderSync
{
	private sealed class ExchangeRow
	{
		public string Textbook { get; set; } = "";

		public string? Prompt { get; set; }

		public List<string>? Options { get; set; }

		public List<int>? AnswerIndices { get; set; }

		public string? Explanation { get; set; }
	}

	public const string RelativeRoot = "MedCore-PrivateQuestions-v1";

	private readonly string _progressPath;

	private readonly string _settingsPath;

	public string Status { get; private set; } = "";

	public string FolderPath { get; private set; } = "";

	public PrivateFolderSync(string dataDirectory)
	{
		_progressPath = Path.Combine(dataDirectory, "private-folder-sync-progress.json");
		_settingsPath = Path.Combine(dataDirectory, "private-folder-sync.json");
		LoadFolder();
	}

	private void LoadFolder()
	{
		if (!File.Exists(_settingsPath))
		{
			return;
		}
		try
		{
			using JsonDocument jsonDocument = JsonDocument.Parse(File.ReadAllText(_settingsPath));
			FolderPath = (jsonDocument.RootElement.TryGetProperty("folder", out var value) ? (value.GetString() ?? "") : "");
		}
		catch
		{
			FolderPath = "";
		}
	}

	public void SetFolder(string path)
	{
		FolderPath = path?.Trim() ?? "";
		File.WriteAllText(_settingsPath, JsonSerializer.Serialize(new
		{
			folder = FolderPath
		}));
		Status = (string.IsNullOrEmpty(FolderPath) ? "" : FolderPath);
	}

	public string Synchronize(PrivateBank bank)
	{
		if (string.IsNullOrWhiteSpace(FolderPath) || !Directory.Exists(FolderPath))
		{
			Status = "请选择同步文件夹。";
			return Status;
		}
		try
		{
			string text = Path.Combine(FolderPath, "MedCore-PrivateQuestions-v1", "offline");
			Directory.CreateDirectory(text);
			HashSet<string> hashSet = LoadSeen();
			int count = hashSet.Count;
			foreach (List<Question> item in Chunk((from q in bank.All()
				where q.Textbook.StartsWith("私人 · ", StringComparison.Ordinal)
				select q).ToList(), 50))
			{
				string s = JsonSerializer.Serialize(item.Select(ToExchange).ToList(), new JsonSerializerOptions
				{
					PropertyNamingPolicy = JsonNamingPolicy.CamelCase
				});
				byte[] bytes = Encoding.UTF8.GetBytes(s);
				string text2 = Sha256Hex(bytes) + ".json";
				string path = Path.Combine(text, text2);
				if (!File.Exists(path))
				{
					File.WriteAllBytes(path, bytes);
				}
				hashSet.Add(text2);
			}
			foreach (string item2 in Directory.EnumerateFiles(text, "*.json"))
			{
				string fileName = Path.GetFileName(item2);
				if (fileName.Length != 69 || hashSet.Contains(fileName))
				{
					continue;
				}
				byte[] array = File.ReadAllBytes(item2);
				if (Sha256Hex(array) + ".json" != fileName)
				{
					continue;
				}
				List<ExchangeRow> list = JsonSerializer.Deserialize<List<ExchangeRow>>(array, new JsonSerializerOptions
				{
					PropertyNameCaseInsensitive = true
				}) ?? new List<ExchangeRow>();
				int count2 = list.Count;
				bool flag = ((count2 > 50 || count2 == 0) ? true : false);
				if (flag || list.Any((ExchangeRow r) => !r.Textbook.StartsWith("私人 · ", StringComparison.Ordinal)))
				{
					continue;
				}
				foreach (ExchangeRow item3 in list)
				{
					List<string> options = item3.Options ?? new List<string>();
					List<int> answerIndices = item3.AnswerIndices;
					int answer = ((answerIndices != null && answerIndices.Count > 0) ? item3.AnswerIndices[0] : 0);
					bank.Add(item3.Textbook, item3.Prompt ?? "", options, answer, item3.Explanation ?? "");
				}
				hashSet.Add(fileName);
			}
			if (hashSet.Count != count)
			{
				SaveSeen(hashSet);
			}
			Status = "上次检查 " + DateTime.Now.ToString("t");
			return Status;
		}
		catch (Exception ex)
		{
			Status = ex.Message;
			return Status;
		}
	}

	private static IEnumerable<List<Question>> Chunk(List<Question> source, int size)
	{
		for (int i = 0; i < source.Count; i += size)
		{
			yield return source.GetRange(i, Math.Min(size, source.Count - i));
		}
	}

	private static object ToExchange(Question q)
	{
		return new
		{
			kind = q.Kind,
			textbook = q.Textbook,
			prompt = q.Prompt,
			options = q.Options,
			answerIndices = q.AnswerIndices,
			explanation = q.Explanation
		};
	}

	private HashSet<string> LoadSeen()
	{
		if (!File.Exists(_progressPath))
		{
			return new HashSet<string>(StringComparer.Ordinal);
		}
		try
		{
			return new HashSet<string>(JsonSerializer.Deserialize<List<string>>(File.ReadAllText(_progressPath)) ?? new List<string>(), StringComparer.Ordinal);
		}
		catch
		{
			return new HashSet<string>(StringComparer.Ordinal);
		}
	}

	private void SaveSeen(HashSet<string> seen)
	{
		File.WriteAllText(_progressPath, JsonSerializer.Serialize(seen.ToList()));
	}

	private static string Sha256Hex(byte[] data)
	{
		return Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant();
	}
}
