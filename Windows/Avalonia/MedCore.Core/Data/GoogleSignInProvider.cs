using System.Net;
using System.Net.Http.Json;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MedCore.Core.Data;

/// <summary>
/// Google 登录。**Windows 版界面不暴露，接口保留**，按产品决策移除该入口。
/// 保留原因：后端 `/v1/auth/google/*` 仍在，日后若恢复功能可直接接线，无需重写。
///
/// 协议（与 macOS 版一致，服务端要求严格）：
///   POST /v1/auth/google/start   {redirectURI, codeChallenge}
///        redirectURI 必须是 http://127.0.0.1:&lt;1024-65535&gt;/
///        codeChallenge = base64url(sha256(codeVerifier)) 无填充，43 字符
///        → {flowID, state, authorizationURL}
///   POST /v1/auth/google/complete {flowID, state, code, codeVerifier}
///        → {userID, accessToken, renewalProof?}
/// </summary>
public sealed class GoogleSignInProvider
{
    /// <summary>Windows 版是否在界面中提供 Google 登录。按产品决策为 false。</summary>
    public const bool EnabledInUi = false;

    private readonly HttpClient _http;

    public GoogleSignInProvider(string baseUrl = AccountService.DefaultBaseUrl)
        => _http = new HttpClient { BaseAddress = new Uri(baseUrl), Timeout = TimeSpan.FromSeconds(60) };

    public sealed record Flow(string FlowId, string State, string AuthorizationUrl, string CodeVerifier);

    /// <summary>第一步：生成 PKCE、启动本地回环监听、取得授权地址。</summary>
    public async Task<Flow> StartAsync(int loopbackPort = 0, CancellationToken ct = default)
    {
        var port = loopbackPort is >= 1024 and <= 65535 ? loopbackPort : ReserveLoopbackPort();
        var redirect = $"http://127.0.0.1:{port}/";
        var verifier = Base64Url(RandomNumberGenerator.GetBytes(32));
        var challenge = Base64Url(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)));

        var resp = await _http.PostAsJsonAsync("/v1/auth/google/start",
            new { redirectURI = redirect, codeChallenge = challenge }, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException(resp.StatusCode == HttpStatusCode.ServiceUnavailable
                ? "服务端未配置 Google 登录。"
                : $"Google 登录启动失败：HTTP {(int)resp.StatusCode}");

        using var doc = JsonDocument.Parse(text);
        var root = doc.RootElement;
        return new Flow(
            root.GetProperty("flowID").GetString()!,
            root.GetProperty("state").GetString()!,
            root.GetProperty("authorizationURL").GetString()!,
            verifier);
    }

    /// <summary>第二步：用回调拿到的 code 换取会话。</summary>
    public async Task<SessionInfo> CompleteAsync(Flow flow, string code, CancellationToken ct = default)
    {
        var resp = await _http.PostAsJsonAsync("/v1/auth/google/complete",
            new { flowID = flow.FlowId, state = flow.State, code, codeVerifier = flow.CodeVerifier }, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"Google 登录失败：HTTP {(int)resp.StatusCode}");

        using var doc = JsonDocument.Parse(text);
        var root = doc.RootElement;
        return new SessionInfo(
            root.GetProperty("userID").GetString()!,
            root.GetProperty("accessToken").GetString()!,
            root.TryGetProperty("renewalProof", out var p) ? p.GetString() : null);
    }

    private static int ReserveLoopbackPort()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port is >= 1024 and <= 65535 ? port : 18080;
    }

    private static string Base64Url(byte[] bytes) =>
        Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}
