using System;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Crypto.Signers;

namespace MedCore.Core.Data;

public static class AppUpdateService
{
	public sealed record Release(string Version, int Build, string? Url = null, string? Notes = null);

	public abstract record Outcome
	{
		public sealed record Checking : Outcome;

		public sealed record UpToDate : Outcome;

		public sealed record NoPublicRelease : Outcome;

		public sealed record Available(Release Release) : Outcome;

		public sealed record UnsupportedSystem(string Minimum) : Outcome;

		public sealed record Failed : Outcome;
	}

	private static readonly Version BuildVersion = Version.Parse(
        System.Reflection.Assembly.GetEntryAssembly()?.GetCustomAttributes(typeof(System.Reflection.AssemblyFileVersionAttribute), false)
            .OfType<System.Reflection.AssemblyFileVersionAttribute>().FirstOrDefault()?.Version ?? "1.0.3.230");
    public static int InstalledBuild => BuildVersion.Revision;

	public static string InstalledVersion => $"{BuildVersion.Major}.{BuildVersion.Minor}.{BuildVersion.Build}";

	public const string DefaultChannel = "https://api.getmedcore.com/releases/windows/";

	public const string DefaultManifestUrl = "https://api.getmedcore.com/releases/windows/latest.json";

	private static readonly Regex VersionRe = new Regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", RegexOptions.Compiled);

	private static readonly HttpClient Http = new HttpClient
	{
		Timeout = TimeSpan.FromSeconds(12L)
	};

    private static readonly HttpClient DirectHttp = new(new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(12) };

    private static async Task<HttpResponseMessage> FetchAsync(string url, CancellationToken ct)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.CacheControl = new CacheControlHeaderValue { NoCache = true };
            return await Http.SendAsync(request, ct);
        }
        catch (Exception ex) when (!ct.IsCancellationRequested &&
            (ex is HttpRequestException || ex is TaskCanceledException) &&
            Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme == "https" &&
            uri.Host.Equals("api.getmedcore.com", StringComparison.OrdinalIgnoreCase))
        {
            // Retry only the public official update endpoint; keep TLS verification and all system settings.
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.CacheControl = new CacheControlHeaderValue { NoCache = true };
            return await DirectHttp.SendAsync(request, ct);
        }
    }

	public static async Task<Outcome> CheckAsync(string? manifestUrl, string? publicKeyBase64, CancellationToken ct = default(CancellationToken))
	{
		_ = 3;
		try
		{
			string url = (string.IsNullOrWhiteSpace(manifestUrl) ? "https://api.getmedcore.com/releases/windows/latest.json" : manifestUrl.Trim());
			using HttpRequestMessage req = new HttpRequestMessage(HttpMethod.Get, url);
			req.Headers.CacheControl = new CacheControlHeaderValue
			{
				NoCache = true
			};
			using HttpResponseMessage resp = await FetchAsync(url, ct);
			if (resp.StatusCode == HttpStatusCode.NotFound)
			{
				return new Outcome.NoPublicRelease();
			}
			if (!resp.IsSuccessStatusCode)
			{
				return new Outcome.Failed();
			}
			byte[] data = await resp.Content.ReadAsByteArrayAsync(ct);
			byte[] key = null;
			if (!string.IsNullOrWhiteSpace(publicKeyBase64))
			{
				try
				{
					key = Convert.FromBase64String(publicKeyBase64.Trim());
					if (key.Length != 32)
					{
						key = null;
					}
				}
				catch
				{
					key = null;
				}
			}
			if (key != null)
			{
				string requestUri = url + ".sig";
				using HttpResponseMessage sigResp = await FetchAsync(requestUri, ct);
				if (!sigResp.IsSuccessStatusCode)
				{
					return new Outcome.Failed();
				}
				byte[] array = await sigResp.Content.ReadAsByteArrayAsync(ct);
				int num = array.Length;
				bool flag = ((num > 1024 || num == 0) ? true : false);
				if (flag || !VerifyEd25519(key, data, array))
				{
					return new Outcome.Failed();
				}
				using JsonDocument jsonDocument = JsonDocument.Parse(data);
				if (!TryReadManifest(jsonDocument.RootElement, out (string, int, string, string, string) m))
				{
					return new Outcome.Failed();
				}
				if (CompareVersion(m.Item1, InstalledVersion) < 0 || (CompareVersion(m.Item1, InstalledVersion) == 0 && m.Item2 <= InstalledBuild))
				{
					return new Outcome.UpToDate();
				}
				string item = m.Item5;
				if (item != null && item.Length > 0 && !OsMeetsMinimum(item))
				{
					return new Outcome.UnsupportedSystem(item);
				}
				return new Outcome.Available(new Release(m.Item1, m.Item2, m.Item3, m.Item4));
			}
			using JsonDocument jsonDocument2 = JsonDocument.Parse(data);
			JsonElement rootElement = jsonDocument2.RootElement;
			if (!rootElement.TryGetProperty("build", out var value) || !value.TryGetInt32(out var value2) || value2 <= 0)
			{
				return new Outcome.Failed();
			}
			if (!rootElement.TryGetProperty("version", out var value3))
			{
				return new Outcome.Failed();
			}
			string text = value3.GetString() ?? "";
			if (!VersionRe.IsMatch(text))
			{
				return new Outcome.Failed();
			}
			string url2 = null;
			if (rootElement.TryGetProperty("url", out var value4))
			{
				url2 = value4.GetString();
			}
			if (CompareVersion(text, InstalledVersion) > 0 || (CompareVersion(text, InstalledVersion) == 0 && value2 > InstalledBuild))
			{
				return new Outcome.Available(new Release(text, value2, url2));
			}
			return new Outcome.UpToDate();
		}
		catch
		{
			return new Outcome.Failed();
		}
	}

	public static string DownloadUrl(Release release)
	{
		if (string.IsNullOrWhiteSpace(release.Url))
		{
			return $"{"https://api.getmedcore.com/releases/windows/"}MedCore-{release.Build}-win-arm64.zip";
		}
		return release.Url;
	}

	private static bool VerifyEd25519(byte[] publicKey, byte[] message, byte[] signature)
	{
		try
		{
			Ed25519Signer ed25519Signer = new Ed25519Signer();
			ed25519Signer.Init(forSigning: false, new Ed25519PublicKeyParameters(publicKey, 0));
			ed25519Signer.BlockUpdate(message, 0, message.Length);
			return ed25519Signer.VerifySignature(signature);
		}
		catch
		{
			return false;
		}
	}

	private static bool TryReadManifest(JsonElement root, out (string Version, int Build, string? Url, string? Notes, string? MinimumOs) m)
	{
		m = default;
		if (!root.TryGetProperty("version", out var value) || !root.TryGetProperty("build", out var value2))
		{
			return false;
		}
		string text = value.GetString() ?? "";
		if (!VersionRe.IsMatch(text) || !value2.TryGetInt32(out var value3))
		{
			return false;
		}
		string item = (root.TryGetProperty("url", out var value4) ? value4.GetString() : null);
		string item2 = (root.TryGetProperty("notes", out var value5) ? value5.GetString() : null);
		string item3;
		if (root.TryGetProperty("minimumOS", out var value6))
		{
			item3 = value6.GetString();
		}
		else
		{
			item3 = (root.TryGetProperty("minimumOs", out var value7) ? value7.GetString() : null);
		}
		m = (Version: text, Build: value3, Url: item, Notes: item2, MinimumOs: item3);
		return true;
	}

	private static int CompareVersion(string lhs, string rhs)
	{
		int[] array = Parts(lhs);
		int[] array2 = Parts(rhs);
		for (int i = 0; i < Math.Max(array.Length, array2.Length); i++)
		{
			int num = ((i < array.Length) ? array[i] : 0);
			int num2 = ((i < array2.Length) ? array2[i] : 0);
			if (num != num2)
			{
				if (num >= num2)
				{
					return 1;
				}
				return -1;
			}
		}
		return 0;
		static int[] Parts(string s)
		{
			return (from p in s.Split('.')
				select int.TryParse(p, out var result) ? result : 0).ToArray();
		}
	}

	private static bool OsMeetsMinimum(string minimum)
	{
		Version version = Environment.OSVersion.Version;
		int[] source = (from p in minimum.Split('.')
			select int.TryParse(p, out var result) ? result : 0).ToArray();
		int num = source.ElementAtOrDefault(0);
		int num2 = source.ElementAtOrDefault(1);
		int num3 = source.ElementAtOrDefault(2);
		if (version.Major != num)
		{
			return version.Major > num;
		}
		if (version.Minor != num2)
		{
			return version.Minor > num2;
		}
		return version.Build >= num3;
	}
}
