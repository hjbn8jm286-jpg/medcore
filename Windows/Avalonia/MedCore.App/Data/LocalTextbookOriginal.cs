using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using MedCore.Core.Data;

namespace MedCore.App.Data;

public static class LocalTextbookOriginal
{
	public const string AnatomyEdition = "9787524700302";

	public const string IllustratedEdition = "9787524703235";

	private static readonly (string Isbn, string BundledFileName)[] Bundled = new (string, string)[2]
	{
		("9787524700302", "anatomy.txt"),
		("9787524703235", "tcm.txt")
	};

	public static string RootDirectory
	{
		get
		{
			string data = Environment.GetEnvironmentVariable("MEDCORE_DATA_DIR");
			if (!string.IsNullOrWhiteSpace(data))
			{
				return Path.Combine(data, "TextbookOriginals");
			}
			return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MedCore", "TextbookOriginals");
		}
	}

	public static string BundledDirectory => Path.Combine(AppContext.BaseDirectory, "Assets", "Textbooks");

	public static IEnumerable<string> CandidatePaths(string isbn)
	{
		string root = RootDirectory;
		yield return Path.Combine(root, isbn + "-clean-reading-final.txt");
		yield return Path.Combine(root, isbn + "-clean-reading-updated.txt");
		yield return Path.Combine(root, isbn + "-clean-reading.txt");
		yield return Path.Combine(root, isbn + ".txt");
		(string Isbn, string BundledFileName)[] bundled = Bundled;
		for (int i = 0; i < bundled.Length; i++)
		{
			var (id, file) = bundled[i];
			if (string.Equals(id, isbn, StringComparison.OrdinalIgnoreCase))
			{
				yield return Path.Combine(BundledDirectory, file);
			}
		}
	}

	public static string? FindExistingFile(string isbn)
	{
		return CandidatePaths(isbn).FirstOrDefault(File.Exists);
	}

	public static int SeedBundledIfNeeded()
	{
		EnsureRoot();
		int n = 0;
		(string, string)[] bundled = Bundled;
		for (int i = 0; i < bundled.Length; i++)
		{
			(string, string) tuple = bundled[i];
			string isbn = tuple.Item1;
			string file = tuple.Item2;
			string dest = Path.Combine(RootDirectory, isbn + "-clean-reading-final.txt");
			if (!File.Exists(dest))
			{
				string src = Path.Combine(BundledDirectory, file);
				if (File.Exists(src))
				{
					File.Copy(src, dest, overwrite: false);
					n++;
				}
			}
		}
		return n;
	}

	public static Textbook? TryLoad(string isbn, string title, string? chapter = null)
	{
		string path = FindExistingFile(isbn);
		if (path == null)
		{
			return null;
		}
		try
		{
			return TextbookLibrary.Load(path, isbn, title);
		}
		catch
		{
			return null;
		}
	}

	public static string Sha256Hex(string path)
	{
		using FileStream stream = File.OpenRead(path);
		return Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
	}

	public static void EnsureRoot()
	{
		Directory.CreateDirectory(RootDirectory);
	}

	public static string InstallCopy(string sourcePath, string isbn)
	{
		EnsureRoot();
		string dest = Path.Combine(RootDirectory, isbn + "-clean-reading-final.txt");
		File.Copy(sourcePath, dest, overwrite: true);
		return dest;
	}
}
