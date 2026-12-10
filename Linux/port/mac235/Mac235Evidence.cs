using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;
using MedCore.Core.Data;
using MedCore.Core.Models;

namespace MedCore.App;

internal static class Mac235Evidence
{
    private const string Digest="94f395cc2f9a8c06ec1c52d0583c7cc008d52ea53cf4bb21cad3620cde9924fd";
    private sealed record Range(int Location,int Length,string Sha256);
    private sealed record Entry(string QuestionID,string QuestionHash,string Edition,int Page,
        string Heading,string Anchor,string ParagraphHash,bool PageNumberInferred,bool AutomaticCandidate,
        string? SupportNote,bool PrintPageUnconfirmed,Range[]? ReviewedKeyRanges);
    private sealed record Registry(Entry[] Links,Dictionary<string,string> Holds);

    internal static TextbookEvidenceIndex Load(IReadOnlyList<Question> questions)
    {
        using var resource=typeof(Mac235Evidence).Assembly.GetManifestResourceStream("MedCore.Mac235Evidence.json.gz")
            ?? throw new InvalidDataException("Missing reviewed textbook evidence.");
        if(Convert.ToHexStringLower(SHA256.HashData(resource))!=Digest)throw new InvalidDataException("Reviewed textbook registry digest mismatch.");
        resource.Position=0;
        using var decompressed=new GZipStream(resource,CompressionMode.Decompress);
        var registry=JsonSerializer.Deserialize<Registry>(decompressed,new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new InvalidDataException("Invalid reviewed textbook registry.");
        var source=questions.ToDictionary(q=>q.Id,StringComparer.Ordinal);
        var fingerprints=source.ToDictionary(k=>k.Key,k=>LinuxWorkbook229Evidence.Fingerprint(k.Value),StringComparer.Ordinal);
        var result=new TextbookEvidenceIndex();
        var references=new List<TextbookEvidence>(registry.Links.Length);
        foreach(var entry in registry.Links)
        {
            if(!source.TryGetValue(entry.QuestionID,out var q)||q.CatalogEditionID!=entry.Edition||
                fingerprints[entry.QuestionID]!=entry.QuestionHash || entry.AutomaticCandidate || registry.Holds.ContainsKey(q.Id))
                throw new InvalidDataException("Reviewed textbook evidence does not match its question: "+entry.QuestionID);
            var policy=Views.Linux229TextbookFigureCatalog.Policies.Single(p=>p.Isbn==entry.Edition);
            if(entry.Page<1 || entry.Page>policy.LastPage)throw new InvalidDataException("Invalid reviewed textbook page.");
            var spans=entry.ReviewedKeyRanges?.OrderBy(r=>r.Location).Select(r=>new ReviewedTextSpan(r.Location,r.Length,r.Sha256)).ToArray();
            bool unconfirmed=entry.PrintPageUnconfirmed || q.Id.StartsWith("939E32EB-6433-5B2E-BBC8-BCFA97919943:",StringComparison.Ordinal)
                || q.Id.StartsWith("E0509F04-9D32-5FBD-A554-644D51B03089:",StringComparison.Ordinal);
            references.Add(new TextbookEvidence(q.Id,entry.Edition,entry.Page,entry.Heading,entry.Anchor,entry.PageNumberInferred,
                entry.ParagraphHash,policy.TextSha,ReviewNote:entry.SupportNote,ExactSpans:spans,PrintPageUnconfirmed:unconfirmed)
                {FromVerifiedRegistry=true});
        }
        result.AddVerifiedReleaseEntries(references);
        foreach(var (id,reason) in registry.Holds)
        {
            if(!source.ContainsKey(id)||string.IsNullOrWhiteSpace(reason))throw new InvalidDataException("Unrecognized textbook evidence hold.");
            result.AddVerifiedReviewHold(id,reason);
        }
        return result;
    }
}
