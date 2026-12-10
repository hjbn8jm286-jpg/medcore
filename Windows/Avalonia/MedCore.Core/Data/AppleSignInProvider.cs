using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace MedCore.Core.Data;

public sealed class AppleSignInProvider
{
	public sealed record Pending(string Nonce, string State, long CreatedUtc);

	public const string WebClientId = "app.medcore.web";

	public const string WebCallback = "https://api.getmedcore.com/v1/auth/apple/web/callback";

	public const string ProtocolScheme = "medcore";

	private readonly HttpClient _http;

	private readonly string _pendingPath;

	private readonly string _dataDirectory;

	public AppleSignInProvider(string dataDirectory, string baseUrl = "https://api.getmedcore.com")
	{
		_dataDirectory = dataDirectory;
		_pendingPath = Path.Combine(dataDirectory, "apple-login-pending.json");
		_http = new HttpClient
		{
			BaseAddress = new Uri(baseUrl),
			Timeout = TimeSpan.FromSeconds(60L)
		};
	}

	public string BeginBrowserLogin()
	{
		string text = Guid.NewGuid().ToString("N") + Guid.NewGuid().ToString("N");
		string text2 = Guid.NewGuid().ToString();
		Directory.CreateDirectory(_dataDirectory);
		File.WriteAllText(_pendingPath, JsonSerializer.Serialize(new Pending(text, text2, DateTimeOffset.UtcNow.ToUnixTimeSeconds())));
		string stringToEscape = Sha256Hex(Encoding.UTF8.GetBytes(text));
		return "https://appleid.apple.com/auth/authorize?client_id=" + Uri.EscapeDataString("app.medcore.web") + "&redirect_uri=" + Uri.EscapeDataString("https://api.getmedcore.com/v1/auth/apple/web/callback") + "&response_type=code&response_mode=form_post&nonce=" + Uri.EscapeDataString(stringToEscape) + "&state=" + Uri.EscapeDataString(text2);
	}

	public void OpenBrowser(string authorizeUrl)
	{
		Process.Start(new ProcessStartInfo(authorizeUrl)
		{
			UseShellExecute = true
		});
	}

	public Pending? LoadPending()
	{
		if (!File.Exists(_pendingPath))
		{
			return null;
		}
		try
		{
			return JsonSerializer.Deserialize<Pending>(File.ReadAllText(_pendingPath));
		}
		catch
		{
			return null;
		}
	}

	public void ClearPending()
	{
		try
		{
			if (File.Exists(_pendingPath))
			{
				File.Delete(_pendingPath);
			}
		}
		catch
		{
		}
	}

	public async Task<SessionInfo> CompleteFromCallbackAsync(Uri callback, CancellationToken ct = default(CancellationToken))
	{
		if (!string.Equals(callback.Scheme, "medcore", StringComparison.OrdinalIgnoreCase) || !string.Equals(callback.Host, "apple-login", StringComparison.OrdinalIgnoreCase))
		{
			throw new InvalidOperationException("无效的 Apple 登录回调。");
		}
		Dictionary<string, string> dictionary = ParseQuery(callback.Query);
		if (dictionary.TryGetValue("error", out string _))
		{
			throw new InvalidOperationException("Apple 授权已取消或失败。");
		}
		dictionary.TryGetValue("state", out string value2);
		dictionary.TryGetValue("code", out string value3);
		if (value2 == null)
		{
			value2 = "";
		}
		if (value3 == null)
		{
			value3 = "";
		}
		if (string.IsNullOrEmpty(value2) || string.IsNullOrEmpty(value3))
		{
			throw new InvalidOperationException("Apple 登录回调缺少参数。");
		}
		Pending pending = LoadPending() ?? throw new InvalidOperationException("没有进行中的 Apple 登录。");
		if (!string.Equals(pending.State, value2, StringComparison.Ordinal))
		{
			throw new InvalidOperationException("Apple 登录状态不匹配，请重试。");
		}
		if (DateTimeOffset.UtcNow.ToUnixTimeSeconds() - pending.CreatedUtc > 600)
		{
			ClearPending();
			throw new InvalidOperationException("Apple 登录已超时，请重试。");
		}
		HttpResponseMessage resp = await _http.PostAsJsonAsync("/v1/auth/apple", new
		{
			flow = "web",
			authorizationCode = value3,
			nonce = pending.Nonce
		}, ct);
		string json = await resp.Content.ReadAsStringAsync(ct);
		ClearPending();
		if (!resp.IsSuccessStatusCode)
		{
			throw new InvalidOperationException($"Apple 登录失败：HTTP {(int)resp.StatusCode}");
		}
		using JsonDocument jsonDocument = JsonDocument.Parse(json);
		JsonElement rootElement = jsonDocument.RootElement;
		string? obj = (rootElement.TryGetProperty("userID", out var value4) ? (value4.GetString() ?? "") : "");
		string text = (rootElement.TryGetProperty("accessToken", out var value5) ? (value5.GetString() ?? "") : "");
		string renewalProof = (rootElement.TryGetProperty("renewalProof", out var value6) ? value6.GetString() : null);
		if (string.IsNullOrEmpty(obj) || string.IsNullOrEmpty(text))
		{
			throw new InvalidOperationException("Apple 登录失败：响应缺少会话。");
		}
		return new SessionInfo(obj, text, renewalProof);
	}

	public static bool TryParseCallback(string? argument, out Uri? uri)
	{
		uri = null;
		if (string.IsNullOrWhiteSpace(argument))
		{
			return false;
		}
		string text = argument.Trim().Trim('"');
		if (text.StartsWith("--apple-callback=", StringComparison.OrdinalIgnoreCase))
		{
			text = text.Substring("--apple-callback=".Length);
		}
		if (!Uri.TryCreate(text, UriKind.Absolute, out Uri result))
		{
			return false;
		}
		if (!string.Equals(result.Scheme, "medcore", StringComparison.OrdinalIgnoreCase))
		{
			return false;
		}
		uri = result;
		return true;
	}

	private static string Sha256Hex(byte[] data)
	{
		return Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant();
	}

	private static Dictionary<string, string> ParseQuery(string query)
	{
		Dictionary<string, string> dictionary = new Dictionary<string, string>(StringComparer.Ordinal);
		if (string.IsNullOrEmpty(query))
		{
			return dictionary;
		}
		string[] array = (query.StartsWith('?') ? query.Substring(1) : query).Split('&', StringSplitOptions.RemoveEmptyEntries);
		foreach (string text in array)
		{
			int num = text.IndexOf('=');
			if (num > 0)
			{
				string key = Uri.UnescapeDataString(text.Substring(0, num).Replace("+", " ", StringComparison.Ordinal));
				string value = Uri.UnescapeDataString(text.Substring(num + 1).Replace("+", " ", StringComparison.Ordinal));
				dictionary[key] = value;
			}
		}
		return dictionary;
	}
}
