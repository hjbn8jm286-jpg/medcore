using System.Text.Json;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

public sealed record TextbookEvidence(
    string QuestionId, string QuestionHash, string EditionId, int Page,
    string Heading, string Anchor, string ParagraphHash, bool Inferred, string? SupportNote)
{
    public bool AutomaticCandidate { get; init; }

    /// <summary>展示文本，与 macOS 1.0.3 口径一致。</summary>
    public string Display => Inferred
        ? $"教材第 {Page} 页（页码为推断，待核实）"
        : $"第 {Page} 页";
}

/// <summary>题目 → 教材依据。数据来自已发布的 Mac 1.0.3 证据包与已核验链接，不重新推算页码。</summary>
public sealed class TextbookEvidenceIndex
{
    private static readonly Dictionary<string, string[]> HoldNotes = LoadHoldNotes();

    private static Dictionary<string, string[]> LoadHoldNotes()
    {
        using var stream = typeof(TextbookEvidenceIndex).Assembly.GetManifestResourceStream("MedCore.EvidenceHoldNotes.json");
        return stream is null ? [] : JsonSerializer.Deserialize<Dictionary<string, string[]>>(stream) ?? [];
    }

    public static string? HoldNote(Question question) =>
        HoldNotes.TryGetValue(question.Id, out var entry) && entry.Length == 2 && entry[0] == Fingerprint(question) ? entry[1] : null;

    private readonly Dictionary<string, List<TextbookEvidence>> _byQuestion = new(StringComparer.Ordinal);

    public int Count { get; private set; }

    public static TextbookEvidenceIndex Load(string path)
    {
        var index = new TextbookEvidenceIndex();
        if (!File.Exists(path)) return index;
        using var doc = JsonDocument.Parse(File.ReadAllText(path));
        foreach (var e in doc.RootElement.EnumerateArray())
        {
            var qid = e.TryGetProperty("questionID", out var a) ? a.GetString() : null;
            if (string.IsNullOrEmpty(qid)) continue;
            var ev = new TextbookEvidence(
                qid,
                e.TryGetProperty("questionHash", out var h) ? h.GetString() ?? "" : "",
                e.TryGetProperty("edition", out var b) ? b.GetString() ?? "" : "",
                e.TryGetProperty("page", out var c) && c.ValueKind == JsonValueKind.Number ? c.GetInt32() : 0,
                e.TryGetProperty("heading", out var d) ? d.GetString() ?? "" : "",
                e.TryGetProperty("anchor", out var f) ? f.GetString() ?? "" : "",
                e.TryGetProperty("paragraphHash", out var ph) ? ph.GetString() ?? "" : "",
                new[] { "pageNumberInferred", "inferred", "printPageUnconfirmed" }.Any(field => e.TryGetProperty(field, out var value) && value.ValueKind == JsonValueKind.True),
                e.TryGetProperty("supportNote", out var sn) && sn.ValueKind == JsonValueKind.String ? sn.GetString() : null)
            {
                AutomaticCandidate = e.TryGetProperty("automaticCandidate", out var candidate) && candidate.ValueKind == JsonValueKind.True
            };
            if (!index._byQuestion.TryGetValue(qid, out var list))
                index._byQuestion[qid] = list = new List<TextbookEvidence>();
            list.Add(ev);
            index.Count++;
        }
        return index;
    }

    public static string Fingerprint(Question question) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(string.Join('\u001e',
            question.Prompt, string.Join('\u001f', question.Options), question.Kind,
            question.SourceAnswer?.ToString(CultureInfo.InvariantCulture) ?? "",
            string.Join(",", (question.SourceAnswerIndices ?? []).Select(i => i.ToString(CultureInfo.InvariantCulture))),
            question.AnswerText ?? ""))));

    public IReadOnlyList<TextbookEvidence> For(Question question)
    {
        var links = For(question.Id);
        if (question.SourceAnswer is null || links.Count == 0) return [];
        var fingerprint = Fingerprint(question);
        return links.All(link => !link.AutomaticCandidate && link.QuestionHash == fingerprint &&
            (question.CatalogEditionID is null || question.CatalogEditionID == link.EditionId)) ? links : [];
    }

    public IReadOnlyList<TextbookEvidence> For(string questionId) =>
        _byQuestion.TryGetValue(questionId, out var list) ? list : Array.Empty<TextbookEvidence>();
}
