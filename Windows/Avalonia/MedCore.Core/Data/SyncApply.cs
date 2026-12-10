using System.Text;
using System.Text.Json;

namespace MedCore.Core.Data;

/// <summary>
/// 把云端记录写回本地库。这是「换机器登录后数据复原」的关键一步：
/// 之前 PullAsync 只统计条数，没有落库，所以新机器拉取后本地仍为空。
/// 支持实体：annotation / mistake / privateQuestion / attempt / privateKnowledge。
/// 同一 (entity,id) 出现多次时按 syncVersion 升序应用，最终状态与云端一致。
/// payload 为 base64(JSON)，字段名兼容 macOS 与 Windows 两侧的写法。
/// </summary>
public static class SyncApply
{
    public sealed record Applied(int Annotations, int Mistakes, int PrivateQuestions, int Attempts,
                                 int PrivateKnowledge, int Skipped, int Deleted)
    {
        public string Describe() =>
            $"收藏/笔记 {Annotations}，错题 {Mistakes}，私人题 {PrivateQuestions}，" +
            $"作答 {Attempts}，私人知识点 {PrivateKnowledge}，删除 {Deleted}" +
            (Skipped > 0 ? $"，跳过不支持 {Skipped}" : "");
    }

    public static Applied Apply(BankStore store, IEnumerable<JsonElement> records)
    {
        // 计数口径：按每条记录最终是否为「存活」统计，不重复计历史版本。
        var finalState = new Dictionary<(string Entity, string Id), bool>();
        var skipped = 0;

        var ordered = records
            .Select(e => new
            {
                Entity = Str(e, "entity") ?? "",
                Id = Str(e, "id") ?? "",
                Deleted = e.TryGetProperty("isDeleted", out var d) && d.ValueKind == JsonValueKind.True,
                Version = e.TryGetProperty("syncVersion", out var v) && v.ValueKind == JsonValueKind.Number
                          ? v.GetInt32() : 0,
                Payload = Str(e, "payload") ?? ""
            })
            .Where(r => r.Id.Length > 0)
            .OrderBy(r => r.Version)
            .ToList();

        foreach (var r in ordered)
        {
            var json = Decode(r.Payload);
            switch (r.Entity)
            {
                case "annotation":
                    if (r.Deleted) { store.ApplyDeletedAnnotation(r.Id); finalState[("annotation", r.Id)] = false; }
                    else
                    {
                        if (!TryParseAnnotation(json, r.Id, out var value)) { skipped++; break; }
                        store.ApplyAnnotation(r.Id, value.Note, value.Favorite, value.Mastered);
                        finalState[("annotation", r.Id)] = true;
                    }
                    break;
                case "mistake":
                    if (r.Deleted) { store.ApplyDeletedMistake(r.Id); finalState[("mistake", r.Id)] = false; }
                    else { store.ApplyMistake(r.Id, NumFrom(json, "updated") ?? Now()); finalState[("mistake", r.Id)] = true; }
                    break;
                case "privateQuestion":
                    if (r.Deleted) { store.ApplyDeletedPrivateQuestion(r.Id); finalState[("privateQuestion", r.Id)] = false; }
                    else if (TryParsePrivateQuestion(json, out var q)) { store.Private.AddRows([q]); finalState[("privateQuestion", r.Id)] = true; }
                    else skipped++;
                    break;
                case "attempt":
                    if (r.Deleted) { store.ApplyDeletedAttempt(r.Id); finalState[("attempt", r.Id)] = false; }
                    else { store.ApplyAttempt(r.Id, json); finalState[("attempt", r.Id)] = true; }
                    break;
                case "privateKnowledge":
                    if (r.Deleted) { store.ApplyDeletedPrivateKnowledge(r.Id); finalState[("privateKnowledge", r.Id)] = false; }
                    else if (TryParsePrivateKnowledge(json, out var k)) { store.ApplyPrivateKnowledge(k); finalState[("privateKnowledge", r.Id)] = true; }
                    else skipped++;
                    break;
                default:
                    skipped++;
                    break;
            }
        }
        int Count(string entity) => finalState.Count(kv => kv.Key.Entity == entity && kv.Value);
        var deletedCount = finalState.Count(kv => !kv.Value);
        return new Applied(Count("annotation"), Count("mistake"), Count("privateQuestion"),
                           Count("attempt"), Count("privateKnowledge"), skipped, deletedCount);
    }

    private static double Now() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;

    private static string Decode(string base64)
    {
        try { return Encoding.UTF8.GetString(Convert.FromBase64String(base64)); }
        catch { return "{}"; }
    }

    private static bool TryParseAnnotation(string json, string id, out (string Note, bool Favorite, bool Mastered) result)
    {
        result = default;
        try
        {
            using var document = JsonDocument.Parse(json);
            var row = document.RootElement;
            if (row.ValueKind != JsonValueKind.Object) return false;
            if (row.TryGetProperty("schemaVersion", out var version))
            {
                if (version.ValueKind != JsonValueKind.Number || !version.TryGetInt32(out var n) || n != 1 ||
                    !row.TryGetProperty("values", out var values) || values.ValueKind != JsonValueKind.Object ||
                    Str(values, "question_id") != id || Str(values, "note") is not { } note ||
                    Str(values, "favorite") is not ("0" or "1") || Str(values, "mastered") is not ("0" or "1")) return false;
                result = (note, Str(values, "favorite") == "1", Str(values, "mastered") == "1");
                return true;
            }
            if (Str(row, "note") is not { } legacyNote ||
                !TryLegacyFlag(row, "favorite", out bool favorite) || !TryLegacyFlag(row, "mastered", out bool mastered)) return false;
            result = (legacyNote, favorite, mastered);
            return true;
        }
        catch (JsonException) { return false; }
    }

    private static bool TryParsePrivateQuestion(string json, out QuestionExchange.Row row)
    {
        row = default!;
        try
        {
            var value = JsonSerializer.Deserialize<QuestionExchange.Row>(json, QuestionExchange.Options);
            if (value is null || !value.Valid()) return false;
            row = value;
            return true;
        }
        catch (JsonException) { return false; }
    }

    private static bool TryParsePrivateKnowledge(string json, out PrivateKnowledgeRow row)
    {
        row = default!;
        try
        {
            using var d = JsonDocument.Parse(json);
            var r = d.RootElement;
            var title = Str(r, "title") ?? Str(r, "name") ?? "";
            var body = Str(r, "body") ?? Str(r, "text") ?? "";
            if (title.Length == 0) return false;
            row = new PrivateKnowledgeRow(Str(r, "textbook") ?? "", Str(r, "chapter") ?? "", title, body);
            return true;
        }
        catch { return false; }
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static bool TryLegacyFlag(JsonElement row, string key, out bool flag)
    {
        flag = false;
        if (!row.TryGetProperty(key, out var value)) return false;
        if (value.ValueKind is JsonValueKind.True or JsonValueKind.False)
        {
            flag = value.GetBoolean();
            return true;
        }
        if (value.ValueKind != JsonValueKind.Number || !value.TryGetInt32(out int bit) || bit is not (0 or 1)) return false;
        flag = bit == 1;
        return true;
    }

    private static double? NumFrom(string json, string name)
    {
        try
        {
            using var d = JsonDocument.Parse(json);
            return d.RootElement.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number
                ? v.GetDouble() : null;
        }
        catch { return null; }
    }
}

public sealed record PrivateQuestionRow(string Textbook, string Prompt, List<string> Options, int Answer, string Explanation);
public sealed record PrivateKnowledgeRow(string Textbook, string Chapter, string Title, string Body);
