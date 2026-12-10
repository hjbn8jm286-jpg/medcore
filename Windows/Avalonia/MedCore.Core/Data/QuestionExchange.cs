using System.Text.Json;
using System.Text.Json.Serialization;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

public static class QuestionExchange
{
    internal static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web)
    {
        WriteIndented = true,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    internal sealed record Row(string Textbook, string Prompt, string[] Options, int Answer, string Explanation,
        string? Chapter, string? Knowledge, string? Kind, int? Difficulty, int[]? AnswerIndices,
        string? AnswerText, string[]? ScoringPoints, string? SourceReference, string? CatalogEditionID)
    {
        [JsonExtensionData]
        public Dictionary<string, JsonElement>? AdditionalFields { get; init; }

        internal static Row From(Question q) => new(q.Textbook, q.Prompt, q.Options.ToArray(),
            q.SourceAnswer ?? q.AnswerIndices.FirstOrDefault(-1), q.Explanation,
            q.Chapter, q.Knowledge, q.Kind, q.Difficulty,
            q.SourceAnswer.HasValue ? q.SourceAnswerIndices?.ToArray() : q.AnswerIndices.ToArray(),
            q.AnswerText, q.ScoringPoints?.ToArray(), q.SourceReference, q.CatalogEditionID)
            { AdditionalFields = q.ExchangeFields };

        internal Question ToQuestion(string id) => new()
        {
            Id = id, Textbook = Textbook, Prompt = Prompt, Options = Options, Explanation = Explanation,
            Chapter = Chapter ?? "", Knowledge = Knowledge ?? "", Kind = Kind ?? "单选", Difficulty = Difficulty ?? 1,
            SourceAnswer = Answer, SourceAnswerIndices = AnswerIndices,
            AnswerIndices = AnswerIndices ?? (Answer >= 0 ? [Answer] : []), AnswerText = AnswerText,
            ScoringPoints = ScoringPoints, SourceReference = SourceReference, CatalogEditionID = CatalogEditionID,
            ExchangeFields = AdditionalFields
        };

        internal bool Valid()
        {
            if (string.IsNullOrWhiteSpace(Textbook) || string.IsNullOrWhiteSpace(Prompt) ||
                Difficulty is < 1 or > 5 || Options is null || Explanation is null) return false;
            if (CatalogEditionID is { } edition &&
                (edition.Length is 0 or > 128 || edition != edition.Trim() || edition.Any(char.IsControl))) return false;
            var type = Kind ?? "单选";
            if (type is not ("单选" or "多选" or "判断"))
                return type is ("配伍" or "填空" or "名词解释" or "简答" or "论述") && !string.IsNullOrWhiteSpace(AnswerText);
            if (Options.Length is < 2 or > 26 || Options.Any(string.IsNullOrWhiteSpace)) return false;
            var indices = AnswerIndices ?? [Answer];
            if (indices.Length == 0) return Answer == -1;
            if (indices.Any(i => i < 0 || i >= Options.Length) || indices.Distinct().Count() != indices.Length) return false;
            return type == "多选" || (indices.Length == 1 && (type == "判断" || indices[0] == Answer));
        }
    }

    public static string Export(IEnumerable<Question> questions) => JsonSerializer.Serialize(questions.Select(Row.From), Options);

    public sealed record ImportResult(int Inserted, int Skipped, int Invalid);

    public static ImportResult Import(string json, PrivateBank bank)
    {
        if (System.Text.Encoding.UTF8.GetByteCount(json) > 64_000_000) throw new FormatException("每批最多导入 64 MB。");
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array || doc.RootElement.GetArrayLength() is 0 or > 100_000)
            throw new FormatException("每批应包含 1 到 100000 道题。");

        var accepted = new List<Row>();
        int invalid = 0;
        foreach (var item in doc.RootElement.EnumerateArray())
        {
            try
            {
                if (item.ValueKind != JsonValueKind.Object || !item.TryGetProperty("answer", out var answer) ||
                    answer.ValueKind != JsonValueKind.Number || !answer.TryGetInt32(out _) ||
                    item.Deserialize<Row>(Options) is not { } row || !row.Valid()) invalid++;
                else accepted.Add(row);
            }
            catch (JsonException) { invalid++; }
        }
        int inserted = bank.AddRows(accepted);
        return new ImportResult(inserted, accepted.Count - inserted, invalid);
    }
}
