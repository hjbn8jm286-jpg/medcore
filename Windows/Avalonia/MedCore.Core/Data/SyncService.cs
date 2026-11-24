using System.Net.Http.Json;
using System.Text;
using System.Text.Json;

namespace MedCore.Core.Data;

public sealed record SyncResult(int Pushed, int Pulled, int Competing, string Cursor);

public sealed record SyncRecord(
    string Entity, string Id, double ModifiedAt, int SyncVersion,
    bool IsDeleted, string PayloadBase64, string Revision, bool ClockTrusted);

/// <summary>
/// 私有数据云同步。严格按现有生产后端协议实现，不改服务端：
///   POST /v1/auth/device            {deviceID}                  注册设备
///   POST /v1/private-sync/push      {userID,deviceID,records,syncProtocol}
///   POST /v1/private-sync/pull      {userID,deviceID,cursor,limit}
/// 记录字段必须与 parse_record 完全一致：
///   userID/deviceID/entity/id/modifiedAt/syncVersion/isDeleted/payload/revision/clockTrusted
/// payload 为 base64，revision 为 UUID，单批最多 100 条。
/// </summary>
public sealed class SyncService
{
    public const int MaxBatch = 100;
    private const int Protocol = 1;

    private readonly HttpClient _http;
    private readonly string _devicePath;
    public string DeviceId { get; private set; }

    public SyncService(string dataDirectory, string baseUrl = AccountService.DefaultBaseUrl)
    {
        _http = new HttpClient { BaseAddress = new Uri(baseUrl), Timeout = TimeSpan.FromSeconds(60) };
        _devicePath = Path.Combine(dataDirectory, "device-id.txt");
        DeviceId = LoadOrCreateDeviceId();
    }

    private string LoadOrCreateDeviceId()
    {
        if (File.Exists(_devicePath))
        {
            var existing = File.ReadAllText(_devicePath).Trim();
            if (System.Text.RegularExpressions.Regex.IsMatch(existing, "^[A-Za-z0-9._-]{8,128}$"))
                return existing;
        }
        var id = "win-" + Guid.NewGuid().ToString("N")[..24];
        File.WriteAllText(_devicePath, id);
        return id;
    }

    /// <summary>注册本机设备。必须在首次 push/pull 之前调用，否则服务端返回 403。</summary>
    public async Task RegisterDeviceAsync(string accessToken, CancellationToken ct = default)
    {
        using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/auth/device")
        { Content = JsonContent.Create(new { deviceID = DeviceId }) };
        req.Headers.Authorization = new("Bearer", accessToken);
        var resp = await _http.SendAsync(req, ct);
        if (!(resp.IsSuccessStatusCode))
            throw new InvalidOperationException($"设备注册失败：HTTP {(int)resp.StatusCode}");
    }

    /// <summary>把本地改动打包为同步记录。只推送 annotated/mistake/privateQuestion 三类。</summary>
    public static List<SyncRecord> BuildRecords(BankStore store, string userId, string deviceId)
    {
        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;
        var records = new List<SyncRecord>();

        foreach (var (questionId, favorite, mastered, note) in store.AllAnnotations())
        {
            var payload = JsonSerializer.SerializeToUtf8Bytes(new { note, favorite, mastered });
            // 新记录的 syncVersion 必须为 0：服务端以 stored.server_version 为基线，
            // 首次上报时基线为 0，send 1 会被 baseline != current 判为 400。
            records.Add(new SyncRecord("annotation", questionId, now, 0, false,
                Convert.ToBase64String(payload), Guid.NewGuid().ToString(), true));
        }
        foreach (var (questionId, updated) in store.AllMistakes())
        {
            var payload = JsonSerializer.SerializeToUtf8Bytes(new { updated });
            records.Add(new SyncRecord("mistake", questionId, updated, 0, false,
                Convert.ToBase64String(payload), Guid.NewGuid().ToString(), true));
        }
        foreach (var q in store.Private.All())
        {
            var payload = JsonSerializer.SerializeToUtf8Bytes(new
            {
                textbook = q.Textbook, prompt = q.Prompt, options = q.Options,
                answer = q.AnswerIndices.Count > 0 ? q.AnswerIndices[0] : -1,
                explanation = q.Explanation
            });
            records.Add(new SyncRecord("privateQuestion", q.Id, now, 0, false,
                Convert.ToBase64String(payload), Guid.NewGuid().ToString(), true));
        }
        return records;
    }

    public async Task<SyncResult> PushAsync(string accessToken, string userId, IReadOnlyList<SyncRecord> records,
                                            CancellationToken ct = default)
    {
        var pushed = 0;
        var competing = 0;
        foreach (var chunk in records.Chunk(MaxBatch))
        {
            var body = new
            {
                userID = userId,
                deviceID = DeviceId,
                syncProtocol = Protocol,
                records = chunk.Select(r => new
                {
                    userID = userId, deviceID = DeviceId, entity = r.Entity, id = r.Id,
                    modifiedAt = r.ModifiedAt, syncVersion = r.SyncVersion, isDeleted = r.IsDeleted,
                    payload = r.PayloadBase64, revision = r.Revision, clockTrusted = r.ClockTrusted
                }).ToArray()
            };
            using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/private-sync/push")
            { Content = JsonContent.Create(body) };
            req.Headers.Authorization = new("Bearer", accessToken);
            var resp = await _http.SendAsync(req, ct);
            var text = await resp.Content.ReadAsStringAsync(ct);
            if (!resp.IsSuccessStatusCode)
                throw new InvalidOperationException($"推送失败：HTTP {(int)resp.StatusCode} {Truncate(text)}");
            using var doc = JsonDocument.Parse(text);
            if (doc.RootElement.TryGetProperty("acknowledgments", out var acks))
                pushed += acks.GetArrayLength();
            if (doc.RootElement.TryGetProperty("competingRecords", out var comp))
                competing += comp.GetArrayLength();
        }
        return new SyncResult(pushed, 0, competing, "");
    }

    /// <summary>拉取并落库：连续翻页直到取尽，然后把记录写回本地库。
    /// 这是「换机器登录同一邮箱后数据复原」的执行入口。</summary>
    public async Task<SyncApply.Applied> PullAndApplyAsync(string accessToken, string userId, BankStore store,
                                                           CancellationToken ct = default)
    {
        var all = new List<JsonElement>();
        var cursor = "";
        for (var round = 0; round < 100; round++)
        {
            var (items, next) = await PullPageAsync(accessToken, userId, cursor, ct);
            if (items.Count == 0) break;
            all.AddRange(items);
            if (next == cursor || next.Length == 0) break;
            cursor = next;
        }
        return SyncApply.Apply(store, all);
    }

    /// <summary>单页拉取，返回原始记录（供落库使用）。</summary>
    public async Task<(List<JsonElement> Items, string Next)> PullPageAsync(
        string accessToken, string userId, string cursor, CancellationToken ct = default)
    {
        var body = new { userID = userId, deviceID = DeviceId, cursor, limit = MaxBatch };
        using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/private-sync/pull")
        { Content = JsonContent.Create(body) };
        req.Headers.Authorization = new("Bearer", accessToken);
        var resp = await _http.SendAsync(req, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"拉取失败：HTTP {(int)resp.StatusCode} {Truncate(text)}");
        using var doc = JsonDocument.Parse(text);
        var items = new List<JsonElement>();
        if (doc.RootElement.TryGetProperty("records", out var recs))
            foreach (var r in recs.EnumerateArray()) items.Add(r.Clone());
        var next = doc.RootElement.TryGetProperty("cursor", out var c) ? c.GetString() ?? cursor : cursor;
        return (items, next);
    }

    public async Task<SyncResult> PullAsync(string accessToken, string userId, string cursor,
                                            CancellationToken ct = default)
    {
        var body = new { userID = userId, deviceID = DeviceId, cursor, limit = MaxBatch };
        using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/private-sync/pull")
        { Content = JsonContent.Create(body) };
        req.Headers.Authorization = new("Bearer", accessToken);
        var resp = await _http.SendAsync(req, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"拉取失败：HTTP {(int)resp.StatusCode} {Truncate(text)}");
        using var doc = JsonDocument.Parse(text);
        var count = doc.RootElement.TryGetProperty("records", out var recs) ? recs.GetArrayLength() : 0;
        var next = doc.RootElement.TryGetProperty("cursor", out var c) ? c.GetString() ?? cursor : cursor;
        return new SyncResult(0, count, 0, next);
    }

    private static string Truncate(string s) => s.Length <= 160 ? s : s[..160];
}
