using System.IO;
using System.Text;
using DocumentFormat.OpenXml;
using DocumentFormat.OpenXml.Packaging;
using DocumentFormat.OpenXml.Wordprocessing;

namespace MedCore.App.Data;

public static class DocumentExport
{
	public static byte[] ToDocx(string text)
	{
		using MemoryStream ms = new MemoryStream();
		using (WordprocessingDocument doc = WordprocessingDocument.Create((Stream)ms, WordprocessingDocumentType.Document, true))
		{
			MainDocumentPart main = doc.AddMainDocumentPart();
			main.Document = new Document(new Body());
			Body body = main.Document.Body;
			string[] array = text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
			foreach (string line in array)
			{
				body.AppendChild(new Paragraph(new Run(new Text(line))));
			}
			main.Document.Save();
		}
		return ms.ToArray();
	}

	public static byte[] ToRtf(string text)
	{
		StringBuilder sb = new StringBuilder();
		sb.Append("{\\rtf1\\ansi\\ansicpg936\\deff0{\\fonttbl{\\f0\\fnil\\fcharset134 Microsoft YaHei;}}\\f0\\fs24 ");
		string text2 = text.Replace("\r\n", "\n").Replace('\r', '\n');
		foreach (char ch in text2)
		{
			if (ch == '\\')
			{
				sb.Append("\\\\");
			}
			else if (ch == '{')
			{
				sb.Append("\\{");
			}
			else if (ch == '}')
			{
				sb.Append("\\}");
			}
			else if (ch == '\n')
			{
				sb.Append("\\par ");
			}
			else if (ch > '\u007f')
			{
				sb.Append("\\u").Append((int)ch).Append('?');
			}
			else
			{
				sb.Append(ch);
			}
		}
		sb.Append('}');
		return Encoding.ASCII.GetBytes(sb.ToString());
	}
}
