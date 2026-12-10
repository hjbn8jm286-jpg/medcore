using System.Text;
using System.Text.RegularExpressions;

namespace MedCore.App;

// Mirrors macOS PublicKnowledgePresentation.ordered without rewriting stored records.
internal static class LinuxKnowledgeOrder
{
    static string? Key(string value)
    {
        var normalized = string.Concat(value.Normalize(NormalizationForm.FormKC).Where(c => !char.IsWhiteSpace(c)));
        var match = Regex.Match(normalized, "^第[一二三四五六七八九十百零〇两0-9]+章");
        return match.Success ? match.Value : null;
    }
    internal static int Rank(string chapter, IReadOnlyList<string> chapters)
    {
        var key = Key(chapter);
        if (key is null) return int.MaxValue;
        for (var i = 0; i < chapters.Count; i++) if (Key(chapters[i]) == key) return i;
        var token = key[1..^1];
        if (int.TryParse(token, out var n) && n > 0) return 1000 + n;
        const string digits = "零一二三四五六七八九";
        if (token.Length == 1 && digits.IndexOf(token[0]) is > 0 and var d) return 1000 + d;
        var tens = token.Split('十');
        if (tens.Length == 2)
        {
            var first = tens[0].Length == 0 ? 1 : digits.IndexOf(tens[0][0]);
            var last = tens[1].Length == 0 ? 0 : digits.IndexOf(tens[1][0]);
            return 1000 + (first < 0 ? 1 : first) * 10 + (last < 0 ? 0 : last);
        }
        return int.MaxValue;
    }
    internal static IReadOnlyList<T> Ordered<T>(IEnumerable<T> points, Func<T,string> id,
        Func<T,string> chapter, Func<T,string?> edition, Func<T,IReadOnlyList<string>> chapters,
        IReadOnlyDictionary<string,int> ordinals)
        => points.Select((point,index) => new { Point=point, Index=index,
                Rank=Rank(chapter(point),chapters(point)),
                Original=edition(point)=="9787524703235" && ordinals.TryGetValue(id(point),out var n) ? n : int.MaxValue })
            .OrderBy(x=>x.Rank).ThenBy(x=>x.Original).ThenBy(x=>x.Index).Select(x=>x.Point).ToArray();
}
