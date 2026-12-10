namespace MedCore.Core.Models;

/// <summary>与 macOS 版 <c>ExchangeQuestion</c> 对齐的题目模型。</summary>
public sealed class Question
{
    public required string Id { get; init; }
    public required string Textbook { get; init; }
    public string Chapter { get; init; } = "";
    public string Knowledge { get; init; } = "";
    public string Kind { get; init; } = "单选";
    public required string Prompt { get; init; }
    public IReadOnlyList<string> Options { get; init; } = Array.Empty<string>();
    public IReadOnlyList<int> AnswerIndices { get; init; } = Array.Empty<int>();
    public int? SourceAnswer { get; init; }
    public IReadOnlyList<int>? SourceAnswerIndices { get; init; }
    public string? AnswerText { get; init; }
    public string Explanation { get; init; } = "";
    public IReadOnlyList<string>? ScoringPoints { get; init; }
    internal Dictionary<string, System.Text.Json.JsonElement>? ExchangeFields { get; init; }
    public string? SourceReference { get; init; }
    internal string? StoredStemHash { get; init; }
    public int Difficulty { get; init; } = 3;
    public string? CatalogEditionID { get; init; }

    /// <summary>与 macOS <c>ExchangeQuestion.contentHash</c> 相同的去重键。</summary>
    public string ContentHash
    {
        get
        {
            static string Norm(string s) => s.Normalize(System.Text.NormalizationForm.FormKC).Trim();
            var parts = new List<string> { Kind ?? "单选", Norm(Prompt) };
            parts.AddRange(Options.Select(Norm).OrderBy(x => x, StringComparer.Ordinal));
            var joined = string.Concat(parts.Select(p => $"{System.Text.Encoding.UTF8.GetByteCount(p)}:{p}"));
            return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
                System.Text.Encoding.UTF8.GetBytes(joined))).ToLowerInvariant();
        }
    }

    /// <summary>客观题（单选/多选/判断）。</summary>
    public bool IsObjective => Kind is "单选" or "多选" or "判断";
}
