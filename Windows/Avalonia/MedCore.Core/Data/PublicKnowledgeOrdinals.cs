using System.Text.Json;

namespace MedCore.Core.Data;

/// <summary>对齐 macOS <c>PublicKnowledgePresentation.sourceOrdinals</c>（1.0.3 随包）。</summary>
public static class PublicKnowledgeOrdinals
{
    static Dictionary<string, int>? _map;

    public static IReadOnlyDictionary<string, int> Map => _map ?? (IReadOnlyDictionary<string, int>)System.Collections.ObjectModel.ReadOnlyDictionary<string, int>.Empty;

    public static IReadOnlyDictionary<string, int> Load(string officialBankDir)
    {
        if (_map is not null) return _map;
        var path = Path.Combine(officialBankDir, "PublicKnowledgeSourceOrdinals.json");
        if (!File.Exists(path))
        {
            _map = new Dictionary<string, int>(StringComparer.Ordinal);
            return _map;
        }
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
        var map = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            if (p.Value.TryGetInt32(out var n)) map[p.Name] = n;
        }
        _map = map;
        return _map;
    }

    public static IReadOnlyList<T> OrderWorkbookPoints<T>(
        IEnumerable<T> points,
        Func<T, string> id,
        Func<T, string?> editionId,
        IReadOnlyDictionary<string, int>? ordinals = null)
    {
        const string workbookEdition = "9787524703235";
        var map = ordinals ?? _map ?? (IReadOnlyDictionary<string, int>)new Dictionary<string, int>();
        return points
            .Select((p, index) =>
            {
                var edition = editionId(p);
                var original = edition == workbookEdition && map.TryGetValue(id(p), out var o) ? o : int.MaxValue;
                return (Point: p, Rank: original, Index: index);
            })
            .OrderBy(x => x.Rank)
            .ThenBy(x => x.Index)
            .Select(x => x.Point)
            .ToList();
    }
}
