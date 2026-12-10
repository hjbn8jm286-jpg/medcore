using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading;
using System.Threading.Tasks;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;

namespace MedCore.App.Data;

public static class QuestionOcr
{
	private static readonly string[] PreferredLanguages = new string[6] { "zh-Hans", "zh-CN", "zh-Hant", "zh-TW", "en-US", "en" };

	public static bool CanRecognize => (object)CreateEngine() != null;

	public static string Recognize(byte[] data)
	{
		int num = data.Length;
		if ((num < 1 || num > 64000000) ? true : false)
		{
			throw new InvalidDataException("无法解码图片。");
		}
		return RecognizeAsync(data).GetAwaiter().GetResult();
	}

	public static async Task<string> RecognizeAsync(byte[] data, CancellationToken ct = default(CancellationToken))
	{
		int num = data.Length;
		if ((num < 1 || num > 64000000) ? true : false)
		{
			throw new InvalidDataException("无法解码图片。");
		}
		OcrEngine engine = CreateEngine() ?? throw new InvalidDataException("未识别到文字。请让页面平整、光线均匀后重拍。");
		using InMemoryRandomAccessStream stream = new InMemoryRandomAccessStream();
		await stream.WriteAsync(data.AsBuffer());
		stream.Seek(0uL);
		BitmapDecoder decoder;
		try
		{
			decoder = await BitmapDecoder.CreateAsync(stream);
		}
		catch
		{
			throw new InvalidDataException("图片损坏。");
		}
		using SoftwareBitmap bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
		ct.ThrowIfCancellationRequested();
		List<string> lines = (from l in (await engine.RecognizeAsync(bitmap)).Lines
			select l.Text.Trim() into t
			where t.Length > 0
			select t).ToList();
		if (lines.Count == 0)
		{
			throw new InvalidDataException("未识别到文字。请让页面平整、光线均匀后重拍。");
		}
		return string.Join("\n", lines);
	}

	private static OcrEngine? CreateEngine()
	{
		OcrEngine profile = OcrEngine.TryCreateFromUserProfileLanguages();
		if ((object)profile != null)
		{
			return profile;
		}
		string[] preferredLanguages = PreferredLanguages;
		foreach (string tag in preferredLanguages)
		{
			try
			{
				Language lang = new Language(tag);
				if (OcrEngine.IsLanguageSupported(lang))
				{
					OcrEngine engine = OcrEngine.TryCreateFromLanguage(lang);
					if ((object)engine != null)
					{
						return engine;
					}
				}
			}
			catch
			{
			}
		}
		return null;
	}
}
