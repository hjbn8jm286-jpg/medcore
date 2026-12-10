using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;

namespace MedCore.Core.Data;

public sealed record AiReply(string Content, string Model, int PromptTokens, int CompletionTokens);

/// <summary>
/// AI 辅助学习。与 macOS 版相同的接入方式：
///   POST https://api.deepseek.com/chat/completions
///   Authorization: Bearer &lt;用户自己的 Key&gt;
/// Key 只保存在本机，用户自备，不随包分发、不上传别处。
/// 发送内容仅限用户当前选中并确认的片段与问题。
/// </summary>
public sealed class AiService
{
    public const string DefaultEndpoint = "https://api.deepseek.com/chat/completions";
    public static readonly string[] Models = { "deepseek-chat", "deepseek-reasoner" };

    private readonly HttpClient _http;
    private readonly string _keyPath;

    public string? ApiKey { get; private set; }
    public string Model { get; set; } = "deepseek-chat";

    public AiService(string dataDirectory)
    {
        _keyPath = Path.Combine(dataDirectory, "ai-key.txt");
        _http = new HttpClient { Timeout = TimeSpan.FromSeconds(120) };
        if (File.Exists(_keyPath))
            ApiKey = File.ReadAllText(_keyPath).Trim();
    }

    public void SaveKey(string key)
    {
        ApiKey = key.Trim();
        if (ApiKey.Length == 0)
        {
            if (File.Exists(_keyPath)) File.Delete(_keyPath);
            return;
        }
        File.WriteAllText(_keyPath, ApiKey);
        try { File.SetUnixFileMode(_keyPath, UnixFileMode.UserRead | UnixFileMode.UserWrite); } catch { }
    }

    public bool Ready => !string.IsNullOrWhiteSpace(ApiKey);

    /// <summary>向模型提问。systemPrompt 约束回答范围，context 是用户选中的片段。</summary>
    public async Task<AiReply> AskAsync(string question, string? context = null,
                                        string systemPrompt = "你是医学学习助手。只根据用户提供的教材片段回答；" +
                                                              "片段中没有依据时明确说明「教材中未见依据」，不要编造。",
                                        CancellationToken ct = default)
    {
        if (!Ready) throw new InvalidOperationException("尚未设置 DeepSeek API Key。");

        var messages = new List<object> { new { role = "system", content = systemPrompt } };
        if (!string.IsNullOrWhiteSpace(context))
            messages.Add(new { role = "user", content = "【教材片段】\n" + context });
        messages.Add(new { role = "user", content = question });

        using var req = new HttpRequestMessage(HttpMethod.Post, DefaultEndpoint)
        {
            Content = JsonContent.Create(new { model = Model, messages, stream = false })
        };
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", ApiKey);

        var resp = await _http.SendAsync(req, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException(resp.StatusCode switch
            {
                System.Net.HttpStatusCode.Unauthorized => "API Key 无效或已过期（HTTP 401）。",
                System.Net.HttpStatusCode.PaymentRequired => "账户余额不足（HTTP 402）。",
                System.Net.HttpStatusCode.TooManyRequests => "请求过于频繁（HTTP 429），请稍后重试。",
                _ => $"请求失败：HTTP {(int)resp.StatusCode} {Truncate(text)}"
            });

        using var doc = JsonDocument.Parse(text);
        var root = doc.RootElement;
        var content = "";
        if (root.TryGetProperty("choices", out var choices) && choices.GetArrayLength() > 0)
        {
            var first = choices[0];
            if (first.TryGetProperty("message", out var msg) && msg.TryGetProperty("content", out var c))
                content = c.GetString() ?? "";
        }
        var model = root.TryGetProperty("model", out var m) ? m.GetString() ?? Model : Model;
        var pt = 0; var ctk = 0;
        if (root.TryGetProperty("usage", out var usage))
        {
            if (usage.TryGetProperty("prompt_tokens", out var p) && p.ValueKind == JsonValueKind.Number) pt = p.GetInt32();
            if (usage.TryGetProperty("completion_tokens", out var q) && q.ValueKind == JsonValueKind.Number) ctk = q.GetInt32();
        }
        return new AiReply(content.Trim(), model, pt, ctk);
    }

    // ---------------- 迁移自 macOS 的各种 AI 能力 ----------------

    /// <summary>AI 出题：根据知识点或教材片段生成一道选择题。对应 macOS KnowledgeExcerptQuizView。</summary>
    public async Task<AiReply> GenerateQuizAsync(string excerpt, string? requirement = null,
                                                 CancellationToken ct = default)
    {
        var ask = "请根据下面的教材片段出 1 道单项选择题。输出格式严格为三行：\n" +
                  "题干：...\n选项：A. ... | B. ... | C. ... | D. ...\n答案：正确选项字母 + 一句话解析\n" +
                  "只依据片段内容，不要编造片段中没有的信息。" +
                  (string.IsNullOrWhiteSpace(requirement) ? "" : "\n额外要求：" + requirement);
        return await AskAsync(ask, excerpt, "你是医学命题助手。", ct);
    }

    /// <summary>AI 解析：为一道题生成解析。对应 macOS 的解析生成/ObjectiveExplanationCache。</summary>
    public async Task<AiReply> ExplainQuestionAsync(string prompt, IReadOnlyList<string> options,
                                                    IReadOnlyList<int> answers, string? evidence = null,
                                                    CancellationToken ct = default)
    {
        var body = new System.Text.StringBuilder();
        body.AppendLine("题干：" + prompt);
        for (var i = 0; i < options.Count; i++)
            body.AppendLine($"{(char)('A' + i)}. {options[i]}");
        body.AppendLine("正确答案：" + string.Join("、", answers.Select(i => ((char)('A' + i)).ToString())));
        if (!string.IsNullOrWhiteSpace(evidence)) body.AppendLine("教材原文：" + evidence);

        return await AskAsync(
            "请输出：1) 本题考点一句话；2) 为什么正确选项对；3) 每个错误选项错在哪里。" +
            "只依据题干与教材原文，缺依据时明说。",
            body.ToString(), "你是医学教学解析助手。", ct);
    }

    /// <summary>AI 组卷建议：给出题量与考点覆盖建议。对应 macOS ExamBlueprintSuggestion。</summary>
    public async Task<AiReply> SuggestExamAsync(string textbook, string chapter, int available,
                                                CancellationToken ct = default)
    {
        var ctx = $"教材：{textbook}\n章节：{chapter}\n可选题目数：{available}";
        return await AskAsync(
            "请给出这份模拟卷的组卷建议：建议题量、各题型配比、难度分布（L1–L5 各占多少）。" +
            "输出简洁要点，不要编造不存在的题目。",
            ctx, "你是医学考试组卷顾问。", ct);
    }

    /// <summary>AI 教材章节匹配：把知识点归到教材章节。对应 macOS TextbookSelectionAIView。</summary>
    public async Task<AiReply> MatchChapterAsync(string knowledgePoint, IEnumerable<string> chapters,
                                                 CancellationToken ct = default)
    {
        var list = string.Join("\n", chapters.Take(200).Select((c, i) => $"{i + 1}. {c}"));
        return await AskAsync(
            "从下面章节列表中选出与知识点最匹配的一项，只输出：序号 + 章节名，再加一句理由。" +
            "若都不匹配，输出「无匹配章节」。",
            $"知识点：{knowledgePoint}\n\n章节列表：\n{list}", "你是教材目录匹配助手。", ct);
    }

    /// <summary>AI 审稿：评估投稿内容质量。对应 macOS ContributionAIReview。</summary>
    public async Task<AiReply> ReviewContributionAsync(string prompt, IReadOnlyList<string> options,
                                                       int answer, string explanation,
                                                       CancellationToken ct = default)
    {
        var body = new System.Text.StringBuilder();
        body.AppendLine("题干：" + prompt);
        for (var i = 0; i < options.Count; i++) body.AppendLine($"{(char)('A' + i)}. {options[i]}");
        body.AppendLine($"标注答案：{(answer >= 0 && answer < 26 ? ((char)('A' + answer)).ToString() : "无")}");
        body.AppendLine("解析：" + explanation);

        return await AskAsync(
            "作为医学编辑审核这道题，输出三点：1) 题干是否清晰无歧义；2) 答案是否正确；" +
            "3) 解析是否充分。最后给一句「建议通过 / 建议修改」。" +
            "不要给出确定的医学断言，只指出需要人工核对的地方。",
            body.ToString(), "你是医学题库编辑审核助手。", ct);
    }

    /// <summary>AI 相关证据：判断某段教材原文能否支持这道题的答案。对应 macOS RelatedEvidenceAI。</summary>
    public async Task<AiReply> CheckEvidenceAsync(string prompt, string evidence,
                                                  CancellationToken ct = default)
    {
        return await AskAsync(
            "判断「教材原文」是否足以支持这道题的答案。输出：支持 / 部分支持 / 不支持，" +
            "再用一两句说明依据原文的哪一句。找不到依据就写「原文未提及」。",
            $"题干：{prompt}\n\n教材原文：{evidence}", "你是教材依据核查助手。", ct);
    }

    private static string Truncate(string s) => s.Length <= 200 ? s : s[..200];
}
