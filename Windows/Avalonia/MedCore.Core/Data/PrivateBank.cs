using MedCore.Core.Models;

namespace MedCore.Core.Data;

/// <summary>私人题库。表结构与 macOS <c>private_questions</c> 一致，
/// 以 (textbook, stem_hash) 唯一约束做去重。</summary>
public sealed class PrivateBank
{
    private readonly Microsoft.Data.Sqlite.SqliteConnection _db;

    public PrivateBank(Microsoft.Data.Sqlite.SqliteConnection db) => _db = db;

    public IReadOnlyList<Question> All()
    {
        var list = new List<Question>();
        using var cmd = _db.CreateCommand();
        cmd.CommandText = """
            SELECT id,textbook,prompt,options,answer,explanation,payload
            FROM private_questions ORDER BY id DESC
            """;
        using var r = cmd.ExecuteReader();
        while (r.Read())
        {
            if (!r.IsDBNull(6))
            {
                // Older stores may contain partial payloads. Their relational columns remain readable.
                try
                {
                    var row = System.Text.Json.JsonSerializer.Deserialize<QuestionExchange.Row>(r.GetString(6), QuestionExchange.Options);
                    if (row is not null && row.Valid())
                    {
                        list.Add(row.ToQuestion("private:" + r.GetInt64(0)));
                        continue;
                    }
                }
                catch (System.Text.Json.JsonException) { }
            }
            list.Add(new Question
            {
                Id = "private:" + r.GetInt64(0),
                Textbook = r.GetString(1),
                Prompt = r.GetString(2),
                Options = System.Text.Json.JsonSerializer.Deserialize<List<string>>(r.GetString(3)) ?? new(),
                AnswerIndices = new[] { r.GetInt32(4) },
                Explanation = r.GetString(5),
                Kind = "单选"
            });
        }
        return list;
    }

    /// <summary>新增私人题。重复题（同教材同 stem_hash）返回 false。</summary>
    public bool Add(string textbook, string prompt, IReadOnlyList<string> options, int answer, string explanation)
    {
        var q = new Question
        {
            Id = "tmp", Textbook = textbook, Prompt = prompt,
            Options = options, AnswerIndices = new[] { answer }, Explanation = explanation
        };
        return AddRows([QuestionExchange.Row.From(q)]) != 0;
    }

    internal int AddRows(IReadOnlyList<QuestionExchange.Row> rows)
    {
        using var transaction = _db.BeginTransaction();
        using var cmd = _db.CreateCommand();
        cmd.Transaction = transaction;
        cmd.CommandText = """
            INSERT INTO private_questions(textbook,prompt,options,answer,explanation,stem_hash,payload)
            VALUES($t,$p,$o,$a,$e,$h,$payload)
            ON CONFLICT(textbook,stem_hash) DO NOTHING
            """;
        foreach (var name in new[] { "$t", "$p", "$o", "$a", "$e", "$h", "$payload" })
            cmd.Parameters.AddWithValue(name, "");
        int inserted = 0;
        foreach (var row in rows)
        {
            cmd.Parameters["$t"].Value = row.Textbook;
            cmd.Parameters["$p"].Value = row.Prompt;
            cmd.Parameters["$o"].Value = System.Text.Json.JsonSerializer.Serialize(row.Options);
            cmd.Parameters["$a"].Value = row.Answer;
            cmd.Parameters["$e"].Value = row.Explanation;
            cmd.Parameters["$h"].Value = row.ToQuestion("").ContentHash;
            cmd.Parameters["$payload"].Value = System.Text.Json.JsonSerializer.Serialize(row, QuestionExchange.Options);
            inserted += cmd.ExecuteNonQuery();
        }
        transaction.Commit();
        return inserted;
    }

    public bool Delete(long id)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "DELETE FROM private_questions WHERE id=$id";
        cmd.Parameters.AddWithValue("$id", id);
        return cmd.ExecuteNonQuery() > 0;
    }

    public int Count()
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT COUNT(*) FROM private_questions";
        return Convert.ToInt32(cmd.ExecuteScalar());
    }
}
