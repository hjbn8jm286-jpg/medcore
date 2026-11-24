using System.Text.Json;

namespace MedCore.Core.Data;

public sealed record TextbookEvidence(
    string QuestionId, string EditionId, int Page, string Heading, string Anchor, bool Inferred)
{
    /// <summary>展示文本，与 macOS 版 KnowledgeEvidence.display 口径一致。</summary>
    public string Display => Inferred
        ? $"教材第 {Page} 页（页码为推断，待核实）"
        : $"第 {Page} 页";
}

/// <summary>题目 → 教材依据。复用 macOS 版已人工审核的 VerifiedTextbookLink 数据，
/// 不重新推算页码。</summary>
public sealed class TextbookEvidenceIndex
{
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
                e.TryGetProperty("edition", out var b) ? b.GetString() ?? "" : "",
                e.TryGetProperty("page", out var c) && c.ValueKind == JsonValueKind.Number ? c.GetInt32() : 0,
                e.TryGetProperty("heading", out var d) ? d.GetString() ?? "" : "",
                e.TryGetProperty("anchor", out var f) ? f.GetString() ?? "" : "",
                e.TryGetProperty("inferred", out var g) && g.ValueKind == JsonValueKind.True);
            if (!index._byQuestion.TryGetValue(qid, out var list))
                index._byQuestion[qid] = list = new List<TextbookEvidence>();
            list.Add(ev);
            index.Count++;
        }
        return index;
    }

    public IReadOnlyList<TextbookEvidence> For(string questionId) =>
        _byQuestion.TryGetValue(questionId, out var list) ? list : Array.Empty<TextbookEvidence>();
}
