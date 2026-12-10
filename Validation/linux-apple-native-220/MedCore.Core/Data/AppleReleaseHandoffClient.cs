using System.Buffers;
using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MedCore.Core.Data;

// Native client calls the fixed MedCore HTTPS origin; no browser callback data is accepted from the OS.
// The owner must revalidate Scope under AccountService's transition lock when publishing.
internal sealed class AppleReleaseHandoffClient : IDisposable
{
    internal readonly record struct Scope(long Generation, string? ExpectedOwner);
    internal sealed record Prepared(string Transaction, Uri Authorize)
    { public override string ToString() => "[Prepared Apple handoff]"; }
    internal enum Status { Denied, Pending, Ready, Canceled }
    internal sealed record Outcome(Status Status, Scope? Scope=null, SessionInfo? Candidate=null)
    { public override string ToString() => Status.ToString(); }
    private sealed class Flow(Scope scope, byte[] verifier, byte[] nonce, long started)
    {
        internal readonly Scope Owner=scope;
        internal readonly byte[] Verifier=verifier, Nonce=nonce;
        internal readonly CancellationTokenSource Stop=new();
        internal readonly long Started=started;
        internal int Ttl, Busy;
        internal long? RetryAt;
        internal int RetrySeconds;
        internal string? Id;
    }

    internal const string ServiceOrigin="https://api.getmedcore.com";
    private const string AppleURL="https://appleid.apple.com/auth/authorize?client_id=app.medcore.web";
    private const string ReturnURL="https://api.getmedcore.com/v1/auth/apple/web/callback";
    private readonly bool enabled;
    private readonly Func<Scope> scope;
    private readonly TimeProvider clock;
    private readonly HttpClient client;
    private readonly object gate=new();
    private bool disposed;
    private Flow? current;

    internal AppleReleaseHandoffClient(Func<Scope> currentScope,
                                      TimeProvider? clock=null, bool enabled=false)
    {
        this.enabled=enabled;
        scope=currentScope;
        this.clock=clock??TimeProvider.System;
        client=new HttpClient(new HttpClientHandler { AllowAutoRedirect=false, UseCookies=false }) {BaseAddress=new Uri(ServiceOrigin),Timeout=TimeSpan.FromSeconds(5)};
    }

    private static string Base64 => Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
        .TrimEnd('=').Replace('+','-').Replace('/','_');
    private static byte[] NewNonce() => Encoding.ASCII.GetBytes(Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(32)));
    private static byte[] NewVerifier() => Encoding.ASCII.GetBytes(Base64);
    private bool Live(Flow f) => !disposed && ReferenceEquals(current,f) && f.Owner==scope() && !f.Stop.IsCancellationRequested &&
        clock.GetElapsedTime(f.Started)<TimeSpan.FromSeconds(f.Ttl==0?120:f.Ttl);
    private static bool Id(string? value) => value is {Length:43} &&
        value.All(c=>c is >= 'a' and <= 'z' or >= 'A' and <= 'Z' or >= '0' and <= '9' or '-' or '_');

    internal async Task<Prepared?> PrepareAsync(CancellationToken ct=default)
    {
        Flow mine;
        lock(gate)
        {
            if(!enabled||disposed||current is not null||ct.IsCancellationRequested)return null;
            mine=new Flow(scope(),NewVerifier(),NewNonce(),clock.GetTimestamp());
            current=mine;
        }
        bool retained=false;
        try
        {
            using var linked=CancellationTokenSource.CreateLinkedTokenSource(ct,mine.Stop.Token);
            string proof, hash;
            lock(gate)
            {
                if(!Live(mine))return null;
                proof=Convert.ToHexStringLower(SHA256.HashData(mine.Verifier));
                hash=Convert.ToHexStringLower(SHA256.HashData(mine.Nonce));
            }
            using var reply=await Post("desktop/prepare",new {challenge=proof},linked.Token);
            if(reply.StatusCode!=HttpStatusCode.Created)return null;
            using var doc=await ReadObject(reply,linked.Token);
            var result=doc.RootElement;
            if(!Fields(result,"transaction","state","expiresIn")||
                Value(result,"transaction") is not {} tx||!Id(tx)||
                Value(result,"state") is not {} state||!state.StartsWith("desktop.",StringComparison.Ordinal)||
                !Id(state[8..])||state[8..]==tx||!result.GetProperty("expiresIn").TryGetInt32(out int ttl)||ttl is <1 or >300)
                return null;
            lock(gate)
            {
                if(!Live(mine)||ct.IsCancellationRequested||clock.GetElapsedTime(mine.Started)>=TimeSpan.FromSeconds(ttl))return null;
                mine.Id=tx;mine.Ttl=ttl;
                var url=new Uri(AppleURL+"&redirect_uri="+Uri.EscapeDataString(ReturnURL)+
                    "&response_type=code&response_mode=form_post&nonce="+hash+"&state="+Uri.EscapeDataString(state));
                retained=true;
                return new Prepared(tx,url);
            }
        }
        catch(Exception e) when (Expected(e)){return null;}
        finally {if(!retained)Abandon(mine);}
    }

    internal async Task<Outcome> PollAsync(string tx, CancellationToken ct=default)
    {
        Flow mine;
        string verifier;
        lock(gate)
        {
            if(current is not {} pending || pending.Id!=tx || !Id(tx))return new(Status.Denied);
            if(!Live(pending) || ct.IsCancellationRequested) { Abandon(pending); return new(Status.Canceled); }
            if(Interlocked.Exchange(ref pending.Busy,1)!=0)return new(Status.Pending);
            if(pending.RetryAt is long last && clock.GetElapsedTime(last)<TimeSpan.FromSeconds(pending.RetrySeconds))
            {pending.Busy=0;return new(Status.Pending);}
            mine=pending;
            verifier=Encoding.ASCII.GetString(mine.Verifier);
        }
        bool retained=false;
        try
        {
            using var linked=CancellationTokenSource.CreateLinkedTokenSource(ct,mine.Stop.Token);
            using var claim=await Post("desktop/claim",new {transaction=tx,verifier},linked.Token);
            if(claim.StatusCode==HttpStatusCode.Accepted)
            {
                lock(gate)
                {
                    if(!Live(mine)||ct.IsCancellationRequested)return new(Status.Canceled);
                    mine.RetryAt=clock.GetTimestamp();
                    mine.RetrySeconds=Math.Clamp((int)(claim.Headers.RetryAfter?.Delta?.TotalSeconds??2),1,10);
                    retained=true;
                    return new(Status.Pending);
                }
            }
            if(claim.StatusCode!=HttpStatusCode.OK)return new(Status.Denied);
            using var doc=await ReadObject(claim,linked.Token);
            var body=doc.RootElement;
            if(Fields(body,"status")&&Value(body,"status")=="denied")return new(Status.Denied);
            if(!Fields(body,"status","authorizationCode")||Value(body,"status")!="ready"||
                Value(body,"authorizationCode") is not {Length:>0 and <=2048} code||
                code.Any(ch=>ch<=32||ch>=127))return new(Status.Denied);
            string nonce;
            lock(gate)
            {
                if(!Live(mine)||ct.IsCancellationRequested)return new(Status.Canceled);
                nonce=Encoding.ASCII.GetString(mine.Nonce);
            }
            using var exchange=await Post("",new {flow="web",authorizationCode=code,nonce},linked.Token,renewal:true);
            if(exchange.StatusCode!=HttpStatusCode.OK)return new(Status.Denied);
            using var signed=await ReadObject(exchange,linked.Token);
            var response=signed.RootElement;
            if(!(Fields(response,"userID","accessToken")||Fields(response,"userID","accessToken","renewalProof"))||
                !Credential(Value(response,"userID"),1024)||!Credential(Value(response,"accessToken"),2048))return new(Status.Denied);
            string owner=Value(response,"userID")!, token=Value(response,"accessToken")!;
            string? renewal=Value(response,"renewalProof");
            if(response.TryGetProperty("renewalProof",out _)&&!Credential(renewal,2048))return new(Status.Denied);
            lock(gate)
            {
                if(!Live(mine)||ct.IsCancellationRequested)return new(Status.Canceled);
                if(mine.Owner.ExpectedOwner is {} expected&&owner!=expected)return new(Status.Denied);
                return new Outcome(Status.Ready,mine.Owner,new SessionInfo(owner,token,renewal,ServiceOrigin));
            }
        }
        catch(OperationCanceledException){return new(Status.Canceled);}
        catch(Exception e) when(Expected(e)){return new(Status.Denied);}
        finally
        {
            if(!retained)Abandon(mine);
            else Volatile.Write(ref mine.Busy,0);
        }
    }

    private static bool Credential(string? s,int max) => !string.IsNullOrWhiteSpace(s)&&s.Length<=max&&s==s.Trim()&&!s.Any(char.IsControl);
    private static bool Fields(JsonElement e,params string[] keys)
    {
        if(e.ValueKind!=JsonValueKind.Object)return false;
        var seen=new HashSet<string>(StringComparer.Ordinal);
        foreach(var field in e.EnumerateObject())
            if(!keys.Contains(field.Name,StringComparer.Ordinal)||!seen.Add(field.Name))return false;
        return seen.Count==keys.Length;
    }
    private static string? Value(JsonElement obj,string name)=>obj.TryGetProperty(name,out var v)&&v.ValueKind==JsonValueKind.String?v.GetString():null;
    private static bool Expected(Exception e)=>e is HttpRequestException or OperationCanceledException or IOException or JsonException or InvalidOperationException;
    private async Task<HttpResponseMessage> Post(string suffix,object payload,CancellationToken ct,bool renewal=false)
    {
        ct.ThrowIfCancellationRequested();
        using var req=new HttpRequestMessage(HttpMethod.Post,"/v1/auth/apple"+(suffix==""?"":"/"+suffix))
            {Content=JsonContent.Create(payload)};
        if(renewal)req.Headers.Add("MedCore-Session-Renewal","1");
        return await client.SendAsync(req,HttpCompletionOption.ResponseHeadersRead,ct);
    }
    private static async Task<JsonDocument> ReadObject(HttpResponseMessage reply,CancellationToken ct)
    {
        const int limit=8192;
        if(reply.Content.Headers.ContentLength>limit||reply.Content.Headers.ContentType?.MediaType!="application/json")
            throw new JsonException("Invalid handoff response");
        byte[] buffer=ArrayPool<byte>.Shared.Rent(limit+1);
        try
        {
            using var body=await reply.Content.ReadAsStreamAsync(ct);
            int read=0;
            while(read<=limit)
            {
                int count=await body.ReadAsync(buffer.AsMemory(read,limit+1-read),ct);
                if(count==0)break;
                read+=count;
            }
            if(read>limit)throw new JsonException("Oversized handoff response");
            using var parsed=JsonDocument.Parse(buffer.AsMemory(0,read),new JsonDocumentOptions{MaxDepth=4});
            return JsonDocument.Parse(parsed.RootElement.GetRawText(),new JsonDocumentOptions{MaxDepth=4});
        }
        finally {ArrayPool<byte>.Shared.Return(buffer,clearArray:true);}
    }
    private void Abandon(Flow mine)
    {
        lock(gate)
        {
            if(!ReferenceEquals(current,mine))return;
            current=null;
            CryptographicOperations.ZeroMemory(mine.Verifier);
            CryptographicOperations.ZeroMemory(mine.Nonce);
        }
        mine.Stop.Cancel();
    }
    internal void Cancel()
    {
        Flow? active;
        lock(gate)active=current;
        if(active is not null)Abandon(active);
    }
    public void Dispose(){lock(gate)disposed=true;Cancel();client.Dispose();}
}
