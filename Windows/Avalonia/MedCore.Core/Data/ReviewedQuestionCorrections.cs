using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MedCore.Core.Data;

/// <summary>Apply Mac's reviewed edits only to the exact source row of a verified public package.</summary>
internal static class ReviewedQuestionCorrections
{
    internal sealed record Content(string Prompt, string[] Options, int Answer, int[]? Indices,
        string? Text, string Explanation, string[]? ScoringPoints, string? SourceReference);
    internal sealed record Identity(string Namespace, long LocalID, bool DevelopmentOnly, string? Edition,
        string Textbook, string Kind, string Chapter, string Knowledge);
    private sealed record Correction(Identity Identity, JsonObject Before, Content After, bool MatchResolvedSignedEdition = false);

    private static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull
    };
    private static readonly Dictionary<(string, long), Correction> Rows = Load();

    private static Dictionary<(string, long), Correction> Load()
    {
        using var stream = typeof(ReviewedQuestionCorrections).Assembly.GetManifestResourceStream("MedCore.ReviewedPublicCorrections.json")
            ?? throw new InvalidDataException("缺少公共题目校订资源。");
        var hash = Convert.ToHexString(SHA256.HashData(stream));
        if (!hash.Equals("39215344c41a4473767093bd871ae57a6418c11d473e25eb55029c34282f2f35", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("公共题目校订资源校验失败。");
        stream.Position = 0;
        var rows = JsonSerializer.Deserialize<Correction[]>(stream, Options) ?? throw new InvalidDataException();
        // Swift Codable treats an omitted optional value and an explicit null identically.
        foreach (var row in rows)
            foreach (var name in row.Before.Where(field => field.Value is null).Select(field => field.Key).ToArray())
                row.Before.Remove(name);
        return rows.ToDictionary(row => (row.Identity.Namespace, row.Identity.LocalID));
    }

    internal static Content Apply(Identity source, string? resolvedEdition, bool isDevelopmentPackage, Content original)
    {
        if (!Rows.TryGetValue((source.Namespace, source.LocalID), out var row)) return original;
        if (row.Identity != source)
        {
            bool approvedFallback = resolvedEdition == ApprovedAnatomyEditionScope.Isbn ||
                (source.Namespace == "E1CB0039-0000-4000-8000-000000000001" && source.LocalID == 576 && resolvedEdition == "9787524703235");
            if (source.Edition != null || isDevelopmentPackage || !approvedFallback || !row.MatchResolvedSignedEdition ||
                row.Identity != (source with { Edition = resolvedEdition })) return original;
        }
        return JsonNode.DeepEquals(JsonSerializer.SerializeToNode(original, Options), row.Before) ? row.After : original;
    }
}
