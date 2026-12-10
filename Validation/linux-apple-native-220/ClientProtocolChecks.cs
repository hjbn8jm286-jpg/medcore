using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MedCore.Core.Data;
using Flow = MedCore.Core.Data.AppleReleaseHandoffClient;

static void Check(bool ok, string label)
{
    if (!ok) throw new Exception(label);
    Console.WriteLine("PASS "+label);
}
var clock=new ManualClock();
var fixture=new Fixture();
var scope=new Flow.Scope(7,"fixture-owner");
using var app=new Flow(()=>scope,fixture,clock,enabled:true);
var a=(await app.PrepareAsync())!;
Check(a.Authorize.Host=="appleid.apple.com" && a.Authorize.AbsolutePath=="/auth/authorize","browser points only to Apple authorize");
Check((await app.PollAsync(a.Transaction)).Status==Flow.Status.Pending,"closed or unfinished tab stays pending");
clock.Advance(120);
Check((await app.PollAsync(a.Transaction)).Status==Flow.Status.Canceled && fixture.Exchanges==0,"no callback expires without a session");
var b=(await app.PrepareAsync())!;
Check(b.Transaction!=a.Transaction, "fresh attempt is independent");
fixture.Mode="denied";
Check((await app.PollAsync(b.Transaction)).Status==Flow.Status.Denied && fixture.Exchanges==0,"Apple Cancel does not exchange or publish");
var c=(await app.PrepareAsync())!;
fixture.Mode="block";
var late=app.PollAsync(c.Transaction);
await fixture.InClaim.Task;
app.Cancel();
fixture.ReleaseClaim.TrySetResult();
var ignored=await late;
Check((ignored.Status is Flow.Status.Canceled or Flow.Status.Denied) && fixture.Exchanges==0,"local cancellation discards late browser completion");
var d=(await app.PrepareAsync())!;
fixture.Mode="ready";
var accepted=await app.PollAsync(d.Transaction);
Check(accepted.Status==Flow.Status.Ready && accepted.Candidate?.UserId=="fixture-owner" && fixture.Exchanges==1,"fresh retry returns verified candidate only");
Check(SHA256.HashData(Encoding.ASCII.GetBytes(fixture.RawNonce!)).SequenceEqual(Convert.FromHexString(
    d.Authorize.Query.Split('&').Single(s=>s.StartsWith("nonce="))[6..])),"browser hash and private exchange nonce match");
Check((await app.PollAsync(d.Transaction)).Status==Flow.Status.Denied && fixture.Exchanges==1,"completed transaction cannot be reused");
var e=(await app.PrepareAsync())!;
scope=new Flow.Scope(8,"different-owner");
Check((await app.PollAsync(e.Transaction)).Status==Flow.Status.Canceled && fixture.Exchanges==1,"late result cannot survive profile change");

sealed class ManualClock : TimeProvider
{
    private long tick;
    public override long TimestampFrequency=>1;
    public override long GetTimestamp()=>tick;
    public void Advance(int seconds)=>tick+=seconds;
}
sealed class Fixture : HttpMessageHandler
{
    public string Mode="pending";
    public int Exchanges;
    public string? RawNonce;
    private string? proof;
    public readonly TaskCompletionSource InClaim=new(TaskCreationOptions.RunContinuationsAsynchronously);
    public readonly TaskCompletionSource ReleaseClaim=new(TaskCreationOptions.RunContinuationsAsynchronously);
    private static string Selector()=>Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)).TrimEnd('=').Replace('+','-').Replace('/','_');
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req,CancellationToken ct)
    {
        if(req.RequestUri?.GetLeftPart(UriPartial.Authority)!=Flow.ServiceOrigin) throw new Exception("Unexpected host");
        using var body=JsonDocument.Parse(await req.Content!.ReadAsStringAsync(ct));
        HttpResponseMessage Json(HttpStatusCode status,object data)=>new(status){Content=JsonContent.Create(data)};
        switch(req.RequestUri.AbsolutePath)
        {
            case "/v1/auth/apple/desktop/prepare":
                proof=body.RootElement.GetProperty("challenge").GetString();
                return Json(HttpStatusCode.Created,new{transaction=Selector(),state="desktop."+Selector(),expiresIn=120});
            case "/v1/auth/apple/desktop/claim":
                var v=body.RootElement.GetProperty("verifier").GetString()!;
                if(Convert.ToHexStringLower(SHA256.HashData(Encoding.ASCII.GetBytes(v)))!=proof) throw new Exception("Wrong proof");
                if(Mode=="pending") return new HttpResponseMessage(HttpStatusCode.Accepted);
                if(Mode=="denied") return Json(HttpStatusCode.OK,new{status="denied"});
                if(Mode=="block"){InClaim.TrySetResult();await ReleaseClaim.Task;}
                return Json(HttpStatusCode.OK,new{status="ready",authorizationCode="synthetic-code"});
            case "/v1/auth/apple":
                Exchanges++;
                RawNonce=body.RootElement.GetProperty("nonce").GetString();
                return Json(HttpStatusCode.OK,new{userID="fixture-owner",accessToken="test-token",renewalProof="test-renewal"});
            default: throw new Exception("Unexpected route");
        }
    }
}
