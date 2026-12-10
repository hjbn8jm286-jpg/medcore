using System.Text.Json;

namespace MedCore.Core.Data;

public sealed record TextbookCatalogChapter(string Title, IReadOnlyList<string> Sections);
public sealed record TextbookCatalogBook(string Key, IReadOnlyList<TextbookCatalogChapter> Chapters);

/// <summary>1.0.3 <c>EditionContents.json</c> 教材目录（章/节标题），不含正文。</summary>
public static class TextbookCatalog
{
    public static IReadOnlyList<TextbookCatalogBook> Books { get; private set; } = Array.Empty<TextbookCatalogBook>();

    public static void Load(string path)
    {
        if (!File.Exists(path))
        {
            Books = Array.Empty<TextbookCatalogBook>();
            return;
        }
        using var doc = JsonDocument.Parse(File.ReadAllText(path));
        var list = new List<TextbookCatalogBook>();
        foreach (var book in doc.RootElement.EnumerateObject())
        {
            var chapters = new List<TextbookCatalogChapter>();
            if (book.Value.ValueKind == JsonValueKind.Array)
            {
                foreach (var ch in book.Value.EnumerateArray())
                {
                    var title = ch.TryGetProperty("title", out var t) ? t.GetString() ?? "" : "";
                    var sections = new List<string>();
                    if (ch.TryGetProperty("sections", out var s) && s.ValueKind == JsonValueKind.Array)
                        sections.AddRange(s.EnumerateArray().Select(x => x.GetString() ?? "").Where(x => x.Length > 0));
                    chapters.Add(new TextbookCatalogChapter(title, sections));
                }
            }
            list.Add(new TextbookCatalogBook(book.Name, chapters));
        }
        Books = list;
    }
}
