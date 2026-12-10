using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MedCore.Core.Models;

namespace MedCore.App.Data;

/// <summary>Display-only lookup against Mac build 235's reviewed, digest-bound translations.</summary>
public static class ReviewedQuizDisplay
{
    private const string ApprovedHash = "38cb9b64d7f0a0bbe8b5f6b10927e688bdda053007af5534edd18a88b153bc45";
    private sealed record Value(string SourceDigest, string Prompt, string[] Options, string Explanation, string? AnswerText, string[] References);
    private sealed record Entry(string EditionID, string Language, string QuestionID, string QuestionFingerprint, Value Value,
        string? ContentDigest, string[]? ScoringPoints, bool? OmitsExplanation);
    private sealed record Pack(int Version, Entry[] Items);
    private static readonly Lazy<ILookup<(string, string), Entry>> Catalog = new(Load);

    private static ILookup<(string, string), Entry> Load()
    {
        var pack = ReviewedGlossaryDisplay.Read<Pack>("ReviewedQuizLocalizations.json", ApprovedHash);
        var entries = pack?.Version == 1 ? pack.Items : Array.Empty<Entry>();
        return entries.ToLookup(e => (e.QuestionID, e.Language));
    }

    private static string Hash(string text) => Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(text)));

    public static Func<string, string> For(Question question, string language)
    {
        static string Original(string value) => value;
        if (language == "zh-Hans" || question.SourceAnswer is not int answer) return Original;
        var matches = Catalog.Value[(question.Id, language)].Take(2).ToArray();
        if (matches.Length == 0) return ReviewedGlossaryDisplay.For(question, language);
        if (matches.Length != 1) return Original;
        var entry = matches[0];
        if (entry.EditionID is not ("9787524700302" or "9787524703235")) return Original;
        var fingerprint = MedCore.Core.Data.TextbookEvidenceIndex.Fingerprint(question);
        if (fingerprint != entry.QuestionFingerprint) return Original;
        if (!string.IsNullOrEmpty(question.CatalogEditionID))
        {
            if (question.CatalogEditionID != entry.EditionID) return Original;
        }
        else
        {
            var evidence = App.Evidence.For(question.Id);
            if (evidence.Count == 0 || evidence.Any(link => link.AutomaticCandidate || link.QuestionHash != fingerprint || link.EditionId != entry.EditionID)) return Original;
        }

        var v = entry.Value;
        var fields = new[] {question.Prompt}.Concat(question.Options).Append(question.Explanation).Append(question.AnswerText ?? "").ToArray();
        var digest = Hash(string.Concat(fields.Select(field => Encoding.UTF8.GetByteCount(field).ToString(CultureInfo.InvariantCulture) + ":" + field)));
        if (digest != v.SourceDigest || question.Options.Count != v.Options.Length || v.Prompt.Length == 0 ||
            (entry.OmitsExplanation == true ? v.Explanation.Length != 0 : question.Explanation.Length > 0 && v.Explanation.Length == 0) ||
            !string.IsNullOrEmpty(question.AnswerText) && string.IsNullOrEmpty(v.AnswerText) ||
            v.References.Length == 0 || v.References.Any(link => !Uri.TryCreate(link, UriKind.Absolute, out var uri) || uri.Scheme != "https"))
            return Original;

        var points = question.ScoringPoints ?? [];
        var sourceFields = fields.Concat(points).ToArray();
        if (points.Count > 0 && (entry.ScoringPoints?.Length != points.Count || entry.ContentDigest is null)) return Original;
        if (entry.ContentDigest is not null && entry.ContentDigest != Hash(fingerprint + "\u001e" + string.Join('\u001f', sourceFields.Where(x => !string.IsNullOrWhiteSpace(x)).Select(Hash))))
            return Original;
        var translated = new[] {v.Prompt}.Concat(v.Options).Append(v.Explanation).Append(v.AnswerText ?? "").Concat(entry.ScoringPoints ?? []).ToArray();
        if (sourceFields.Length != translated.Length) return Original;
        return source =>
        {
            var results = sourceFields.Zip(translated).Where(pair => pair.First == source).Select(pair => pair.Second).Distinct(StringComparer.Ordinal).Take(2).ToArray();
            return results.Length == 1 && !string.IsNullOrWhiteSpace(results[0]) && Encoding.UTF8.GetByteCount(results[0]) <= 40_000 ? results[0] : source;
        };
    }
}
