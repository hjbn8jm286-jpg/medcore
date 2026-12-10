using System.Security.Cryptography;
using System.Text.Json;
using MedCore.Core.Models;
using Microsoft.Data.Sqlite;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Crypto.Signers;

namespace MedCore.Core.Data;

public sealed record OfficialPackage(
    string PackageId,
    string Title,
    string? ChapterTitle,
    string? CatalogEditionId,
    int ContentVersion,
    int QuestionCount,
    int KnowledgeCount,
    bool DevelopmentOnly,
    bool MedicallyReviewed,
    string FileName);

public sealed record BundledKnowledge(
    string Id,
    string PackageId,
    string Title,
    string Body,
    string Chapter,
    IReadOnlyList<string> QuestionIds);

public sealed record OfficialBankLoadResult(
    IReadOnlyList<Question> Questions,
    IReadOnlyList<BundledKnowledge> Knowledge,
    IReadOnlyList<OfficialPackage> Packages);

/// <summary>
/// 加载随包发布的已签名官方题包。发布公钥钉死在代码里，取自已上架的
/// Mac MedCore 1.0.3（构建 230）二进制中的四把密钥；绝不从包内读取密钥。
/// 题号格式与教材依据一致：<c>PACKAGE-ID:行号</c>。
/// </summary>
public static class OfficialBankLoader
{
    // 四把发布公钥均钉死在代码中，取自已上架的 Mac MedCore 1.0.3（构建 230）二进制，
    // 绝不从题包目录读取。当前仓库 BundledPractice.swift 只保留了第一把；
    // 另外三把仍能验证 1.0.3 随包的 217/219/部分 220 题包。
    public static readonly byte[][] TrustedPublisherKeys =
    {
        Convert.FromBase64String("9Rx/O37N1KvPJw06jpZDRIGGhgdP2+DL9pOnpSv43zE="),
        Convert.FromBase64String("7vOd355AGWCqY0yRyWSYo6WcTLfuamUKtqmqVshQzAQ="),
        Convert.FromBase64String("R/LmZpIQ3yym5kAfecx2RwUD9Cv/lUAtkHxBwUs+xWg="),
        Convert.FromBase64String("rTVLQyMwbcSX1dGW8z9braaZTtDF/qNDXmkBOZMQuWQ="),
    };

    private sealed record DirectoryRow(string StemHash, string RawChapter, string? Chapter, string? Knowledge, int? Difficulty);
    private static readonly Dictionary<string, DirectoryRow> DirectoryRows = LoadDirectoryRows();
    private static Dictionary<string, DirectoryRow> LoadDirectoryRows()
    {
        using var stream = typeof(OfficialBankLoader).Assembly.GetManifestResourceStream("MedCore.MacQuestionDirectory.json")
            ?? throw new InvalidDataException("缺少教材章节目录。");
        return JsonSerializer.Deserialize<Dictionary<string, DirectoryRow>>(stream, new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new InvalidDataException("教材章节目录无效。");
    }

    public static OfficialBankLoadResult Load(string officialBankDirectory)
    {
        if (!Directory.Exists(officialBankDirectory))
            throw new InvalidOperationException("未找到官方题包目录 Assets/OfficialBank。");

        var manifests = Directory.GetFiles(officialBankDirectory, "*.manifest")
            .OrderBy(path => Path.GetFileName(path), StringComparer.Ordinal)
            .ToList();
        if (manifests.Count == 0)
            throw new InvalidOperationException("官方题包目录为空。");

        var questions = new List<Question>();
        var knowledge = new List<BundledKnowledge>();
        var packages = new List<OfficialPackage>();

        foreach (var manifestPath in manifests)
        {
            var basePath = Path.ChangeExtension(manifestPath, null);
            var signaturePath = basePath + ".sig";
            var sqlitePath = basePath + ".sqlite";
            if (!File.Exists(signaturePath) || !File.Exists(sqlitePath))
                throw new InvalidOperationException($"题包不完整：{Path.GetFileName(basePath)}");

            var manifestBytes = File.ReadAllBytes(manifestPath);
            var signature = File.ReadAllBytes(signaturePath);
            if (!TrustedPublisherKeys.Any(key => VerifyEd25519(key, manifestBytes, signature)))
                throw new InvalidOperationException($"题包签名无效：{Path.GetFileName(manifestPath)}");

            using var doc = JsonDocument.Parse(manifestBytes);
            var root = doc.RootElement;
            var packageId = Req(root, "packageID").ToUpperInvariant();
            var title = Req(root, "title");
            var chapterTitle = Str(root, "chapterTitle");
            var declaredEdition = EmptyToNull(Str(root, "catalogEditionID"));
            var contentVersion = root.GetProperty("contentVersion").GetInt32();
            var schemaVersion = root.GetProperty("schemaVersion").GetInt32();
            var questionCount = root.GetProperty("questionCount").GetInt32();
            var knowledgeCount = root.TryGetProperty("knowledgeCount", out var kc) ? kc.GetInt32() : 0;
            var developmentOnly = Bool(root, "developmentOnly");
            var medicallyReviewed = Bool(root, "medicallyReviewed");
            var sha256 = Req(root, "sha256").ToLowerInvariant();
            if (sha256.Length != 64 || contentVersion <= 0 || questionCount < 0 ||
                (schemaVersion != 1 && schemaVersion != 2) ||
                string.IsNullOrWhiteSpace(title) || title.StartsWith("私人 · ", StringComparison.Ordinal))
                throw new InvalidOperationException($"题包清单无效：{Path.GetFileName(manifestPath)}");

            var fileHash = Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(sqlitePath))).ToLowerInvariant();
            if (fileHash != sha256)
                throw new InvalidOperationException($"题包校验和不匹配：{Path.GetFileName(sqlitePath)}");

            var loaded = ReadSqlite(sqlitePath, packageId, declaredEdition, developmentOnly,
                Bool(root, "originDevelopmentOnly") || developmentOnly,
                string.IsNullOrEmpty(chapterTitle) ? title : $"{title} · {chapterTitle}");
            if (loaded.Questions.Count != questionCount)
                throw new InvalidOperationException($"题包题目数与清单不符：{Path.GetFileName(sqlitePath)}");

            questions.AddRange(loaded.Questions);
            knowledge.AddRange(loaded.Knowledge);
            packages.Add(new OfficialPackage(
                packageId, title, chapterTitle, declaredEdition, contentVersion,
                loaded.Questions.Count, loaded.Knowledge.Count, developmentOnly, medicallyReviewed,
                Path.GetFileName(sqlitePath)));
        }

        return new OfficialBankLoadResult(questions, knowledge, packages);
    }

    private static (List<Question> Questions, List<BundledKnowledge> Knowledge) ReadSqlite(
        string path, string packageId, string? packageEdition, bool developmentOnly, bool originDevelopmentOnly, string packageLabel)
    {
        var questions = new List<Question>();
        var knowledge = new List<BundledKnowledge>();
        var cs = new SqliteConnectionStringBuilder
        {
            DataSource = path,
            Mode = SqliteOpenMode.ReadOnly,
            Cache = SqliteCacheMode.Shared
        }.ToString();
        using var db = new SqliteConnection(cs);
        db.Open();
        using (var pragma = db.CreateCommand())
        {
            pragma.CommandText = "PRAGMA trusted_schema=OFF;";
            pragma.ExecuteNonQuery();
        }

        using (var cmd = db.CreateCommand())
        {
            cmd.CommandText = "SELECT id, textbook, prompt, options, answer, explanation, chapter, knowledge, kind, difficulty, payload, stem_hash FROM questions ORDER BY id";
            using var r = cmd.ExecuteReader();
            while (r.Read())
            {
                var rowId = r.GetInt64(0);
                var textbook = r.GetString(1);
                var prompt = r.GetString(2);
                var options = ParseOptions(r.GetString(3));
                var answer = r.GetInt32(4);
                var explanation = r.GetString(5);
                var chapter = r.GetString(6);
                var knowledgeName = r.GetString(7);
                var kind = r.GetString(8);
                var difficulty = r.GetInt32(9);
                JsonElement? payload = null;
                if (!r.IsDBNull(10))
                {
                    var raw = r.GetString(10);
                    if (!string.IsNullOrWhiteSpace(raw))
                        payload = JsonDocument.Parse(raw).RootElement.Clone();
                }

                IReadOnlyList<int> indices = Array.Empty<int>();
                string? answerText = null;
                string? declaredEdition = packageEdition;
                if (payload is { } p)
                {
                    if (p.TryGetProperty("answerIndices", out var ai) && ai.ValueKind == JsonValueKind.Array)
                        indices = ai.EnumerateArray().Select(x => x.GetInt32()).ToArray();
                    answerText = EmptyToNull(Str(p, "answerText"));
                    declaredEdition = EmptyToNull(Str(p, "catalogEditionID")) ?? packageEdition;
                    if (p.TryGetProperty("kind", out var pk) && pk.ValueKind == JsonValueKind.String)
                    {
                        var k = pk.GetString();
                        if (!string.IsNullOrEmpty(k)) kind = k;
                    }
                }
                var rowEdition = payload is { } data ? EmptyToNull(Str(data, "catalogEditionID")) : null;
                var resolvedEdition = ApprovedAnatomyEditionScope.Resolve(declaredEdition, packageId, developmentOnly);
                if (resolvedEdition is null && !developmentOnly && packageId == "E1CB0039-0000-4000-8000-000000000001")
                    resolvedEdition = "9787524703235";
                if (DirectoryRows.TryGetValue($"{packageId}:{rowId}", out var entry) &&
                    entry.StemHash == r.GetString(11) && entry.RawChapter == chapter)
                {
                    chapter = entry.Chapter ?? chapter;
                    knowledgeName = entry.Knowledge ?? knowledgeName;
                    difficulty = entry.Difficulty ?? difficulty;
                }
                var source = new ReviewedQuestionCorrections.Identity(packageId, rowId, originDevelopmentOnly, rowEdition,
                    packageLabel, kind, chapter, knowledgeName);
                var original = new ReviewedQuestionCorrections.Content(prompt, options.ToArray(), answer,
                    payload is { } content && content.TryGetProperty("answerIndices", out var arr) && arr.ValueKind == JsonValueKind.Array ? indices.ToArray() : null,
                    answerText, explanation,
                    payload is { } meta && meta.TryGetProperty("scoringPoints", out var points) && points.ValueKind == JsonValueKind.Array ? points.Deserialize<string[]>() : null,
                    payload is { } reference ? Str(reference, "sourceReference") : null);
                var reviewed = ReviewedQuestionCorrections.Apply(source, resolvedEdition, developmentOnly, original);

                questions.Add(new Question
                {
                    StoredStemHash = r.GetString(11),
                    Id = packageId + ":" + rowId.ToString(System.Globalization.CultureInfo.InvariantCulture),
                    Textbook = textbook,
                    Chapter = chapter,
                    Knowledge = knowledgeName,
                    Kind = kind,
                    Prompt = reviewed.Prompt,
                    Options = reviewed.Options,
                    AnswerIndices = reviewed.Indices ?? (reviewed.Answer >= 0 ? new[] { reviewed.Answer } : Array.Empty<int>()),
                    SourceAnswer = reviewed.Answer,
                    SourceAnswerIndices = reviewed.Indices,
                    AnswerText = reviewed.Text,
                    ScoringPoints = reviewed.ScoringPoints,
                    SourceReference = reviewed.SourceReference,
                    Explanation = reviewed.Explanation,
                    Difficulty = difficulty,
                    CatalogEditionID = resolvedEdition
                });
            }
        }

        using (var cmd = db.CreateCommand())
        {
            cmd.CommandText = "SELECT id, title, body, chapter, question_ids FROM knowledge_points";
            using var r = cmd.ExecuteReader();
            while (r.Read())
            {
                var localIds = ParseStringArray(r.IsDBNull(4) ? "[]" : r.GetString(4));
                var refs = localIds.Select(id => packageId + ":" + id).ToArray();
                knowledge.Add(new BundledKnowledge(
                    r.GetString(0), packageId, r.GetString(1), r.GetString(2), r.GetString(3), refs));
            }
        }

        return (questions, knowledge);
    }

    private static bool VerifyEd25519(byte[] publicKey, byte[] message, byte[] signature)
    {
        if (publicKey.Length != 32 || signature.Length != 64) return false;
        var signer = new Ed25519Signer();
        signer.Init(false, new Ed25519PublicKeyParameters(publicKey, 0));
        signer.BlockUpdate(message, 0, message.Length);
        return signer.VerifySignature(signature);
    }

    private static IReadOnlyList<string> ParseOptions(string json)
    {
        var list = JsonSerializer.Deserialize<List<string>>(json);
        return list ?? new List<string>();
    }

    private static IReadOnlyList<string> ParseStringArray(string json)
    {
        if (string.IsNullOrWhiteSpace(json)) return Array.Empty<string>();
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array) return Array.Empty<string>();
        return doc.RootElement.EnumerateArray()
            .Select(x => x.ValueKind == JsonValueKind.Number
                ? x.GetInt64().ToString(System.Globalization.CultureInfo.InvariantCulture)
                : x.GetString() ?? "")
            .ToArray();
    }

    private static string Req(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String
            ? v.GetString() ?? throw new InvalidOperationException("清单字段为空：" + name)
            : throw new InvalidOperationException("清单缺少字段：" + name);

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static bool Bool(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind is JsonValueKind.True or JsonValueKind.False && v.GetBoolean();

    private static string? EmptyToNull(string? s) => string.IsNullOrEmpty(s) ? null : s;
}
