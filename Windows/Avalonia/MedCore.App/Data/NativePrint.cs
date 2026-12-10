using System;
using System.Diagnostics;

namespace MedCore.App.Data;

public static class NativePrint
{
	public static void Run(string title, string text)
	{
		string name = (string.IsNullOrWhiteSpace(title) ? "MedCore" : title.Trim());
		if (name.Length > 40)
		{
			name = name.Substring(0, 40);
		}
		string path = SimplePdf.WriteTemp(title.Trim() + "\n\n" + text, name);
		try
		{
			Process.Start(new ProcessStartInfo(path)
			{
				UseShellExecute = true,
				Verb = "print"
			});
		}
		catch (Exception)
		{
			SimplePdf.Open(path);
			throw new InvalidOperationException("已打开 PDF；请在系统阅读器中打印，或安装 PDF 打印支持后重试。");
		}
	}
}
