using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using SkiaSharp;

namespace MedCore.App.Data;

public static class SimplePdf
{
	public static byte[] FromPlainText(string text)
	{
		using MemoryStream ms = new MemoryStream();
		using (SKDocument doc = SKDocument.CreatePdf(ms))
		{
			using SKFont font = new SKFont(ResolveTypeface());
			using SKPaint paint = new SKPaint
			{
				IsAntialias = true,
				Color = SKColors.Black
			};
			float maxWidth = 499f;
			List<string> lines = Wrap(text.Replace("\r\n", "\n").Replace('\r', '\n'), font, maxWidth);
			int index = 0;
			while (index < lines.Count)
			{
				SKCanvas canvas = doc.BeginPage(595f, 842f);
				canvas.Clear(SKColors.White);
				float y = 60f;
				for (; index < lines.Count; index++)
				{
					if (!(y <= 794f))
					{
						break;
					}
					canvas.DrawText(lines[index], 48f, y, SKTextAlign.Left, font, paint);
					y += 18f;
				}
				doc.EndPage();
			}
			if (lines.Count == 0)
			{
				doc.BeginPage(595f, 842f).Clear(SKColors.White);
				doc.EndPage();
			}
			doc.Close();
		}
		return ms.ToArray();
	}

	public static string WriteTemp(string text, string name)
	{
		string safe = string.Concat(((name.Length == 0) ? "MedCore" : name).Select((char c) => (!Path.GetInvalidFileNameChars().Contains(c)) ? c : '_'));
		string text2 = Path.Combine(Path.GetTempPath(), "MedCorePdf", Guid.NewGuid().ToString("N"));
		Directory.CreateDirectory(text2);
		string text3 = Path.Combine(text2, safe + ".pdf");
		File.WriteAllBytes(text3, FromPlainText(text));
		return text3;
	}

	public static void Open(string path)
	{
		Process.Start(new ProcessStartInfo(path)
		{
			UseShellExecute = true
		});
	}

	private static SKTypeface ResolveTypeface()
	{
		string[] array = new string[7] { "Microsoft YaHei", "微软雅黑", "PingFang SC", "Hiragino Sans GB", "Noto Sans CJK SC", "Arial Unicode MS", "Helvetica" };
		for (int i = 0; i < array.Length; i++)
		{
			SKTypeface tf = SKTypeface.FromFamilyName(array[i]);
			if (tf != null && !string.Equals(tf.FamilyName, "sans-serif", StringComparison.OrdinalIgnoreCase) && !string.Equals(tf.FamilyName, "Arial", StringComparison.OrdinalIgnoreCase))
			{
				return tf;
			}
		}
		return SKTypeface.Default;
	}

	private static List<string> Wrap(string text, SKFont font, float maxWidth)
	{
		List<string> result = new List<string>();
		string[] array = text.Split('\n');
		foreach (string paragraph in array)
		{
			if (paragraph.Length == 0)
			{
				result.Add("");
				continue;
			}
			string rest = paragraph;
			while (rest.Length > 0)
			{
				int take = rest.Length;
				while (take > 1 && font.MeasureText(rest.Substring(0, take)) > maxWidth)
				{
					take--;
				}
				result.Add(rest.Substring(0, take));
				rest = rest.Substring(take);
			}
		}
		return result;
	}
}
