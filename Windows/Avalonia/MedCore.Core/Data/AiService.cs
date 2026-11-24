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

    private static string Truncate(string s) => s.Length <= 200 ? s : s[..200];
}
