using MedCore.Core.Data;

// 端到端验证：登录 → 注册设备 → 上传 → 拉取
// 用法: MedCore.SyncTest <email> <code>
if (args.Length < 2)
{
    Console.WriteLine("用法: MedCore.SyncTest <email> <code>");
    return 2;
}

var email = args[0];
var code = args[1];
var dataDir = Path.Combine(Path.GetTempPath(), "medcore-synctest-" + Guid.NewGuid().ToString("N")[..8]);
Directory.CreateDirectory(dataDir);

var account = new AccountService(dataDir);
var sync = new SyncService(dataDir);
var store = new BankStore(dataDir);

try
{
    Console.WriteLine($"[1/5] 登录 {email}");
    var session = await account.LoginWithCodeAsync(email, code);
    Console.WriteLine($"      OK  userID={session.UserId}  token={Mask(session.AccessToken)}");

    Console.WriteLine($"[2/5] 注册设备 {sync.DeviceId}");
    await sync.RegisterDeviceAsync(session.AccessToken);
    Console.WriteLine("      OK");

    Console.WriteLine("[3/5] 构造本地记录");
    store.SetFavorite("synctest:q1", true);
    store.RecordAttempt("synctest:q1", 1, false);
    store.Private.Add("私人 · 同步测试", "同步端到端验证题", new[] { "A", "B" }, 0, "仅用于验证");
    var records = SyncService.BuildRecords(store, session.UserId, sync.DeviceId);
    Console.WriteLine($"      OK  {records.Count} 条（annotation/mistake/privateQuestion）");

    Console.WriteLine("[4/5] 上传");
    var pushed = await sync.PushAsync(session.AccessToken, session.UserId, records);
    Console.WriteLine($"      OK  提交 {records.Count}，服务端确认 {pushed.Pushed}，冲突 {pushed.Competing}");

    Console.WriteLine("[5/5] 拉取");
    var pulled = await sync.PullAsync(session.AccessToken, session.UserId, "");
    Console.WriteLine($"      OK  收到 {pulled.Pulled} 条，游标={(pulled.Cursor.Length == 0 ? "(空)" : pulled.Cursor)}");

    Console.WriteLine();
    Console.WriteLine("端到端验证通过");
    return 0;
}
catch (Exception ex)
{
    Console.WriteLine();
    Console.WriteLine("验证失败: " + ex.Message);
    return 1;
}
finally
{
    try { Directory.Delete(dataDir, true); } catch { }
}

static string Mask(string token) =>
    token.Length <= 8 ? "****" : token[..4] + "…" + token[^4..];
