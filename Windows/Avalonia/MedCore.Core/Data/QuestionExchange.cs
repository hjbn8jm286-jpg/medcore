using System.Text.Json;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

/// <summary>导入导出。格式与 macOS 版 JSON 交换一致：题目数组，
/// 字段含 textbook/prompt/options/answer/explanation 等。</summary>
public static class QuestionExchange
{
    private static readonly JsonSerializerOptions Options = new()
    {
        WriteIndented = true,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    public static string Export(IEnumerable<Question> questions)
    {
        var rows = questions.Select(q => new
        {
            textbook = q.Textbook,
            chapter = q.Chapter,
            knowledge = q.Knowledge,
            kind = q.Kind,
            prompt = q.Prompt,
            options = q.Options,
            answer = q.AnswerIndices.Count > 0 ? q.AnswerIndices[0] : -1,
            answerIndices = q.AnswerIndices,
            answerText = q.AnswerText,
            explanation = q.Explanation,
            difficulty = q.Difficulty,
            catalogEditionID = q.CatalogEditionID
        });
        return JsonSerializer.Serialize(rows, Options);
    }

    public sealed record ImportResult(int Inserted, int Skipped, int Invalid);

    public static ImportResult Import(string json, PrivateBank bank)
    {
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array)
            throw new FormatException("导入失败：顶层必须是题目数组。");

        int inserted = 0, skipped = 0, invalid = 0;
        foreach (var e in doc.RootElement.EnumerateArray())
        {
            try
            {
                var textbook = Str(e, "textbook");
                var prompt = Str(e, "prompt");
                if (string.IsNullOrWhiteSpace(textbook) || string.IsNullOrWhiteSpace(prompt)) { invalid++; continue; }
                var options = Arr(e, "options");
                if (options.Count < 2) { invalid++; continue; }
                var answer = e.TryGetProperty("answer", out var a) && a.ValueKind == JsonValueKind.Number
                    ? a.GetInt32() : -1;
                if (answer < 0 || answer >= options.Count) { invalid++; continue; }
                var explanation = Str(e, "explanation") ?? "";
                if (bank.Add(textbook, prompt, options, answer, explanation)) inserted++;
                else skipped++;
            }
            catch { invalid++; }
        }
        return new ImportResult(inserted, skipped, invalid);
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static IReadOnlyList<string> Arr(JsonElement e, string name)
    {
        if (!e.TryGetProperty(name, out var v) || v.ValueKind != JsonValueKind.Array) return Array.Empty<string>();
        return v.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String)
                .Select(x => x.GetString()!).ToList();
    }
}
