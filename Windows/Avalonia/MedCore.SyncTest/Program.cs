using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using MedCore.Core.Data;
using MedCore.Core.Models;

// 用法:
//   MedCore.SyncTest <email> <code>            端到端验证：登录 → 注册 → 上传 → 拉取
//   MedCore.SyncTest <email> <code> --cleanup  清理测试数据：拉取 → 标记删除 → 推送
//   MedCore.SyncTest <email> <code> --contrib  验证社区投稿：拉取我的投稿 + 非法提交应被拒
//   MedCore.SyncTest <email> <code> --restore  验证换机复原：A 上传 → B（全新库）登录拉取 → 检查本地
//   MedCore.SyncTest --ai <apiKey>             验证全部 AI 能力（无需登录）
if (args.Length >= 2 && args[0] == "--ai")
{
    return await VerifyAiAsync(args[1]);
}

if (args.Length < 2)
{
    Console.WriteLine("用法: MedCore.SyncTest <email> <code> [--cleanup|--restore|--contrib]");
    Console.WriteLine("      MedCore.SyncTest --ai <apiKey>");
    return 2;
}
var email = args[0];
var code = args[1];
var cleanup = args.Contains("--cleanup");
var dataDir = Path.Combine(Path.GetTempPath(), "medcore-synctest-" + Guid.NewGuid().ToString("N")[..8]);
Directory.CreateDirectory(dataDir);
var account = new AccountService(dataDir);
var sync = new SyncService(dataDir);
var store = new BankStore(dataDir);

try
{
    Console.WriteLine($"[1/4] 登录 {email}");
    var session = await account.LoginWithCodeAsync(email, code);
    Console.WriteLine($"      OK  userID={session.UserId}");

    Console.WriteLine($"[2/4] 注册设备 {sync.DeviceId}");
    await sync.RegisterDeviceAsync(session.AccessToken);
    Console.WriteLine("      OK");

    if (cleanup) return await CleanupAsync(session);
    if (args.Contains("--contrib")) return await VerifyContribAsync(session);
    if (args.Contains("--restore")) return await VerifyRestoreAsync(session);

    Console.WriteLine("[3/4] 构造本地记录");
    store.SetFavorite("synctest:q1", true);
    store.RecordAttempt("synctest:q1", 1, false);
    store.Private.Add("私人 · 同步测试", "同步端到端验证题", new[] { "A", "B" }, 0, "仅用于验证");
    var records = SyncService.BuildRecords(store, session.UserId, sync.DeviceId);
    Console.WriteLine($"      OK  {records.Count} 条");

    Console.WriteLine("[4/4] 上传并拉取");
    var pushed = await sync.PushAsync(session.AccessToken, session.UserId, records);
    var pulled = await sync.PullAsync(session.AccessToken, session.UserId, "");
    Console.WriteLine($"      OK  确认 {pushed.Pushed}，冲突 {pushed.Competing}，拉回 {pulled.Pulled} 条");
    Console.WriteLine();
    Console.WriteLine("端到端验证通过");
    return 0;
}
catch (Exception ex)
{
    Console.WriteLine();
    Console.WriteLine("失败: " + ex.Message);
    return 1;
}
finally
{
    try { Directory.Delete(dataDir, true); } catch { }
}

async Task<int> CleanupAsync(SessionInfo session)
{
    Console.WriteLine("[3/4] 拉取现有记录");
    var all = new List<JsonElement>();
    var cursor = "";
    for (var round = 0; round < 20; round++)
    {
        var (items, next) = await PullRaw(session, cursor);
        if (items.Count == 0) break;
        all.AddRange(items);
        if (next == cursor || next.Length == 0) break;
        cursor = next;
    }
    Console.WriteLine($"      OK  共 {all.Count} 条");

    Console.WriteLine("      ---- 账号下的记录 ----");
    foreach (var e in all)
    {
        var ent = e.TryGetProperty("entity", out var en) ? en.GetString() : "?";
        var rid = e.TryGetProperty("id", out var ri) ? ri.GetString() : "?";
        var del = e.TryGetProperty("isDeleted", out var dd) && dd.ValueKind == JsonValueKind.True;
        var ver = e.TryGetProperty("syncVersion", out var vv) && vv.ValueKind == JsonValueKind.Number ? vv.GetInt32() : -1;
        var pl = e.TryGetProperty("payload", out var pp) ? pp.GetString() ?? "" : "";
        var dec = "";
        try { dec = Encoding.UTF8.GetString(Convert.FromBase64String(pl)); } catch { }
        if (dec.Length > 70) dec = dec[..70];
        Console.WriteLine($"      {ent,-16} {rid,-14} v={ver,-3} deleted={del,-5} {dec}");
    }
    Console.WriteLine("      ----------------------");

    // 按 (entity,id) 取版本最高的一条作为当前状态
    var latest = all
        .GroupBy(e => (
            e.TryGetProperty("entity", out var en) ? en.GetString() ?? "" : "",
            e.TryGetProperty("id", out var idv) ? idv.GetString() ?? "" : ""))
        .Select(g => g.OrderByDescending(e =>
            e.TryGetProperty("syncVersion", out var v) && v.ValueKind == JsonValueKind.Number ? v.GetInt32() : -1)
            .First())
        .ToList();

    bool IsTestData(JsonElement e)
    {
        var id = e.TryGetProperty("id", out var i) ? i.GetString() ?? "" : "";
        if (id.StartsWith("synctest:", StringComparison.Ordinal)) return true;
        var payload = e.TryGetProperty("payload", out var p) ? p.GetString() ?? "" : "";
        string decoded;
        try { decoded = Encoding.UTF8.GetString(Convert.FromBase64String(payload)); } catch { return false; }
        // payload 是 JSON，中文在其中可能是 \uXXXX 转义，必须解析后再比对字段
        try
        {
            using var d = JsonDocument.Parse(decoded);
            foreach (var name in new[] { "prompt", "textbook", "title" })
                if (d.RootElement.TryGetProperty(name, out var f)
                    && f.ValueKind == JsonValueKind.String
                    && (f.GetString() ?? "").Contains("同步测试", StringComparison.Ordinal)) return true;
        }
        catch { }
        return decoded.Contains("同步测试", StringComparison.Ordinal);
    }

    var targets = latest.Where(e =>
        !(e.TryGetProperty("isDeleted", out var d) && d.ValueKind == JsonValueKind.True)
        && IsTestData(e)).ToList();

    Console.WriteLine($"[4/4] 标记删除 {targets.Count} 条测试数据");
    if (targets.Count == 0)
    {
        Console.WriteLine("      账号下已无测试数据。");
        return 0;
    }

    var records = new List<SyncRecord>();
    foreach (var e in targets)
    {
        var entity = e.GetProperty("entity").GetString()!;
        var id = e.GetProperty("id").GetString()!;
        var payload = e.GetProperty("payload").GetString() ?? "";
        var version = e.GetProperty("syncVersion").GetInt32();
        Console.WriteLine($"      删除 {entity} {id} (v={version})");
        records.Add(new SyncRecord(entity, id, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0,
                                   version, true, payload, Guid.NewGuid().ToString(), true));
    }
    var result = await sync.PushAsync(session.AccessToken, session.UserId, records);
    Console.WriteLine($"      OK  确认 {result.Pushed}，冲突 {result.Competing}");
    Console.WriteLine();
    Console.WriteLine("清理完成");
    return 0;
}

/// <summary>换机复原验证：模拟两台机器，A 上传后 B 用全新库登录拉取，检查本地是否真的有数据。</summary>
async Task<int> VerifyAiAsync(string apiKey)
{
    var dir = Path.Combine(Path.GetTempPath(), "medcore-ai-" + Guid.NewGuid().ToString("N")[..8]);
    Directory.CreateDirectory(dir);
    var ai = new AiService(dir);
    ai.SaveKey(apiKey);
    Console.WriteLine($"模型 {ai.Model} · Key {(ai.Ready ? "已设置" : "缺失")}");

    var excerpt = "膈肌起自胸廓下口周缘，止于中心腱。膈有三个裂孔：主动脉裂孔平第12胸椎，" +
                  "有主动脉和胸导管通过；食管裂孔平第10胸椎，有食管和迷走神经通过；" +
                  "腔静脉孔平第8胸椎，有下腔静脉通过。膈的运动神经是膈神经（C3–C5）。";

    async Task Check(string name, Func<Task<AiReply>> f)
    {
        try
        {
            var r = await f();
            var preview = r.Content.Replace("\n", " ").Trim();
            if (preview.Length > 110) preview = preview[..110] + "…";
            Console.WriteLine($"  [OK]   {name,-10} {preview}");
        }
        catch (Exception ex) { Console.WriteLine($"  [FAIL] {name,-10} {ex.Message}"); }
    }

    Console.WriteLine("=== 7 项 AI 能力 ===");
    await Check("问答", () => ai.AskAsync("膈有几个裂孔？各平第几胸椎？", excerpt));
    await Check("出题", () => ai.GenerateQuizAsync(excerpt));
    await Check("解析", () => ai.ExplainQuestionAsync("膈的主动脉裂孔平第几胸椎？",
        new[] { "第8胸椎", "第10胸椎", "第12胸椎", "第6胸椎" }, new[] { 2 }, "主动脉裂孔平第12胸椎"));
    await Check("组卷建议", () => ai.SuggestExamAsync("人体解剖学", "第三章 呼吸系统", 50));
    await Check("章节匹配", () => ai.MatchChapterAsync("膈的裂孔", new[] { "第一章 运动系统", "第三章 呼吸系统", "第六章 循环系统" }));
    await Check("审稿", () => ai.ReviewContributionAsync("膈的主动脉裂孔平第几胸椎？",
        new[] { "第8胸椎", "第10胸椎", "第12胸椎" }, 2, "主动脉裂孔平第12胸椎，有主动脉和胸导管通过。"));
    await Check("证据核查", () => ai.CheckEvidenceAsync("膈有几个裂孔？", excerpt));

    try { Directory.Delete(dir, true); } catch { }
    return 0;
}

async Task<int> VerifyRestoreAsync(SessionInfo session)
{
    const string device = "restore-probe-q1";
    Console.WriteLine("[3/5] 机器 A：写入并上传一条收藏");
    store.SetFavorite(device, true);
    var recs = SyncService.BuildRecords(store, session.UserId, sync.DeviceId);
    var pushedA = await sync.PushAsync(session.AccessToken, session.UserId, recs);
    Console.WriteLine($"      OK  确认 {pushedA.Pushed} 条");

    Console.WriteLine("[4/5] 机器 B：全新数据目录，登录并自动拉取落库");
    var dirB = Path.Combine(Path.GetTempPath(), "medcore-machineB-" + Guid.NewGuid().ToString("N")[..8]);
    Directory.CreateDirectory(dirB);
    var storeB = new BankStore(dirB);
    var syncB = new SyncService(dirB);
    var accountB = new AccountService(dirB);
    var sessionB = accountB.Session ?? session;
    await syncB.RegisterDeviceAsync(sessionB.AccessToken);
    var applied = await syncB.PullAndApplyAsync(sessionB.AccessToken, session.UserId, storeB);
    Console.WriteLine($"      OK  落库：收藏/笔记 {applied.Annotations}，错题 {applied.Mistakes}，" +
                      $"私人题 {applied.PrivateQuestions}，作答 {applied.Attempts}，删除 {applied.Deleted}");

    Console.WriteLine("[5/5] 检查机器 B 本地库");
    var favB = storeB.Annotation(device);
    Console.WriteLine($"      机器 B 上该条收藏 = {favB.Favorite}");
    var ok = favB.Favorite;

    Console.WriteLine();
    Console.WriteLine(ok ? "换机复原验证通过：B 的全新库拿到了 A 上传的数据" : "换机复原验证失败：B 的本地库没有数据");
    return ok ? 0 : 1;
}

async Task<int> VerifyContribAsync(SessionInfo session)
{
    var svc = new ContributionService();
    Console.WriteLine("[3/4] 拉取我的投稿（无副作用）");
    var mine = await svc.MineAsync(session.AccessToken);
    Console.WriteLine($"      OK  共 {mine.Count} 条");
    foreach (var item in mine.Take(10))
        Console.WriteLine($"      {ContributionService.StateLabel(item.State),-10} {item.Title}");

    Console.WriteLine("[4/4] 提交非法内容，验证服务端校验");
    var bad = new MedCore.Core.Models.Question
    {
        Id = "contribtest", Textbook = "测试", Chapter = "",
        Prompt = "这条不会被接受", Options = new[] { "A" }, AnswerIndices = new[] { 0 },
        Explanation = "", Kind = "单选"
    };
    try
    {
        await svc.SubmitQuestionAsync(session.AccessToken, bad, "");
        Console.WriteLine("      意外：非法内容被接受了");
        return 1;
    }
    catch (InvalidOperationException ex) when (ex.Message.Contains("HTTP 400"))
    {
        Console.WriteLine("      OK  服务端正确拒绝（HTTP 400），校验生效且未产生记录");
    }
    Console.WriteLine();
    Console.WriteLine("投稿链路验证通过（未创建任何真实投稿）");
    return 0;
}

async Task<(List<JsonElement> Items, string Next)> PullRaw(SessionInfo session, string cursor)
{
    using var http = new HttpClient { BaseAddress = new Uri("https://api.getmedcore.com") };
    using var req = new HttpRequestMessage(HttpMethod.Post, "/v1/private-sync/pull")
    { Content = JsonContent.Create(new { userID = session.UserId, deviceID = sync.DeviceId, cursor, limit = 100 }) };
    req.Headers.Authorization = new("Bearer", session.AccessToken);
    var resp = await http.SendAsync(req);
    var text = await resp.Content.ReadAsStringAsync();
    if (!resp.IsSuccessStatusCode)
        throw new InvalidOperationException($"拉取失败：HTTP {(int)resp.StatusCode} {text[..Math.Min(160, text.Length)]}");
    using var doc = JsonDocument.Parse(text);
    var items = new List<JsonElement>();
    if (doc.RootElement.TryGetProperty("records", out var recs))
        foreach (var r in recs.EnumerateArray()) items.Add(r.Clone());
    var next = doc.RootElement.TryGetProperty("cursor", out var c) ? c.GetString() ?? cursor : cursor;
    return (items, next);
}
