using MedCore.Core.Models;

namespace MedCore.Core.Data;

public sealed record ChapterStat(string Textbook, string Chapter, int Attempted, int Correct)
{
    public double Accuracy => Attempted == 0 ? 0 : (double)Correct / Attempted;
}

public sealed record OverallStat(int Attempted, int Correct, int MistakeCount, int FavoriteCount, int QuestionTotal)
{
    public double Accuracy => Attempted == 0 ? 0 : (double)Correct / Attempted;
}

/// <summary>学习统计。数据来自 attempts / mistakes / annotations，与 macOS 版同源。</summary>
public sealed class StatsService
{
    private readonly BankStore _store;

    public StatsService(BankStore store) => _store = store;

    public OverallStat Overall(IReadOnlyList<Question> bank)
    {
        var (correct, attempted) = _store.Stats();
        return new OverallStat(attempted, correct, _store.MistakeIds().Count,
                               _store.FavoriteIds().Count, bank.Count);
    }

    /// <summary>按章节统计正确率，用于找出薄弱章节。</summary>
    public IReadOnlyList<ChapterStat> ByChapter(IReadOnlyList<Question> bank)
    {
        var rows = _store.AttemptRows();
        var byId = bank.ToDictionary(q => q.Id, q => q, StringComparer.Ordinal);
        var groups = new Dictionary<(string, string), (int Attempted, int Correct)>();

        foreach (var (questionId, correct) in rows)
        {
            if (!byId.TryGetValue(questionId, out var q)) continue;
            var key = (q.Textbook, q.Chapter);
            groups.TryGetValue(key, out var cur);
            groups[key] = (cur.Attempted + 1, cur.Correct + (correct ? 1 : 0));
        }

        return groups
            .Select(kv => new ChapterStat(kv.Key.Item1, kv.Key.Item2, kv.Value.Attempted, kv.Value.Correct))
            .OrderBy(s => s.Accuracy)
            .ToList();
    }
}
