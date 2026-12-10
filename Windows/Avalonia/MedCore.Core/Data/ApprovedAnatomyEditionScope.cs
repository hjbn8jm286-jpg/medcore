using System.Collections.Frozen;

namespace MedCore.Core.Data;

/// <summary>
/// 与 macOS 1.0.3 <c>ApprovedAnatomyEditionScope</c> 一致：这八个已核验公共包使用邵水金第六版。
/// 只用于无版次标注行的显示/筛选，绝不改写已签名内容或已声明版次。
/// </summary>
public static class ApprovedAnatomyEditionScope
{
    public const string Isbn = "9787524700302";

    private static readonly FrozenSet<string> Packages = new[]
    {
        "E1CB0001-0000-4000-8000-000000000001",
        "E1CB0002-0000-4000-8000-000000000011",
        "E1CB0002-0000-4000-8000-000000000012",
        "E1CB0002-0000-4000-8000-000000000014",
        "E1CB0010-0000-4000-8000-000000000011",
        "E1CB0010-0000-4000-8000-000000000012",
        "E1CB0021-0000-4000-8000-000000000001",
        "F1CB0001-0000-4000-8000-000000000701",
    }.ToFrozenSet(StringComparer.Ordinal);

    public static string? Resolve(string? declared, string? packageId, bool developmentOnly)
    {
        if (!string.IsNullOrEmpty(declared)) return declared;
        if (!developmentOnly && packageId is not null && Packages.Contains(packageId)) return Isbn;
        return null;
    }
}
