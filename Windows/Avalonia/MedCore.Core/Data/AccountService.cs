using System.Net.Http.Json;
using System.Text.Json;

namespace MedCore.Core.Data;

public sealed record SessionInfo(string UserId, string AccessToken, string? RenewalProof);

public sealed record AccountOverview(string? UserId, string? Email, bool SignedIn);

/// <summary>
/// 账号服务。直接对接现有生产后端（getmedcore.com），接口与 macOS 版相同：
///   POST /v1/auth/email/code/request   {email}
///   POST /v1/auth/email/code           {email, code, password?}
///   POST /v1/auth/email/password       {email, password}
///   POST /v1/auth/logout
///   GET  /v1/account/overview          Authorization: Bearer <token>
/// 不修改服务端，不改动现有账号体系。
/// </summary>
public sealed class AccountService
{
    public const string DefaultBaseUrl = "https://api.getmedcore.com";

    private readonly HttpClient _http;
    private readonly string _tokenPath;

    public SessionInfo? Session { get; private set; }

    /// <summary>Google 登录接口保留但 Windows 界面不暴露（见 GoogleSignInProvider.EnabledInUi）。</summary>
    public GoogleSignInProvider Google { get; }

    public AccountService(string dataDirectory, string baseUrl = DefaultBaseUrl)
    {
        _tokenPath = Path.Combine(dataDirectory, "session.json");
        _http = new HttpClient { BaseAddress = new Uri(baseUrl), Timeout = TimeSpan.FromSeconds(30) };
        Google = new GoogleSignInProvider(baseUrl);
        Load();
    }

    private void Load()
    {
        if (!File.Exists(_tokenPath)) return;
        try
        {
            Session = JsonSerializer.Deserialize<SessionInfo>(File.ReadAllText(_tokenPath));
        }
        catch { Session = null; }
    }

    private void Persist()
    {
        if (Session is null)
        {
            if (File.Exists(_tokenPath)) File.Delete(_tokenPath);
            return;
        }
        File.WriteAllText(_tokenPath, JsonSerializer.Serialize(Session));
        try { File.SetUnixFileMode(_tokenPath, UnixFileMode.UserRead | UnixFileMode.UserWrite); } catch { }
    }

    public async Task RequestCodeAsync(string email, CancellationToken ct = default)
    {
        var resp = await _http.PostAsJsonAsync("/v1/auth/email/code/request", new { email }, ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"发送验证码失败：HTTP {(int)resp.StatusCode}");
    }

    public async Task<SessionInfo> LoginWithCodeAsync(string email, string code, string? password = null,
                                                     CancellationToken ct = default)
    {
        var body = password is null
            ? (object)new { email, code }
            : new { email, code, password };
        var resp = await _http.PostAsJsonAsync("/v1/auth/email/code", body, ct);
        return await ReadSession(resp, ct);
    }

    public async Task<SessionInfo> LoginWithPasswordAsync(string email, string password,
                                                          CancellationToken ct = default)
    {
        var resp = await _http.PostAsJsonAsync("/v1/auth/email/password", new { email, password }, ct);
        return await ReadSession(resp, ct);
    }

    private async Task<SessionInfo> ReadSession(HttpResponseMessage resp, CancellationToken ct)
    {
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"登录失败：HTTP {(int)resp.StatusCode} {Truncate(text)}");

        using var doc = JsonDocument.Parse(text);
        var root = doc.RootElement;
        var userId = root.TryGetProperty("userID", out var u) ? u.ToString() : "";
        var token = root.TryGetProperty("accessToken", out var t) ? t.GetString() ?? "" : "";
        var proof = root.TryGetProperty("renewalProof", out var p) ? p.GetString() : null;
        if (string.IsNullOrEmpty(token)) throw new InvalidOperationException("登录失败：响应缺少 accessToken。");

        Session = new SessionInfo(userId, token, proof);
        Persist();
        return Session;
    }

    public async Task LogoutAsync(CancellationToken ct = default)
    {
        if (Session is not null)
        {
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/auth/logout");
                req.Headers.Authorization = new("Bearer", Session.AccessToken);
                await _http.SendAsync(req, ct);
            }
            catch { /* 本地登出无论如何都执行 */ }
        }
        Session = null;
        Persist();
    }

    public async Task<AccountOverview> OverviewAsync(CancellationToken ct = default)
    {
        if (Session is null) return new AccountOverview(null, null, false);
        using var req = new HttpRequestMessage(HttpMethod.Get, "/v1/account/overview");
        req.Headers.Authorization = new("Bearer", Session.AccessToken);
        var resp = await _http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode) return new AccountOverview(Session.UserId, null, true);
        var text = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(text);
        var email = doc.RootElement.TryGetProperty("email", out var e) ? e.GetString() : null;
        return new AccountOverview(Session.UserId, email, true);
    }

    private static string Truncate(string s) => s.Length <= 160 ? s : s[..160];
}
