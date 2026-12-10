using System;
using System.Globalization;
using System.IO;
using DocumentFormat.OpenXml.Wordprocessing;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor;
using DocumentFormat.OpenXml.Packaging;
using PDFtoImage;
using SkiaSharp;
using UglyToad.PdfPig;
using UglyToad.PdfPig.Content;

namespace MedCore.App.Data;

public static class DocumentTextReader
{
	public const int MaxBytes = 64000000;

	public const int MaxPdfPages = 500;

	public static async Task<string> ReadAsync(Stream stream, string fileName, CancellationToken ct = default(CancellationToken))
	{
		string result;
		await using (MemoryStream ms = new MemoryStream())
		{
			byte[] buffer = new byte[81920];
			int read;
			while ((read = await stream.ReadAsync(buffer, ct)) > 0)
			{
				if (ms.Length + read > MaxBytes) throw new InvalidDataException("文档超过 64 MB，请拆分导入。");
				await ms.WriteAsync(buffer.AsMemory(0, read), ct);
			}
			if (ms.Length < 1 || ms.Length > 64000000)
			{
				throw new InvalidDataException("文档超过 64 MB，请拆分导入。");
			}
			result = await Task.Run(() => Read(ms.ToArray(), fileName), ct);
		}
		return result;
	}

	public static string Read(byte[] data, string fileName)
	{
		int num = data.Length;
		if ((num < 1 || num > 64000000) ? true : false)
		{
			throw new InvalidDataException("文档超过 64 MB，请拆分导入。");
		}
		switch (Path.GetExtension(fileName).TrimStart('.').ToLowerInvariant())
		{
		case "pdf":
			return ReadPdf(data);
		case "docx":
			return ReadDocx(data);
		case "doc":
			throw new InvalidDataException("暂不支持旧版 .doc；请另存为 DOCX、RTF 或 TXT。");
		case "rtf":
			return ReadRtf(Encoding.UTF8.GetString(data));
		case "png":
		case "jpg":
		case "bmp":
		case "gif":
		case "tif":
		case "jpeg":
		case "tiff":
		case "webp":
			return QuestionOcr.Recognize(data);
		case "htm":
		case "txt":
		case "csv":
		case "tsv":
		case "tex":
		case "json":
		case "gift":
		case "html":
		case "jsonl":
		case "md":
		case "markdown":
			return DecodeText(data);
		default:
			return DecodeText(data);
		}
	}

	private static string DecodeText(byte[] data)
	{
		string text = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: false).GetString(data);
		if (text.Length > 0 && text[0] == '\ufeff')
		{
			text = text.Substring(1);
		}
		if (string.IsNullOrWhiteSpace(text))
		{
			throw new InvalidDataException("文件没有可提取的文字。");
		}
		return text;
	}

	private static string ReadPdf(byte[] data)
	{
		using PdfDocument doc = PdfDocument.Open(data);
		if (doc.NumberOfPages > 500)
		{
			throw new InvalidDataException("PDF 无可提取文字或超过 500 页；扫描件需 OCR，当前尚未接入。");
		}
		StringBuilder sb = new StringBuilder();
		foreach (var page in doc.GetPages())
		{
			string t = ContentOrderTextExtractor.GetText(page);
			if (!string.IsNullOrWhiteSpace(t))
			{
				if (sb.Length > 0)
				{
					sb.Append('\n');
				}
				sb.Append(t);
			}
		}
		string text = sb.ToString().Trim();
		if (text.Length > 0)
		{
			return text;
		}
		return ReadPdfViaOcr(data, doc.NumberOfPages);
	}

	private static string ReadPdfViaOcr(byte[] data, int pageCount)
	{
		StringBuilder sb = new StringBuilder();
		for (int i = 0; i < pageCount; i++)
		{
			byte[] png;
			try
			{
				using SKBitmap sk = Conversion.ToImage(data, i);
				using SKImage image = SKImage.FromBitmap(sk);
				using SKData encoded = image.Encode(SKEncodedImageFormat.Png, 92);
				png = encoded.ToArray();
			}
			catch
			{
				continue;
			}
			try
			{
				string pageText = QuestionOcr.Recognize(png);
				if (!string.IsNullOrWhiteSpace(pageText))
				{
					if (sb.Length > 0)
					{
						sb.Append("\n\n");
					}
					sb.Append(pageText.Trim());
				}
			}
			catch (InvalidDataException)
			{
			}
		}
		string text = sb.ToString().Trim();
		if (text.Length == 0)
		{
			throw new InvalidDataException("PDF 无可提取文字或超过 500 页；扫描件需 OCR，当前尚未接入。");
		}
		return text;
	}

	private static string ReadDocx(byte[] data)
	{
		using MemoryStream ms = new MemoryStream(data);
		using WordprocessingDocument word = WordprocessingDocument.Open(ms, isEditable: false);
		var body = word.MainDocumentPart?.Document?.Body ?? throw new InvalidDataException("文件没有可提取的文字。");
		string text = string.Join("\n", body.Descendants<Paragraph>().Select(p =>
			string.Concat(p.Descendants().Select(x => x switch
			{
				Text t => t.Text,
				Break or CarriageReturn => "\n",
				TabChar => "\t",
				_ => ""
			}))));
		if (string.IsNullOrWhiteSpace(text)) throw new InvalidDataException("文件没有可提取的文字。");
		return text.Trim();
	}

	private static string ReadRtf(string rtf)
	{
		if (!rtf.TrimStart().StartsWith("{\\rtf", StringComparison.Ordinal))
		{
			return rtf;
		}
		StringBuilder sb = new StringBuilder();
		for (int i = 0; i < rtf.Length; i++)
		{
			char c = rtf[i];
			if (c == '\\')
			{
				if (i + 1 >= rtf.Length)
				{
					break;
				}
				char n = rtf[i + 1];
				if ((n == '\\' || n == '{' || n == '}') ? true : false)
				{
					sb.Append(n);
					i++;
					continue;
				}
				if (n == '\'')
				{
					if (i + 3 < rtf.Length && int.TryParse(rtf.AsSpan(i + 2, 2), NumberStyles.HexNumber, null, out var code))
					{
						sb.Append((char)code);
						i += 3;
					}
					continue;
				}
				int j;
				for (j = i + 1; j < rtf.Length && char.IsLetter(rtf[j]); j++)
				{
				}
				int num = i + 1;
				string ctrl = rtf.Substring(num, j - num);
				int k = j;
				if (k < rtf.Length && (rtf[k] == '-' || char.IsDigit(rtf[k])))
				{
					if (rtf[k] == '-')
					{
						k++;
					}
					for (; k < rtf.Length && char.IsDigit(rtf[k]); k++)
					{
					}
				}
				if (k < rtf.Length && rtf[k] == ' ')
				{
					k++;
				}
				if ((ctrl == "par" || ctrl == "line") ? true : false)
				{
					sb.Append('\n');
				}
				else if (ctrl == "tab")
				{
					sb.Append('\t');
				}
				i = k - 1;
			}
			else
			{
				bool flag = ((c == '{' || c == '}') ? true : false);
				if (!flag && c != '\r')
				{
					sb.Append(c);
				}
			}
		}
		string text = Regex.Replace(sb.ToString(), "[ \\t]+\\n", "\n").Trim();
		if (string.IsNullOrWhiteSpace(text))
		{
			throw new InvalidDataException("文件没有可提取的文字。");
		}
		return text;
	}
}
