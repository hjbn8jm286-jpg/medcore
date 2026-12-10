using System.Globalization;
using System.Security.Cryptography;
using System.Text.Json;

namespace MedCore.Core.Data;

public sealed partial class BankStore
{
    public sealed record PrivateKnowledgeDocument(string Id,string Title,string Body,string Textbook,string Chapter,
        string[] QuestionReferences,string Origin,bool IsPublic,string? EditionID);
    public readonly record struct KnowledgeImportResult(int Added,int Skipped);
    public const int MaxKnowledgeFile=10_000_000;
    const int MaxKnowledgeRows=10_000;
    static readonly JsonSerializerOptions MacKnowledgeJson=new(){PropertyNamingPolicy=JsonNamingPolicy.CamelCase};
    static readonly HashSet<string> KnowledgeFields=new(StringComparer.Ordinal) {
        "id","title","body","textbook","chapter","questionReferences","origin","isPublic","editionID","medicallyReviewed","reviewSource"
    };
    internal static bool ValidKnowledgeText(string title,string body)=>!string.IsNullOrWhiteSpace(title)&&!string.IsNullOrWhiteSpace(body)&&
        title.Length<=12_000&&body.Length<=MaxKnowledgeFile&&
        StringInfo.ParseCombiningCharacters(title).Length<=500&&StringInfo.ParseCombiningCharacters(body).Length<=100_000;
    static void CheckKnowledge(PrivateKnowledgeDocument d)
    {
        if(!ValidKnowledgeText(d.Title,d.Body)||string.IsNullOrWhiteSpace(d.Id)||d.Id.Length>256||
           d.Textbook.Length>1600||d.Chapter.Length>1600||(d.EditionID?.Length??0)>256||
           d.IsPublic||d.Origin is not ("manual" or "imported")||d.QuestionReferences.Length>1000||
           d.QuestionReferences.Any(q=>string.IsNullOrWhiteSpace(q)||q.Length>512))
            throw new InvalidDataException("Invalid private knowledge fields");
    }
    public static IReadOnlyList<PrivateKnowledgeDocument> DecodeMacPrivateKnowledge(ReadOnlyMemory<byte> utf8)
    {
        if(utf8.Length is <1 or >MaxKnowledgeFile)throw new InvalidDataException("Invalid private knowledge size");
        if(utf8.Span.StartsWith(new byte[]{239,187,191}))utf8=utf8[3..];
        using var doc=JsonDocument.Parse(utf8,new JsonDocumentOptions{MaxDepth=8});
        if(doc.RootElement.ValueKind!=JsonValueKind.Array||doc.RootElement.GetArrayLength() is <1 or >MaxKnowledgeRows)
            throw new InvalidDataException("Expected an array of private knowledge");
        var answer=new List<PrivateKnowledgeDocument>();
        foreach(var item in doc.RootElement.EnumerateArray())
        {
            if(item.ValueKind!=JsonValueKind.Object)throw new InvalidDataException("Expected a knowledge record");
            var seen=new HashSet<string>(StringComparer.Ordinal);
            foreach(var kv in item.EnumerateObject())
                if(!seen.Add(kv.Name)||!KnowledgeFields.Contains(kv.Name))throw new InvalidDataException("Ambiguous knowledge fields");
            string? S(string name)=>!item.TryGetProperty(name,out var v)||v.ValueKind==JsonValueKind.Null ? null :
                v.ValueKind==JsonValueKind.String ? v.GetString() : throw new InvalidDataException("Invalid text field");
            if(item.TryGetProperty("isPublic",out var pub)&&pub.ValueKind!=JsonValueKind.False)
                throw new InvalidDataException("Public records cannot be imported as private notes");
            string[] links=[];
            if(item.TryGetProperty("questionReferences",out var a)&&a.ValueKind!=JsonValueKind.Null)
            {
                if(a.ValueKind!=JsonValueKind.Array||a.GetArrayLength()>1000)throw new InvalidDataException("Invalid question links");
                links=a.EnumerateArray().Select(x=>x.ValueKind==JsonValueKind.String?x.GetString()!:
                    throw new InvalidDataException("Invalid question link")).ToArray();
            }
            var t=S("title")??"";var b=S("body")??"";var book=S("textbook")??"";var ch=S("chapter")??"";var edition=S("editionID");
            var supplied=S("id");
            var hash=string.IsNullOrWhiteSpace(supplied)?SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new{t,b,book,ch,edition,links})):null;
            var id=hash is not null ? new Guid(hash.AsSpan(0,16)).ToString("D").ToUpperInvariant() :
                Guid.TryParseExact(supplied,"D",out var guid)?guid.ToString("D").ToUpperInvariant():supplied!;
            var row=new PrivateKnowledgeDocument(id,t,b,book,ch,links,S("origin")??"imported",false,edition);
            CheckKnowledge(row);answer.Add(row);
        }
        return answer.AsReadOnly();
    }
    public KnowledgeImportResult ImportMacPrivateKnowledge(IReadOnlyList<PrivateKnowledgeDocument> rows)
    {
        if(rows.Count is <1 or >MaxKnowledgeRows)throw new InvalidDataException("Invalid number of private notes");
        foreach(var r in rows)CheckKnowledge(r);
        using var tx=_db.BeginTransaction();
        using var c=_db.CreateCommand();
        c.Transaction=tx;
        c.CommandText="INSERT INTO private_knowledge(id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision,edition_id) SELECT $id,$title,$body,$book,$chapter,$refs,$origin,$updated,0,1,$edition WHERE NOT EXISTS (SELECT 1 FROM private_knowledge WHERE id=$id COLLATE NOCASE) ON CONFLICT(id) DO NOTHING";
        foreach(var key in new[]{"$id","$title","$body","$book","$chapter","$refs","$origin","$updated","$edition"})c.Parameters.AddWithValue(key,"");
        var n=0;
        foreach(var row in rows)
        {
            c.Parameters["$id"].Value=row.Id;c.Parameters["$title"].Value=row.Title;c.Parameters["$body"].Value=row.Body;
            c.Parameters["$book"].Value=row.Textbook;c.Parameters["$chapter"].Value=row.Chapter;
            c.Parameters["$refs"].Value=JsonSerializer.Serialize(row.QuestionReferences);
            c.Parameters["$origin"].Value=row.Origin;c.Parameters["$updated"].Value=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()/1000.0;
            c.Parameters["$edition"].Value=(object?)row.EditionID??DBNull.Value;
            n+=c.ExecuteNonQuery();
        }
        tx.Commit();
        return new(n,rows.Count-n);
    }
    public byte[] ExportMacPrivateKnowledge()
    {
        using var c=_db.CreateCommand();
        c.CommandText="SELECT id,title,body,textbook,chapter,question_refs,origin,edition_id FROM private_knowledge WHERE deleted=0 ORDER BY id LIMIT 10001";
        using var r=c.ExecuteReader();
        using var data=new MemoryStream();
        using(var writer=new Utf8JsonWriter(data))
        {
            writer.WriteStartArray();int count=0;
            while(r.Read())
            {
                var row=new PrivateKnowledgeDocument(r.GetString(0),r.GetString(1),r.GetString(2),r.GetString(3),r.GetString(4),
                    JsonSerializer.Deserialize<string[]>(r.GetString(5))??[],r.GetString(6),false,r.IsDBNull(7)?null:r.GetString(7));
                CheckKnowledge(row);
                JsonSerializer.Serialize(writer,row,MacKnowledgeJson);writer.Flush();
                if(++count>MaxKnowledgeRows||data.Length>=MaxKnowledgeFile)throw new InvalidDataException("Knowledge export exceeds private file limit");
            }
            writer.WriteEndArray();writer.Flush();
        }
        return data.ToArray();
    }
}
