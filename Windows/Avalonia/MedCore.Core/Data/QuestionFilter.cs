using MedCore.Core.Models;

namespace MedCore.Core.Data;

/// <summary>题库筛选与搜索。与 macOS 版题库浏览的筛选维度对齐：
/// 教材、章节、题型、难度、关键词。</summary>
public sealed record QuestionFilter(
    string? Textbook = null,
    string? Chapter = null,
    string? Kind = null,
    int? MinDifficulty = null,
    string? Query = null)
{
    public static readonly QuestionFilter All = new();

    public bool Matches(Question q)
    {
        if (Textbook is not null && q.Textbook != Textbook) return false;
        if (Chapter is not null && q.Chapter != Chapter) return false;
        if (Kind is not null && q.Kind != Kind) return false;
        if (MinDifficulty is int d && q.Difficulty < d) return false;
        if (!string.IsNullOrWhiteSpace(Query))
        {
            var t = Query.Trim();
            if (q.Prompt.Contains(t, StringComparison.OrdinalIgnoreCase) is false &&
                q.Explanation.Contains(t, StringComparison.OrdinalIgnoreCase) is false &&
                q.Knowledge.Contains(t, StringComparison.OrdinalIgnoreCase) is false &&
                q.Options.Any(o => o.Contains(t, StringComparison.OrdinalIgnoreCase)) is false)
                return false;
        }
        return true;
    }

    public IEnumerable<Question> Apply(IEnumerable<Question> source) => source.Where(Matches);
}

/// <summary>macOS 版一致的五级难度命名。</summary>
public static class IntelliLevel
{
    public static string Name(int level) => level switch
    {
        1 => "L1 · 基础记忆",
        2 => "L2 · 概念理解",
        3 => "L3 · 情境应用",
        4 => "L4 · 综合分析",
        5 => "L5 · 拓展推理",
        _ => $"L{level}"
    };

    /// <summary>由题干长度、选项数、题型给出初始难度，规则与 macOS 侧同源思路。</summary>
    public static int Estimate(Question q)
    {
        var score = q.Kind switch
        {
            "判断" => 1,
            "单选" => 2,
            "多选" => 3,
            "填空" => 2,
            "名词解释" => 2,
            "配伍" => 3,
            "简答" => 4,
            "论述" => 5,
            _ => 2
        };
        if (q.Options.Count >= 4) score = Math.Min(5, score + 1);
        if (q.Prompt.Length > 60) score = Math.Min(5, score + 1);
        return Math.Max(1, Math.Min(5, score));
    }
}
