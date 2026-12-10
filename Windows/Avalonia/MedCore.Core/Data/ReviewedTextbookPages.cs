using System.Security.Cryptography;
using System.Text.Json;

namespace MedCore.Core.Data;

public static class ReviewedTextbookPages
{
    public sealed record Segment(string Id, string Text, string? Section);
    public sealed record Figure(string Id, string Caption, string[] Labels);
    public sealed record Review(string Title, Segment[] Items);
    public sealed record Page(string EditionID, string BookSHA256, [property: System.Text.Json.Serialization.JsonPropertyName("page")] int PageNumber, string Language,
        Segment[] Segments, Figure[] Figures, string? Note, bool PrintedNumberVisible, Review? ReviewQuestions);
    private static readonly Dictionary<(string, string, int, string), Page> Pages = Load();

    public static Page? Find(string edition, string digest, int page, string language) =>
        Pages.GetValueOrDefault((edition, digest, page, language));

    private static Dictionary<(string, string, int, string), Page> Load()
    {
        using var stream = typeof(ReviewedTextbookPages).Assembly.GetManifestResourceStream("MedCore.ReviewedTextbookTranslations.json")
            ?? throw new InvalidDataException("缺少已核教材译文。");
        if (!Convert.ToHexString(SHA256.HashData(stream)).Equals("dca2601273618f1b3b8c6a6d4d097724eddae7eafa346a1c4c4e6f254e5b57f5", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("已核教材译文校验失败。");
        stream.Position = 0;
        using var doc = JsonDocument.Parse(stream);
        if (doc.RootElement.GetProperty("version").GetInt32() != 1) throw new InvalidDataException();
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        return doc.RootElement.GetProperty("pages").EnumerateArray().Select(item => item.Deserialize<Page>(options)!)
            .ToDictionary(p => (p.EditionID, p.BookSHA256, p.PageNumber, p.Language));
    }
}
