namespace MedCore.Core.Data;

public sealed partial class BankStore
{
    public sealed record KnowledgeEdit(string Id,string Title,string Body,long Revision);
    public sealed record KnowledgeCitation(string Textbook,string Edition,string Chapter,int Page,string? QuestionId=null)
    {
        public string Label=>$"{Textbook} · ISBN {Edition}"+(Chapter.Length>0?$" · {Chapter}":"")+$" · 第 {Page} 页";
    }


    public IReadOnlyList<(string Title,string Body)> LinkedPrivateKnowledge(string id,string? edition)
    {
        using var c=_db.CreateCommand();
        c.CommandText="SELECT title,body FROM private_knowledge WHERE deleted=0 AND (edition_id IS NULL OR edition_id='' OR edition_id=$edition) AND EXISTS (SELECT 1 FROM json_each(question_refs) WHERE type='text' AND value=$id) ORDER BY updated DESC,id LIMIT 100";
        c.Parameters.AddWithValue("$id",id);
        c.Parameters.AddWithValue("$edition",edition??"");
        using var r=c.ExecuteReader();
        var rows=new List<(string Title,string Body)>();
        while(r.Read())rows.Add((r.GetString(0),r.GetString(1)));
        return rows;
    }

    public KnowledgeEdit? ReadKnowledgeEdit(string id)
    {
        using var cmd=_db.CreateCommand();
        cmd.CommandText="SELECT title,body,revision FROM private_knowledge WHERE id=$id AND deleted=0";
        cmd.Parameters.AddWithValue("$id",id);
        using var r=cmd.ExecuteReader();
        return r.Read()?new(id,r.GetString(0),r.GetString(1),r.GetInt64(2)):null;
    }

    public enum KnowledgeSaveOutcome { Saved, MissingOrChanged, Invalid }
    public readonly record struct KnowledgeSave(KnowledgeSaveOutcome Outcome,string? Id);

    // Compare revision to protect against a second window or applied sync update.
    // Edit only the text fields; retain edition, assigned chapter, origin and linked questions.
    public KnowledgeSave SaveKnowledgeEdit(KnowledgeEdit? source,string title,string body,KnowledgeCitation? citation=null)
    {
        title=title.Trim();
        if(citation is not null)
        {
            if(source is not null||citation.Edition.Length!=13||!citation.Edition.All(char.IsAsciiDigit)||
               citation.Page<1||string.IsNullOrWhiteSpace(citation.Textbook)||citation.Textbook.Length>400||
               citation.Chapter.Length>400||(citation.QuestionId?.Length??0)>512||string.IsNullOrWhiteSpace(body))
                return new(KnowledgeSaveOutcome.Invalid,null);
            body=body.TrimEnd()+"\n\n摘录来源："+citation.Label;
        }
        if(!ValidKnowledgeText(title,body))
            return new(KnowledgeSaveOutcome.Invalid,null);
        var id=source?.Id??Guid.NewGuid().ToString("D").ToUpperInvariant();
        using var cmd=_db.CreateCommand();
        cmd.CommandText=source is null
            ? "INSERT INTO private_knowledge(id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision,edition_id) VALUES($id,$title,$body,$book,$chapter,$refs,'manual',$now,0,1,$edition)"
            : "UPDATE private_knowledge SET title=$title,body=$body,updated=$now,revision=revision+1 WHERE id=$id AND deleted=0 AND revision=$revision";
        cmd.Parameters.AddWithValue("$id",id);
        cmd.Parameters.AddWithValue("$title",title);
        cmd.Parameters.AddWithValue("$body",body);
        cmd.Parameters.AddWithValue("$now",DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()/1000.0);
        if(source is not null)cmd.Parameters.AddWithValue("$revision",source.Revision);
        else
        {
            cmd.Parameters.AddWithValue("$book",citation?.Textbook??"");
            cmd.Parameters.AddWithValue("$chapter",citation?.Chapter??"");
            cmd.Parameters.AddWithValue("$refs",System.Text.Json.JsonSerializer.Serialize(citation?.QuestionId is {Length:>0} idRef?new[]{idRef}:Array.Empty<string>()));
            cmd.Parameters.AddWithValue("$edition",(object?)citation?.Edition??DBNull.Value);
        }

        var n=cmd.ExecuteNonQuery();
        return n==1?new(KnowledgeSaveOutcome.Saved,id):new(KnowledgeSaveOutcome.MissingOrChanged,null);
    }
}
