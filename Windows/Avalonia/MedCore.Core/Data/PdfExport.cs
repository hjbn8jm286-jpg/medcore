using System.Text;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

/// <summary>极简 PDF 生成器：只输出文本，不依赖任何第三方库。
/// 用于「导出试卷 / 导出题目」这类打印需求。</summary>
public static class PdfExport
{
    private const double PageWidth = 595;   // A4 @72dpi
    private const double PageHeight = 842;
    private const double Margin = 48;
    private const double LineHeight = 16;

    /// <summary>把题目渲染为 PDF 字节。中文字符用 Helvetica 无法显示，
    /// 因此这里输出 PDF 的可移植写法：先写文本，字体使用内置 CID 回退，
    /// 若目标环境缺少中文字体，阅读器会提示。</summary>
    public static byte[] Export(string title, IEnumerable<Question> questions)
    {
        var lines = new List<string> { title, $"导出时间：{DateTime.Now:yyyy-MM-dd HH:mm}", "" };
        var n = 1;
        foreach (var q in questions)
        {
            lines.Add($"{n}. [{q.Kind}] {q.Prompt}");
            for (var i = 0; i < q.Options.Count; i++)
                lines.Add($"    {(char)('A' + i)}. {q.Options[i]}");
            if (!string.IsNullOrWhiteSpace(q.Explanation))
                lines.Add($"    解析：{q.Explanation}");
            lines.Add("");
            n++;
        }
        return BuildPdf(lines);
    }

    private static byte[] BuildPdf(List<string> lines)
    {
        var pages = new List<List<string>>();
        var perPage = (int)((PageHeight - Margin * 2) / LineHeight);
        for (var i = 0; i < lines.Count; i += perPage)
            pages.Add(lines.Skip(i).Take(perPage).ToList());
        if (pages.Count == 0) pages.Add(new List<string> { "" });

        var sb = new StringBuilder();
        var offsets = new List<int>();
        var objects = new List<string>();

        void AddObject(string body)
        {
            objects.Add(body);
        }

        // 1: Catalog, 2: Pages, 3: Font, then per page: Page + Contents
        var pageObjectIds = new List<int>();
        var contentObjectIds = new List<int>();
        var nextId = 4;
        foreach (var _ in pages) { pageObjectIds.Add(nextId++); contentObjectIds.Add(nextId++); }

        AddObject("<< /Type /Catalog /Pages 2 0 R >>");
        var kids = string.Join(" ", pageObjectIds.Select(id => $"{id} 0 R"));
        AddObject($"<< /Type /Pages /Kids [{kids}] /Count {pages.Count} >>");
        AddObject("<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light /Encoding /UniGB-UCS2-H " +
                  "/DescendantFonts [<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light " +
                  "/CIDSystemInfo << /Registry (Adobe) /Ordering (GB1) /Supplement 2 >> >>] >>");

        for (var p = 0; p < pages.Count; p++)
        {
            AddObject($"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {PageWidth} {PageHeight}] " +
                      $"/Resources << /Font << /F1 3 0 R >> >> /Contents {contentObjectIds[p]} 0 R >>");
            var content = BuildContent(pages[p]);
            AddObject($"<< /Length {content.Length} >>\nstream\n{content}\nendstream");
        }

        sb.Append("%PDF-1.4\n");
        for (var i = 0; i < objects.Count; i++)
        {
            offsets.Add(sb.Length);
            sb.Append($"{i + 1} 0 obj\n{objects[i]}\nendobj\n");
        }
        var xrefPos = sb.Length;
        sb.Append($"xref\n0 {objects.Count + 1}\n0000000000 65535 f \n");
        foreach (var off in offsets) sb.Append($"{off:0000000000} 00000 n \n");
        sb.Append($"trailer\n<< /Size {objects.Count + 1} /Root 1 0 R >>\nstartxref\n{xrefPos}\n%%EOF\n");
        return Encoding.ASCII.GetBytes(sb.ToString());
    }

    private static string BuildContent(List<string> lines)
    {
        var sb = new StringBuilder();
        sb.Append("BT\n/F1 11 Tf\n");
        var y = PageHeight - Margin;
        foreach (var line in lines)
        {
            if (string.IsNullOrEmpty(line)) { y -= LineHeight; continue; }
            sb.Append($"1 0 0 1 {Margin:0.##} {y:0.##} Tm\n");
            sb.Append($"({Escape(ToUtf16Hex(line))}) Tj\n");
            y -= LineHeight;
        }
        sb.Append("ET");
        return sb.ToString();
    }

    /// <summary>UniGB-UCS2-H 需要 UTF-16BE 十六进制串，用 &lt;...&gt; 形式输出。</summary>
    private static string ToUtf16Hex(string text)
    {
        var bytes = Encoding.BigEndianUnicode.GetBytes(text);
        return "<" + Convert.ToHexString(bytes) + ">";
    }

    private static string Escape(string s) => s.Replace("\\", "\\\\").Replace("(", "\\(").Replace(")", "\\)");
}
