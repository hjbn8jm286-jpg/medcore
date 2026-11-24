using MedCore.Core.Models;

namespace MedCore.Core.Algorithms;

public sealed record DuplicatePair(Question A, Question B, double Similarity, string Reason);

/// <summary>智能去重。与 macOS 版 SmartDedup 同思路：
/// 先用内容哈希判完全相同，再用规范化编辑距离判近似重复。</summary>
public static class SmartDedup
{
    /// <summary>近似重复阈值。低于此值不算重复。</summary>
    public const double DefaultThreshold = 0.86;

    public static IReadOnlyList<DuplicatePair> FindDuplicates(IEnumerable<Question> questions,
                                                              double threshold = DefaultThreshold)
    {
        var list = questions.ToList();
        var result = new List<DuplicatePair>();
        var byHash = new Dictionary<string, Question>(StringComparer.Ordinal);

        foreach (var q in list)
        {
            if (byHash.TryGetValue(q.ContentHash, out var first))
            {
                result.Add(new DuplicatePair(first, q, 1.0, "内容哈希完全相同"));
            }
            else
            {
                byHash[q.ContentHash] = q;
            }
        }

        var seen = new HashSet<(string, string)>();
        for (var i = 0; i < list.Count; i++)
        {
            for (var j = i + 1; j < list.Count; j++)
            {
                var a = list[i];
                var b = list[j];
                if (a.ContentHash == b.ContentHash) continue;
                if (a.Kind != b.Kind) continue;
                var sim = Similarity(a.Prompt, b.Prompt);
                if (sim < threshold) continue;
                var key = (a.Id, b.Id);
                if (!seen.Add(key)) continue;
                result.Add(new DuplicatePair(a, b, sim, $"题干相似度 {sim:P0}"));
            }
        }
        return result;
    }

    /// <summary>规范化后的相似度（1 - 归一化编辑距离）。</summary>
    public static double Similarity(string a, string b)
    {
        var x = Normalize(a);
        var y = Normalize(b);
        if (x.Length == 0 && y.Length == 0) return 1;
        var max = Math.Max(x.Length, y.Length);
        if (max == 0) return 1;
        return 1.0 - (double)Distance(x, y) / max;
    }

    private static string Normalize(string s)
    {
        var t = s.Normalize(System.Text.NormalizationForm.FormKC);
        return new string(t.Where(c => !char.IsWhiteSpace(c) && !char.IsPunctuation(c)).ToArray()).ToLowerInvariant();
    }

    /// <summary>Levenshtein 距离，两行滚动数组实现。</summary>
    private static int Distance(string a, string b)
    {
        if (a.Length == 0) return b.Length;
        if (b.Length == 0) return a.Length;
        var prev = new int[b.Length + 1];
        var cur = new int[b.Length + 1];
        for (var j = 0; j <= b.Length; j++) prev[j] = j;
        for (var i = 1; i <= a.Length; i++)
        {
            cur[0] = i;
            for (var j = 1; j <= b.Length; j++)
            {
                var cost = a[i - 1] == b[j - 1] ? 0 : 1;
                cur[j] = Math.Min(Math.Min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
            }
            (prev, cur) = (cur, prev);
        }
        return prev[b.Length];
    }
}
