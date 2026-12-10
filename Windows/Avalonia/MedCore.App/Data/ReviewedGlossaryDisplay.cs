using System.Security.Cryptography;
using System.Text.Json;
using MedCore.Core.Models;

namespace MedCore.App.Data;

internal static class ReviewedGlossaryDisplay
{
    private sealed record Item(string Prompt, string[] Options, string Explanation, string[] Translation, string[] References);
    private sealed record Glossary(string Reference, Dictionary<string,string> Terms);
    private static readonly Lazy<Dictionary<string,Item[]>> Translations = new(() =>
        Read<Dictionary<string,Item[]>>("QuestionTranslations.json", "8b43d5fda62e6490111dd2ca80d40e9cb05a52e0424f1376b8c50ccf563208be") ?? new());
    private static readonly Lazy<Dictionary<string,Glossary>> Glossaries = new(() =>
        Read<Dictionary<string,Glossary>>("MedicalTerms.json", "9aa749ae693c7fa0e2a79d390f0bc2eb3fd3a88b15f0c63ceac83de026ee2456") ?? new());

    internal static T? Read<T>(string name, string approvedHash)
    {
        try
        {
            var info = new FileInfo(Path.Combine(AppContext.BaseDirectory, "Assets", name));
            if (!info.Exists || info.Length > 8_000_000) return default;
            var bytes = File.ReadAllBytes(info.FullName);
            if (Convert.ToHexStringLower(SHA256.HashData(bytes)) != approvedHash) return default;
            return JsonSerializer.Deserialize<T>(bytes, new JsonSerializerOptions {PropertyNameCaseInsensitive = true});
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            return default;
        }
    }

    internal static Func<string,string> For(Question q, string language)
    {
        static string Original(string value) => value;
        if (!Translations.Value.TryGetValue(language, out var entries) || !Glossaries.Value.TryGetValue(language, out var glossary))
            return Original;
        var entry = entries.FirstOrDefault(row => row.Prompt == q.Prompt && row.Explanation == q.Explanation && row.Options.SequenceEqual(q.Options));
        if (entry is null || entry.Translation.Length != entry.Options.Length + 2 || entry.References.Length == 0 ||
            entry.References.Any(link => !Uri.TryCreate(link, UriKind.Absolute, out var uri) || uri.Scheme != "https")) return Original;
        var pairs = new[] {entry.Prompt}.Concat(entry.Options).Append(entry.Explanation).Zip(entry.Translation).ToArray();
        return source =>
        {
            var values = pairs.Where(p => p.First == source).Select(p => p.Second).Distinct(StringComparer.Ordinal).ToArray();
            if (values.Length != 1 || string.IsNullOrEmpty(values[0])) return source;
            var value = values[0];
            return glossary.Terms.Any(term => term.Key.Length > 1 && source.Contains(term.Key, StringComparison.Ordinal) &&
                !value.Contains(term.Value, StringComparison.OrdinalIgnoreCase)) ? source : value;
        };
    }
}
