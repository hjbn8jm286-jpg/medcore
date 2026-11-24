using System.Text.Json;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

/// <summary>
/// 题库读写。数据规范与 macOS 版一致：
/// 公共题库来自已安装的包（SQLite questions 表），私人题库来自 private_questions 表。
/// </summary>
public sealed class BankStore : IDisposable
{
    private readonly Microsoft.Data.Sqlite.SqliteConnection _db;

    public string DataDirectory { get; }

    public BankStore(string dataDirectory)
    {
        DataDirectory = dataDirectory;
        Directory.CreateDirectory(dataDirectory);
        _db = new Microsoft.Data.Sqlite.SqliteConnection(
            new Microsoft.Data.Sqlite.SqliteConnectionStringBuilder
            {
                DataSource = Path.Combine(dataDirectory, "private-v2.sqlite"),
                Mode = Microsoft.Data.Sqlite.SqliteOpenMode.ReadWriteCreate
            }.ToString());
        _db.Open();
        Initialize();
    }

    /// <summary>建表：与 macOS v12 schema 中 Windows 端需要的部分保持一致。</summary>
    private void Initialize()
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            """
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS attempts(
            id TEXT PRIMARY KEY, question_id TEXT NOT NULL, choice INTEGER NOT NULL,
            correct INTEGER NOT NULL CHECK(correct IN (0,1)), created REAL NOT NULL,
            elapsed REAL NOT NULL DEFAULT 0 CHECK(elapsed>=0),
            response TEXT CHECK(response IS NULL OR json_valid(response)));
        CREATE TABLE IF NOT EXISTS annotations(
            question_id TEXT PRIMARY KEY, note TEXT NOT NULL DEFAULT '',
            favorite INTEGER NOT NULL DEFAULT 0 CHECK(favorite IN (0,1)),
            mastered INTEGER NOT NULL DEFAULT 0 CHECK(mastered IN (0,1)));
        CREATE TABLE IF NOT EXISTS mistakes(
            question_id TEXT PRIMARY KEY, updated REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS private_questions(
            id INTEGER PRIMARY KEY AUTOINCREMENT, textbook TEXT NOT NULL, prompt TEXT NOT NULL,
            options TEXT NOT NULL, answer INTEGER NOT NULL, explanation TEXT NOT NULL,
            stem_hash TEXT NOT NULL, payload TEXT CHECK(payload IS NULL OR json_valid(payload)),
            UNIQUE(textbook,stem_hash));
        CREATE TABLE IF NOT EXISTS question_archive(
            reference TEXT PRIMARY KEY, prompt TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS private_knowledge(
            id TEXT PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL,
            textbook TEXT NOT NULL, chapter TEXT NOT NULL,
            question_refs TEXT NOT NULL CHECK(json_valid(question_refs)),
            origin TEXT NOT NULL, updated REAL NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0 CHECK(deleted IN (0,1)),
            revision INTEGER NOT NULL DEFAULT 1, edition_id TEXT);
        CREATE TABLE IF NOT EXISTS question_level(
            stem_hash TEXT PRIMARY KEY, level INTEGER NOT NULL,
            source TEXT NOT NULL DEFAULT 'auto', updated REAL NOT NULL);
        """;
        cmd.ExecuteNonQuery();
    }

    /// <summary>加载随包发布的题库（Assets/bank.json），字段与 macOS 导出格式一致。</summary>
    public IReadOnlyList<Question> LoadBundledBank(string bankJsonPath)
    {
        if (!File.Exists(bankJsonPath)) return Array.Empty<Question>();
        using var stream = File.OpenRead(bankJsonPath);
        using var doc = JsonDocument.Parse(stream);
        var list = new List<Question>(doc.RootElement.GetArrayLength());
        foreach (var e in doc.RootElement.EnumerateArray())
        {
            list.Add(new Question
            {
                Id = Str(e, "id") ?? Guid.NewGuid().ToString("N"),
                Textbook = Str(e, "textbook") ?? "",
                Chapter = Str(e, "chapter") ?? "",
                Knowledge = Str(e, "knowledge") ?? "",
                Kind = Str(e, "kind") ?? "单选",
                Prompt = Str(e, "prompt") ?? "",
                Options = Arr(e, "options"),
                AnswerIndices = IntArr(e, "answerIndices"),
                AnswerText = Str(e, "answerText"),
                Explanation = Str(e, "explanation") ?? "",
                Difficulty = Int(e, "difficulty") ?? 3,
                CatalogEditionID = Str(e, "catalogEditionID")
            });
        }
        return list;
    }

    public void RecordAttempt(string questionId, int choice, bool correct, double elapsedSeconds = 0)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            """
            INSERT INTO attempts(id,question_id,choice,correct,created,elapsed)
            VALUES($id,$q,$c,$ok,$t,$e)
            """;
        cmd.Parameters.AddWithValue("$id", Guid.NewGuid().ToString("N"));
        cmd.Parameters.AddWithValue("$q", questionId);
        cmd.Parameters.AddWithValue("$c", choice);
        cmd.Parameters.AddWithValue("$ok", correct ? 1 : 0);
        cmd.Parameters.AddWithValue("$t", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
        cmd.Parameters.AddWithValue("$e", elapsedSeconds);
        cmd.ExecuteNonQuery();
        if (!correct) AddMistake(questionId);
    }

    private void AddMistake(string questionId)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            """
            INSERT INTO mistakes(question_id,updated) VALUES($q,$t)
            ON CONFLICT(question_id) DO UPDATE SET updated=excluded.updated
            """;
        cmd.Parameters.AddWithValue("$q", questionId);
        cmd.Parameters.AddWithValue("$t", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
        cmd.ExecuteNonQuery();
    }

    public IReadOnlySet<string> MistakeIds()
    {
        var set = new HashSet<string>(StringComparer.Ordinal);
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT question_id FROM mistakes";
        using var r = cmd.ExecuteReader();
        while (r.Read()) set.Add(r.GetString(0));
        return set;
    }

    public (int Correct, int Attempted) Stats()
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT COALESCE(SUM(correct),0), COUNT(*) FROM attempts";
        using var r = cmd.ExecuteReader();
        return r.Read() ? (r.GetInt32(0), r.GetInt32(1)) : (0, 0);
    }

    /// <summary>收藏与掌握状态。与 macOS annotations 表同构。</summary>
    public (bool Favorite, bool Mastered, string Note) Annotation(string questionId)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT favorite,mastered,note FROM annotations WHERE question_id=$q";
        cmd.Parameters.AddWithValue("$q", questionId);
        using var r = cmd.ExecuteReader();
        return r.Read() ? (r.GetInt32(0) == 1, r.GetInt32(1) == 1, r.GetString(2)) : (false, false, "");
    }

    public void SetFavorite(string questionId, bool value)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            """
            INSERT INTO annotations(question_id,favorite) VALUES($q,$v)
            ON CONFLICT(question_id) DO UPDATE SET favorite=excluded.favorite
            """;
        cmd.Parameters.AddWithValue("$q", questionId);
        cmd.Parameters.AddWithValue("$v", value ? 1 : 0);
        cmd.ExecuteNonQuery();
    }

    public IReadOnlySet<string> FavoriteIds()
    {
        var set = new HashSet<string>(StringComparer.Ordinal);
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT question_id FROM annotations WHERE favorite=1";
        using var r = cmd.ExecuteReader();
        while (r.Read()) set.Add(r.GetString(0));
        return set;
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static int? Int(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetInt32() : null;

    private static IReadOnlyList<string> Arr(JsonElement e, string name)
    {
        if (!e.TryGetProperty(name, out var v) || v.ValueKind != JsonValueKind.Array)
            return Array.Empty<string>();
        return v.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String)
                .Select(x => x.GetString()!).ToList();
    }

    private static IReadOnlyList<int> IntArr(JsonElement e, string name)
    {
        if (!e.TryGetProperty(name, out var v) || v.ValueKind != JsonValueKind.Array)
            return Array.Empty<int>();
        return v.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.Number)
                .Select(x => x.GetInt32()).ToList();
    }

    /// <summary>读取已保存的难度等级；没有则返回 null，由调用方用 IntelliLevel.Estimate 估算。</summary>
    public int? LevelFor(Question q)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT level FROM question_level WHERE stem_hash=$h";
        cmd.Parameters.AddWithValue("$h", q.ContentHash);
        var v = cmd.ExecuteScalar();
        return v is null or DBNull ? null : Convert.ToInt32(v);
    }

    /// <summary>写入/覆盖难度等级。source 区分 auto（算法估算）与 manual（人工指定）。</summary>
    public void SetLevel(Question q, int level, string source = "manual")
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            "INSERT INTO question_level(stem_hash,level,source,updated) VALUES($h,$l,$s,$t) " +
            "ON CONFLICT(stem_hash) DO UPDATE SET level=excluded.level,source=excluded.source,updated=excluded.updated";
        cmd.Parameters.AddWithValue("$h", q.ContentHash);
        cmd.Parameters.AddWithValue("$l", Math.Clamp(level, 1, 5));
        cmd.Parameters.AddWithValue("$s", source);
        cmd.Parameters.AddWithValue("$t", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
        cmd.ExecuteNonQuery();
    }

    /// <summary>把算法估算结果落库（幂等，只补缺失项）。</summary>
    public int PopulateLevels(IEnumerable<Question> questions)
    {
        var written = 0;
        foreach (var q in questions)
        {
            if (LevelFor(q) is not null) continue;
            SetLevel(q, IntelliLevel.Estimate(q), "auto");
            written++;
        }
        return written;
    }

    /// <summary>全部收藏/掌握/备注记录，供同步使用。</summary>
    public IReadOnlyList<(string QuestionId, bool Favorite, bool Mastered, string Note)> AllAnnotations()
    {
        var list = new List<(string, bool, bool, string)>();
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT question_id,favorite,mastered,note FROM annotations";
        using var r = cmd.ExecuteReader();
        while (r.Read()) list.Add((r.GetString(0), r.GetInt32(1) == 1, r.GetInt32(2) == 1, r.GetString(3)));
        return list;
    }

    /// <summary>全部错题记录，供同步使用。</summary>
    public IReadOnlyList<(string QuestionId, double Updated)> AllMistakes()
    {
        var list = new List<(string, double)>();
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT question_id,updated FROM mistakes";
        using var r = cmd.ExecuteReader();
        while (r.Read()) list.Add((r.GetString(0), r.GetDouble(1)));
        return list;
    }

    /// <summary>全部作答记录（题目 ID + 是否正确），供统计使用。</summary>
    public IReadOnlyList<(string QuestionId, bool Correct)> AttemptRows()
    {
        var list = new List<(string, bool)>();
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT question_id, correct FROM attempts";
        using var r = cmd.ExecuteReader();
        while (r.Read()) list.Add((r.GetString(0), r.GetInt32(1) == 1));
        return list;
    }

    /// <summary>做过的题目 ID 集合，用于组卷时优先抽新题。</summary>
    public IReadOnlySet<string> AttemptedIds()
    {
        var set = new HashSet<string>(StringComparer.Ordinal);
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "SELECT DISTINCT question_id FROM attempts";
        using var r = cmd.ExecuteReader();
        while (r.Read()) set.Add(r.GetString(0));
        return set;
    }

    // ---------- 云端同步落库（换机复原的关键） ----------

    public void ApplyAnnotation(string questionId, string note, bool favorite, bool mastered)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            "INSERT INTO annotations(question_id,note,favorite,mastered) VALUES($q,$n,$f,$m) " +
            "ON CONFLICT(question_id) DO UPDATE SET note=excluded.note,favorite=excluded.favorite,mastered=excluded.mastered";
        cmd.Parameters.AddWithValue("$q", questionId);
        cmd.Parameters.AddWithValue("$n", note);
        cmd.Parameters.AddWithValue("$f", favorite ? 1 : 0);
        cmd.Parameters.AddWithValue("$m", mastered ? 1 : 0);
        cmd.ExecuteNonQuery();
    }

    public void ApplyDeletedAnnotation(string questionId)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "DELETE FROM annotations WHERE question_id=$q";
        cmd.Parameters.AddWithValue("$q", questionId);
        cmd.ExecuteNonQuery();
    }

    public void ApplyMistake(string questionId, double updated)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            "INSERT INTO mistakes(question_id,updated) VALUES($q,$t) " +
            "ON CONFLICT(question_id) DO UPDATE SET updated=excluded.updated";
        cmd.Parameters.AddWithValue("$q", questionId);
        cmd.Parameters.AddWithValue("$t", updated);
        cmd.ExecuteNonQuery();
    }

    public void ApplyDeletedMistake(string questionId)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "DELETE FROM mistakes WHERE question_id=$q";
        cmd.Parameters.AddWithValue("$q", questionId);
        cmd.ExecuteNonQuery();
    }

    public void ApplyPrivateQuestion(PrivateQuestionRow row)
    {
        var q = new Question
        {
            Id = "sync", Textbook = row.Textbook, Prompt = row.Prompt,
            Options = row.Options, AnswerIndices = new[] { row.Answer }, Explanation = row.Explanation
        };
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            "INSERT OR IGNORE INTO private_questions(textbook,prompt,options,answer,explanation,stem_hash) " +
            "VALUES($t,$p,$o,$a,$e,$h)";
        cmd.Parameters.AddWithValue("$t", row.Textbook);
        cmd.Parameters.AddWithValue("$p", row.Prompt);
        cmd.Parameters.AddWithValue("$o", System.Text.Json.JsonSerializer.Serialize(row.Options));
        cmd.Parameters.AddWithValue("$a", row.Answer);
        cmd.Parameters.AddWithValue("$e", row.Explanation);
        cmd.Parameters.AddWithValue("$h", q.ContentHash);
        cmd.ExecuteNonQuery();
    }

    public void ApplyDeletedPrivateQuestion(string id)
    {
        if (!id.StartsWith("private:", StringComparison.Ordinal)) return;
        if (!long.TryParse(id.AsSpan("private:".Length), out var rowid)) return;
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "DELETE FROM private_questions WHERE id=$id";
        cmd.Parameters.AddWithValue("$id", rowid);
        cmd.ExecuteNonQuery();
    }

    public void ApplyAttempt(string id, string payloadJson)
    {
        double created = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;
        try
        {
            using var d = System.Text.Json.JsonDocument.Parse(payloadJson);
            if (d.RootElement.TryGetProperty("created", out var c) && c.ValueKind == System.Text.Json.JsonValueKind.Number)
                created = c.GetDouble();
        }
        catch { }
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            "INSERT OR IGNORE INTO attempts(id,question_id,choice,correct,created,elapsed) " +
            "VALUES($id,$q,0,0,$t,0)";
        cmd.Parameters.AddWithValue("$id", id);
        cmd.Parameters.AddWithValue("$q", id);
        cmd.Parameters.AddWithValue("$t", created);
        cmd.ExecuteNonQuery();
    }

    public void ApplyDeletedAttempt(string id)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "DELETE FROM attempts WHERE id=$id";
        cmd.Parameters.AddWithValue("$id", id);
        cmd.ExecuteNonQuery();
    }

    public void ApplyPrivateKnowledge(PrivateKnowledgeRow row)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText =
            "INSERT OR REPLACE INTO private_knowledge(id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision) " +
            "VALUES($id,$ti,$b,$tb,$ch,'[]','manual',$u,0,1)";
        var id = "k_" + Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes(row.Textbook + "\u001f" + row.Title)))[..16].ToLowerInvariant();
        cmd.Parameters.AddWithValue("$id", id);
        cmd.Parameters.AddWithValue("$ti", row.Title);
        cmd.Parameters.AddWithValue("$b", row.Body);
        cmd.Parameters.AddWithValue("$tb", row.Textbook);
        cmd.Parameters.AddWithValue("$ch", row.Chapter);
        cmd.Parameters.AddWithValue("$u", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
        cmd.ExecuteNonQuery();
    }

    public void ApplyDeletedPrivateKnowledge(string id)
    {
        using var cmd = _db.CreateCommand();
        cmd.CommandText = "DELETE FROM private_knowledge WHERE id=$id";
        cmd.Parameters.AddWithValue("$id", id);
        cmd.ExecuteNonQuery();
    }

    /// <summary>私人题库访问器，共用同一连接。</summary>
    public PrivateBank Private => _private ??= new PrivateBank(_db);
    private PrivateBank? _private;

    public void Dispose() => _db.Dispose();
}
