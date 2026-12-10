using System.Text.RegularExpressions;

namespace MedCore.Core.Data;

/// <summary>一本教材的正文。分页规则与 macOS 版一致：独占一行的「第N页」作为分页标记。</summary>
public sealed class Textbook
{
    public required string EditionID { get; init; }
    public string FileDigest { get; init; } = "";
    public required string Title { get; init; }
    public required IReadOnlyDictionary<int, string> Pages { get; init; }
    public required IReadOnlyList<ChapterRef> Chapters { get; init; }

    public int MinPage => Pages.Count == 0 ? 0 : Pages.Keys.Min();
    public int MaxPage => Pages.Count == 0 ? 0 : Pages.Keys.Max();

    public string PageText(int page) => Pages.TryGetValue(page, out var t) ? t : "";

    /// <summary>按章节标题定位起始页。标题比较时忽略空白差异。</summary>
    public int? PageOfChapter(string title)
    {
        static string Norm(string s) => new(s.Where(c => !char.IsWhiteSpace(c)).ToArray());
        var target = Norm(title);
        if (target.Length == 0) return null;
        var hits = Chapters.Where(c => Norm(c.Title) == target).ToList();
        return hits.Count == 1 ? hits[0].Page : null;
    }
}

public sealed record ChapterRef(string Title, int Page);

/// <summary>教材加载与解析。与 macOS <c>TextbookOriginalPages</c> 行为对齐。</summary>
public static class TextbookLibrary
{
    private static readonly Regex PageMarker = new(@"^第(\d+)页(?:〔[^〕]*〕)?$", RegexOptions.Compiled);
    private static readonly Regex ChapterLine = new(@"^第[一二三四五六七八九十百]+章\s*\S", RegexOptions.Compiled);

    public static Textbook Load(string path, string editionID, string title)
    {
        var pages = new Dictionary<int, string>();
        var chapters = new List<ChapterRef>();
        var current = -1;
        var buffer = new List<string>();

        void Flush()
        {
            if (current >= 0) pages[current] = string.Join('\n', buffer);
            buffer.Clear();
        }

        using var file = File.OpenRead(path);
        var digest = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(file)).ToLowerInvariant();
        file.Position = 0;
        using var reader = new StreamReader(file);
        while (reader.ReadLine() is { } raw)
        {
            var line = raw.TrimEnd('\r');
            var m = PageMarker.Match(line.Trim());
            if (m.Success)
            {
                Flush();
                current = int.Parse(m.Groups[1].Value);
            }
            else if (current >= 0)
            {
                var t = line.Trim();
                if (ChapterLine.IsMatch(t) && t.Length < 40)
                {
                    if (!chapters.Any(c => c.Title == t)) chapters.Add(new ChapterRef(t, current));
                }
                buffer.Add(line);
            }
        }
        Flush();

        return new Textbook
        {
            EditionID = editionID,
            FileDigest = digest,
            Title = title,
            Pages = pages,
            Chapters = chapters.OrderBy(c => c.Page).ToList()
        };
    }
}
