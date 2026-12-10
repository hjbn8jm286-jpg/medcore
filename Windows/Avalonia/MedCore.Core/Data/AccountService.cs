using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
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
    private readonly string _legacyPath;
    private readonly byte[] _entropy;
    private readonly string _origin;
    public event Action? SessionChanged;

    public string ProfileDirectory(string root, SessionInfo? session)
    {
        if (session is null) return root;
        if (string.IsNullOrWhiteSpace(session.UserId) || string.IsNullOrWhiteSpace(session.AccessToken))
            throw new InvalidOperationException("登录资料无效，请重新登录。");
        var digest = SHA256.HashData(Encoding.UTF8.GetBytes(_origin + "\u001e" + session.UserId));
        return Path.Combine(root, "Profiles", Convert.ToHexString(digest).ToLowerInvariant());
    }

    public void RequireProfile(string root, SessionInfo session, BankStore store)
    {
        if (!ReferenceEquals(Session, session) || !string.Equals(Path.GetFullPath(store.DataDirectory),
            Path.GetFullPath(ProfileDirectory(root, session)), OperatingSystem.IsWindows()
                ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal))
            throw new InvalidOperationException("账号已切换，请重新打开当前账号的资料库。");
    }

    public SessionInfo? Session { get; private set; }

    /// <summary>Google 登录接口保留但 Windows 界面不暴露（见 GoogleSignInProvider.EnabledInUi）。</summary>
    public GoogleSignInProvider Google { get; }
    public AppleSignInProvider Apple { get; }

    public AccountService(string dataDirectory, string baseUrl = DefaultBaseUrl)
    {
        _legacyPath = Path.Combine(dataDirectory, "session.json");
        _tokenPath = Path.Combine(dataDirectory, "session.windows.dpapi");
        _origin = new Uri(baseUrl).GetLeftPart(UriPartial.Authority).TrimEnd('/').ToLowerInvariant();
        _entropy = SHA256.HashData(Encoding.UTF8.GetBytes("MedCore.Windows.Session.v1\u001e" + _origin));
        _http = new HttpClient { BaseAddress = new Uri(baseUrl), Timeout = TimeSpan.FromSeconds(30) };
        Google = new GoogleSignInProvider(baseUrl);
        Apple = new AppleSignInProvider(dataDirectory, baseUrl);
        Load();
    }

    public void ApplySession(SessionInfo session)
    {
        if (string.IsNullOrWhiteSpace(session.UserId) || string.IsNullOrWhiteSpace(session.AccessToken))
            throw new InvalidOperationException("登录返回的账号资料无效。");
        Session = session;
        try { Persist(); }
        finally { SessionChanged?.Invoke(); }
    }

    private void Load()
    {
        if (!OperatingSystem.IsWindows()) return;
        bool legacy = !File.Exists(_tokenPath);
        string path = legacy ? _legacyPath : _tokenPath;
        if (!File.Exists(path) || new FileInfo(path).Length is <= 0 or > 65536) return;
        byte[]? clear = null;
        try
        {
            byte[] bytes = File.ReadAllBytes(path);
            clear = legacy ? bytes : WindowsSessionProtection.Transform(bytes, _entropy, false);
            var cached = JsonSerializer.Deserialize<SessionInfo>(clear);
            if (cached is null || string.IsNullOrEmpty(cached.AccessToken) || string.IsNullOrEmpty(cached.UserId)) return;
            Session = cached;
            if (legacy) Persist();
            else File.Delete(_legacyPath);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException
            or CryptographicException or System.ComponentModel.Win32Exception) { Session = null; }
        finally { if (clear is not null) CryptographicOperations.ZeroMemory(clear); }
    }

    private void Persist()
    {
        if (!OperatingSystem.IsWindows()) return;
        if (Session is null)
        {
            File.Delete(_legacyPath);
            File.Delete(_tokenPath);
            return;
        }
        byte[] clear = JsonSerializer.SerializeToUtf8Bytes(Session);
        string temporary = _tokenPath + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            byte[] cipher = WindowsSessionProtection.Transform(clear, _entropy, true);
            using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                output.Write(cipher);
                output.Flush(true);
            }
            File.Move(temporary, _tokenPath, true);
            File.Delete(_legacyPath);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(clear);
            File.Delete(temporary);
        }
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

        var session = new SessionInfo(userId, token, proof);
        ApplySession(session);
        return session;
    }

    public async Task LogoutAsync(CancellationToken ct = default)
    {
        var previous = Session;
        if (previous is not null)
        {
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/auth/logout");
                req.Headers.Authorization = new("Bearer", previous.AccessToken);
                await _http.SendAsync(req, ct);
            }
            catch { /* 本地登出无论如何都执行 */ }
        }
        if (!ReferenceEquals(previous, Session)) return;
        Session = null;
        try { Persist(); }
        finally { SessionChanged?.Invoke(); }
    }

    public async Task<AccountOverview> OverviewAsync(CancellationToken ct = default)
    {
        var session = Session;
        if (session is null) return new AccountOverview(null, null, false);
        using var req = new HttpRequestMessage(HttpMethod.Get, "/v1/account/overview");
        req.Headers.Authorization = new("Bearer", session.AccessToken);
        var resp = await _http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode) return new AccountOverview(session.UserId, null, true);
        var text = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(text);
        var email = doc.RootElement.TryGetProperty("email", out var e) ? e.GetString() : null;
        return new AccountOverview(session.UserId, email, true);
    }

    private static string Truncate(string s) => s.Length <= 160 ? s : s[..160];
}
