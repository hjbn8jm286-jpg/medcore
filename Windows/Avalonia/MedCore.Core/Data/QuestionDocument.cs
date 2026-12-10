using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

/// <summary>Mac 文件工作台可编辑的题目文档模板。答案序号从 1 开始。</summary>
public static class QuestionDocument
{
    public sealed record Draft(string Json, int Count, int Invalid);

    public static string Format(IEnumerable<Question> questions, bool teacher)
    {
        var text = new StringBuilder();
        foreach (var q in questions)
        {
            text.AppendLine($"教材：{q.Textbook}").AppendLine($"题型：{q.Kind}")
                .AppendLine($"章节：{q.Chapter}").AppendLine($"知识点：{q.Knowledge}")
                .AppendLine($"难度：{q.Difficulty}").AppendLine($"题干：{q.Prompt}");
            foreach (var option in q.Options) text.AppendLine($"选项：{option}");
            if (teacher)
            {
                string answer = q.IsObjective
                    ? string.Join(",", q.AnswerIndices.Select(i => i + 1))
                    : q.AnswerText ?? "";
                text.AppendLine($"答案：{answer}").AppendLine($"解析：{q.Explanation}");
            }
            text.AppendLine("---");
        }
        return text.ToString();
    }

    public static Draft Preview(string input)
    {
        string text = input.Trim().ReplaceLineEndings("\n");
        if (text.Length == 0 || Encoding.UTF8.GetByteCount(text) > 64_000_000)
            throw new FormatException("请输入题目，每批最多 64 MB。");
        if (text.StartsWith('['))
        {
            using var doc = JsonDocument.Parse(text);
            int total = doc.RootElement.GetArrayLength(), invalid = 0;
            if (total is < 1 or > 100_000) throw new FormatException("每批应包含 1 到 100000 道题。");
            foreach (var el in doc.RootElement.EnumerateArray())
            {
                try
                {
                    if (el.ValueKind != JsonValueKind.Object || !el.TryGetProperty("answer", out var answer) ||
                        answer.ValueKind != JsonValueKind.Number || !answer.TryGetInt32(out _) ||
                        el.Deserialize<QuestionExchange.Row>(QuestionExchange.Options) is not { } row || !row.Valid()) invalid++;
                }
                catch (JsonException) { invalid++; }
            }
            if (total == invalid) throw new FormatException("没有符合题库格式的题目。");
            return new(text, total - invalid, invalid);
        }

        var rows = new List<QuestionExchange.Row>();
        foreach (var block in Regex.Split(text, @"(?m)^\s*---[ \t]*$"))
        {
            if (string.IsNullOrWhiteSpace(block)) continue;
            var items = block.TrimStart().StartsWith("教材：", StringComparison.Ordinal)
                ? new[] { block } : Regex.Split(block.Trim(), @"(?m)(?=^[ \t]*\d+[、．.][ \t]+)");
            foreach (string item in items)
            {
                if (string.IsNullOrWhiteSpace(item)) continue;
                var row = ParseBlock(item.Trim(), rows.Count + 1);
                rows.Add(row);
                if (rows.Count > 100_000) throw new FormatException("每批最多导入 100000 道题。");
            }
        }
        if (rows.Count == 0) throw new FormatException("没有识别到题目。");
        return new(JsonSerializer.Serialize(rows, QuestionExchange.Options), rows.Count, 0);
    }

    private static QuestionExchange.Row ParseBlock(string block, int number)
    {
        var fields = new Dictionary<string,string>();
        var options = new List<string>();
        string field = "";
        foreach (var raw in block.Split('\n'))
        {
            string line = raw.Trim();
            if (line.Length == 0) continue;
            var label = Regex.Match(line, @"^(教材|题型|章节|知识点|难度|题干|题目|选项|正确答案|参考答案|答案|解析)[：:]\s*(.*)$");
            if (label.Success)
            {
                field = label.Groups[1].Value switch {
                    "正确答案" or "参考答案" => "答案", "题目" => "题干", var name => name
                };
                string value = label.Groups[2].Value;
                if (field == "选项") options.Add(value);
                else fields[field] = value;
                continue;
            }
            var option = Regex.Match(line, @"^([A-Z])[.、．)）]\s*(.+)$");
            if (option.Success && option.Groups[1].Value[0] == 'A' + options.Count)
            {
                field = "选项"; options.Add(option.Groups[2].Value); continue;
            }
            if (field == "" && !fields.ContainsKey("题干"))
            {
                field = "题干"; fields[field] = Regex.Replace(line, @"^\d+[、．.]\s*", ""); continue;
            }
            if (field == "选项") options[^1] += "\n" + raw;
            else if (field is "题干" or "答案" or "解析") fields[field] += "\n" + raw;
            else throw new FormatException($"第 {number} 题有无法识别的行：{line}");
        }
        string answer = fields.GetValueOrDefault("答案", "");
        string kind = fields.GetValueOrDefault("题型", "单选");
        bool objective = kind is "单选" or "判断" or "多选";
        int[]? indices = null;
        if (objective)
        {
            var compact = Regex.Replace(answer.ToUpperInvariant(), @"[\s,，、]+", "");
            if (compact.Length == 0) indices = [];
            else if (Regex.IsMatch(compact, "^[A-Z]+$")) indices = compact.Select(c => c - 'A').ToArray();
            else indices = Regex.Split(answer.Trim(), @"[\s,，、]+").Select(v =>
                int.TryParse(v, out int n) ? n - 1 : throw new FormatException($"第 {number} 题的答案序号无效。")).ToArray();
            if (!fields.ContainsKey("题型") && indices.Length > 1) kind = "多选";
        }
        int difficulty = int.TryParse(fields.GetValueOrDefault("难度", "1"), out int level) ? level : 0;
        var row = new QuestionExchange.Row(fields.GetValueOrDefault("教材","导入复习题"), fields.GetValueOrDefault("题干",""),
            options.ToArray(), indices?.FirstOrDefault(-1) ?? -1, fields.GetValueOrDefault("解析",""),
            fields.GetValueOrDefault("章节",""), fields.GetValueOrDefault("知识点",""), kind, difficulty,
            indices, objective ? null : answer, null, null, null);
        if (!row.Valid()) throw new FormatException($"请核对第 {number} 题的题型、选项、答案和难度。");
        return row;
    }
}
