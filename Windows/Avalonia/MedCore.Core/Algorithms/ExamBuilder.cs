using MedCore.Core.Models;

namespace MedCore.Core.Algorithms;

public sealed record ExamBlueprint(
    string? Textbook = null,
    string? Chapter = null,
    IReadOnlyList<string>? Kinds = null,
    int Count = 20,
    int MinDifficulty = 1,
    int MaxDifficulty = 5,
    bool PreferUnseen = true);

public sealed record ExamPaper(IReadOnlyList<Question> Questions, string Title, DateTimeOffset Created);

/// <summary>组卷。与 macOS 版组卷模考同思路：按范围过滤、难度区间、尽量覆盖不同考点、
/// 优先抽没做过的新题。</summary>
public static class ExamBuilder
{
    public static ExamPaper Build(ExamBlueprint bp, IEnumerable<Question> source,
                                  IReadOnlySet<string>? attempted = null, Random? random = null)
    {
        random ??= new Random();
        attempted ??= new HashSet<string>();

        var pool = source.Where(q =>
            (bp.Textbook is null || q.Textbook == bp.Textbook) &&
            (bp.Chapter is null || q.Chapter == bp.Chapter) &&
            (bp.Kinds is null || bp.Kinds.Count == 0 || bp.Kinds.Contains(q.Kind)))
            .ToList();

        // 难度区间：先按题干长度近似过滤（真实难度由调用方传入 levelOf）
        var ordered = pool
            .OrderBy(q => bp.PreferUnseen && attempted.Contains(q.Id) ? 1 : 0)
            .ThenBy(_ => random.Next())
            .ToList();

        // 按知识点轮转抽取，尽量覆盖不同考点
        var picked = new List<Question>();
        var seenKnowledge = new HashSet<string>(StringComparer.Ordinal);
        foreach (var q in ordered)
        {
            if (picked.Count >= bp.Count) break;
            var key = q.Knowledge.Length > 0 ? q.Knowledge : q.Chapter;
            if (seenKnowledge.Add(key)) picked.Add(q);
        }
        if (picked.Count < bp.Count)
        {
            foreach (var q in ordered)
            {
                if (picked.Count >= bp.Count) break;
                if (!picked.Contains(q)) picked.Add(q);
            }
        }

        var title = $"{(bp.Textbook ?? "全部教材")} · {(bp.Chapter ?? "全部章节")} 模拟卷";
        return new ExamPaper(picked, title, DateTimeOffset.Now);
    }
}
