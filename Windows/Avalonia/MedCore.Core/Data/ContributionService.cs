using System.Net.Http.Json;
using System.Text.Json;
using MedCore.Core.Models;

namespace MedCore.Core.Data;

public sealed record ContributionItem(string Id, string State, string? Reason, string Title);

/// <summary>
/// 社区投稿。严格按现有生产后端校验规则构造请求，不改服务端：
///   POST /v1/contributions        {rights:true, kind, content, source}
///   GET  /v1/contributions/mine
/// kind=question 时 content 允许的键：
///   textbook chapter catalogEditionID prompt options answer explanation kind
///   answerIndices scoringPoints answerText knowledge difficulty
/// kind=knowledge 时 content 必须是 {textbook,chapter,title,body}
/// source 为来源与授权说明，1–4000 字符。
/// </summary>
public sealed class ContributionService
{
    private readonly HttpClient _http;
    public ContributionService(string baseUrl = AccountService.DefaultBaseUrl)
        => _http = new HttpClient { BaseAddress = new Uri(baseUrl), Timeout = TimeSpan.FromSeconds(40) };

    public sealed record SubmitResult(string Id, string State);

    public async Task<SubmitResult> SubmitQuestionAsync(string token, Question q, string source,
                                                        CancellationToken ct = default)
    {
        var content = new Dictionary<string, object?>
        {
            ["textbook"] = q.Textbook,
            ["chapter"] = q.Chapter,
            ["prompt"] = q.Prompt,
            ["options"] = q.Options,
            ["answer"] = q.AnswerIndices.Count > 0 ? q.AnswerIndices[0] : -1,
            ["explanation"] = q.Explanation,
            ["kind"] = q.Kind,
            ["difficulty"] = Math.Clamp(q.Difficulty, 1, 5)
        };
        if (q.AnswerIndices.Count > 0) content["answerIndices"] = q.AnswerIndices;
        if (!string.IsNullOrWhiteSpace(q.Knowledge)) content["knowledge"] = q.Knowledge;
        if (!string.IsNullOrWhiteSpace(q.AnswerText)) content["answerText"] = q.AnswerText;
        if (!string.IsNullOrWhiteSpace(q.CatalogEditionID)) content["catalogEditionID"] = q.CatalogEditionID;

        return await Post(token, new { rights = true, kind = "question", content, source }, ct);
    }

    public async Task<SubmitResult> SubmitKnowledgeAsync(string token, string textbook, string chapter,
                                                         string title, string body, string source,
                                                         CancellationToken ct = default)
    {
        var content = new Dictionary<string, object?>
        {
            ["textbook"] = textbook, ["chapter"] = chapter, ["title"] = title, ["body"] = body
        };
        return await Post(token, new { rights = true, kind = "knowledge", content, source }, ct);
    }

    private async Task<SubmitResult> Post(string token, object body, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/contributions")
        { Content = JsonContent.Create(body) };
        req.Headers.Authorization = new("Bearer", token);
        var resp = await _http.SendAsync(req, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException(resp.StatusCode == System.Net.HttpStatusCode.Conflict
                ? "该内容已存在或已通过审核，请勿重复投稿。"
                : $"投稿失败：HTTP {(int)resp.StatusCode} {Truncate(text)}");
        using var doc = JsonDocument.Parse(text);
        var id = doc.RootElement.TryGetProperty("id", out var i) ? i.GetString() ?? "" : "";
        var state = doc.RootElement.TryGetProperty("state", out var s) ? s.GetString() ?? "" : "";
        return new SubmitResult(id, state);
    }

    public async Task<IReadOnlyList<ContributionItem>> MineAsync(string token, CancellationToken ct = default)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get, "/v1/contributions/mine");
        req.Headers.Authorization = new("Bearer", token);
        var resp = await _http.SendAsync(req, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"获取投稿列表失败：HTTP {(int)resp.StatusCode}");

        using var doc = JsonDocument.Parse(text);
        var list = new List<ContributionItem>();
        foreach (var e in doc.RootElement.EnumerateArray())
        {
            list.Add(new ContributionItem(
                e.TryGetProperty("id", out var i) ? i.GetString() ?? "" : "",
                e.TryGetProperty("state", out var s) ? s.GetString() ?? "" : "",
                e.TryGetProperty("reason", out var r) ? r.GetString() : null,
                e.TryGetProperty("title", out var t) ? t.GetString() ?? "" : ""));
        }
        return list;
    }

    /// <summary>把服务端状态码转成中文。</summary>
    public static string StateLabel(string state) => state switch
    {
        "pending" => "待人工审核",
        "approved" => "已通过",
        "rejected" => "未通过",
        "published" => "已发布",
        _ => state
    };

    private static string Truncate(string s) => s.Length <= 160 ? s : s[..160];
}
