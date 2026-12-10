using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;

namespace MedCore.Core.Data;

public static class PublicKnowledgeImageCatalog
{
	public sealed record Item(string Id, string Language, string Title, string Attribution, string File, string Sha256);

	public static readonly string[] Order = new string[2] { "systemic-arteries", "systemic-veins" };

	public const string ApprovedManifestSha256 = "05544f1b9e19281ddd4775a1e542fd88cf6370aaa32fdb8c4b14f1032a28113b";

	public static string RootDirectory => Path.Combine(AppContext.BaseDirectory, "Assets", "OfficialBank", "PublicKnowledgeImages");

	public static string? AssetLanguage(string language)
	{
		switch (language)
		{
		case "en":
			return "en";
		case "zh-Hans":
		case "zh-Hant":
			return "zh-Hans";
		default:
			return null;
		}
	}

	public static IReadOnlyList<Item> Load(string language)
	{
		string rootDirectory = RootDirectory;
		if (!Directory.Exists(rootDirectory))
		{
			return Array.Empty<Item>();
		}
		if (new FileInfo(rootDirectory).Attributes.HasFlag(FileAttributes.ReparsePoint))
		{
			throw new InvalidDataException("corrupt");
		}
		byte[]? array = ReadFixed(Path.Combine(rootDirectory, "manifest.json"), 64000) ?? throw new InvalidDataException("corrupt");
		if (Convert.ToHexStringLower(SHA256.HashData(array)) != "05544f1b9e19281ddd4775a1e542fd88cf6370aaa32fdb8c4b14f1032a28113b")
		{
			throw new InvalidDataException("corrupt");
		}
		return Select(array, language);
	}

	public static IReadOnlyList<Item> Select(ReadOnlySpan<byte> manifestUtf8, string language)
	{
		using JsonDocument jsonDocument = JsonDocument.Parse(manifestUtf8.ToArray());
		JsonElement rootElement = jsonDocument.RootElement;
		if (!rootElement.TryGetProperty("version", out var value) || value.GetInt32() != 1)
		{
			throw new InvalidDataException("corrupt");
		}
		if (!rootElement.TryGetProperty("items", out var value2) || value2.ValueKind != JsonValueKind.Array || value2.GetArrayLength() > 4)
		{
			throw new InvalidDataException("corrupt");
		}
		HashSet<string> hashSet = new HashSet<string>(StringComparer.Ordinal);
		List<Item> list = new List<Item>();
		foreach (JsonElement item in value2.EnumerateArray())
		{
			string text = item.GetProperty("id").GetString() ?? "";
			string text2 = item.GetProperty("language").GetString() ?? "";
			string text3 = item.GetProperty("title").GetString() ?? "";
			string text4 = item.GetProperty("attribution").GetString() ?? "";
			string text5 = item.GetProperty("file").GetString() ?? "";
			string text6 = item.GetProperty("sha256").GetString() ?? "";
			bool flag = !Order.Contains(text);
			if (!flag)
			{
				bool flag2 = ((text2 == "en" || text2 == "zh-Hans") ? true : false);
				flag = !flag2;
			}
			bool flag3 = flag || !hashSet.Add(text + ":" + text2) || string.IsNullOrWhiteSpace(text3) || string.IsNullOrWhiteSpace(text4) || text5 != Path.GetFileName(text5) || text5.Contains('\\') || text5.Contains("..") || text5.Length == 0;
			if (!flag3)
			{
				bool flag2;
				switch (Path.GetExtension(text5).ToLowerInvariant())
				{
				case ".png":
				case ".jpg":
				case ".jpeg":
				case ".pdf":
					flag2 = true;
					break;
				default:
					flag2 = false;
					break;
				}
				flag3 = !flag2;
			}
			if (flag3 || text6.Length != 64 || !text6.All((char c) =>
			{
				switch (c)
				{
				case '0':
				case '1':
				case '2':
				case '3':
				case '4':
				case '5':
				case '6':
				case '7':
				case '8':
				case '9':
				case 'a':
				case 'b':
				case 'c':
				case 'd':
				case 'e':
				case 'f':
					return true;
				default:
					return false;
				}
			}))
			{
				throw new InvalidDataException("corrupt");
			}
			list.Add(new Item(text, text2, text3, text4, text5, text6));
		}
		string code = AssetLanguage(language);
		if (code == null)
		{
			return Array.Empty<Item>();
		}
		return (from x in list
			where x.Language == code
			orderby Array.IndexOf(Order, x.Id)
			select x).ToList();
	}

	public static byte[] ReadVerifiedBytes(Item item)
	{
		string fullPath = Path.GetFullPath(RootDirectory);
		string fullPath2 = Path.GetFullPath(Path.Combine(fullPath, item.File));
		if (item.File != Path.GetFileName(fullPath2) || !fullPath2.StartsWith(fullPath + Path.DirectorySeparatorChar, StringComparison.Ordinal))
		{
			throw new InvalidDataException("corrupt");
		}
		byte[]? array = ReadFixed(fullPath2, 40000000) ?? throw new InvalidDataException("corrupt");
		if (Convert.ToHexStringLower(SHA256.HashData(array)) != item.Sha256)
		{
			throw new InvalidDataException("corrupt");
		}
		return array;
	}

	private static byte[]? ReadFixed(string path, int max)
	{
		FileInfo fileInfo = new FileInfo(path);
		if (!fileInfo.Exists || fileInfo.Length < 1 || fileInfo.Length > max || fileInfo.Attributes.HasFlag(FileAttributes.ReparsePoint))
		{
			return null;
		}
		byte[] array = File.ReadAllBytes(path);
		if (array.Length != fileInfo.Length)
		{
			return null;
		}
		return array;
	}
}
