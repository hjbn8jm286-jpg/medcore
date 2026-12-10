using System.Net;

namespace MedCore.Core.Data;

public sealed partial class AccountService
{
    private static readonly HttpClient AppleAvailability = new(new HttpClientHandler {
        AllowAutoRedirect=false, UseCookies=false
    }) {Timeout=TimeSpan.FromSeconds(4)};
    private AppleReleaseHandoffClient? pendingAppleRelease;

    public async Task<bool> LinuxAppleAvailableAsync(CancellationToken ct)
    {
        if (!OperatingSystem.IsLinux() || Origin != AppleReleaseHandoffClient.ServiceOrigin) return false;
        try
        {
            using var response = await AppleAvailability.GetAsync(Origin+"/v1/auth/apple/desktop/status",
                HttpCompletionOption.ResponseHeadersRead,ct).ConfigureAwait(false);
            return response.StatusCode==HttpStatusCode.NoContent;
        }
        catch(Exception ex) when(ex is HttpRequestException or OperationCanceledException) { return false; }
    }

    public async Task<bool> LoginWithLinuxAppleAsync(Func<Uri,bool> openBrowser, Func<bool> stillCurrent,
        CancellationToken ct)
    {
        if (!OperatingSystem.IsLinux() || Origin != AppleReleaseHandoffClient.ServiceOrigin || !stillCurrent())
            return false;
        await _sessionTransition.WaitAsync(ct).ConfigureAwait(false);
        int generation;
        AppleReleaseHandoffClient proof;
        bool Eligible() => !ct.IsCancellationRequested && stillCurrent() && Session is null && !_forgetPending &&
            _selectedVaultScope is null;
        try
        {
            if (!Eligible() || pendingAppleRelease is not null) return false;
            generation=_sessionGeneration;
            proof=new AppleReleaseHandoffClient(
                ()=>Eligible() && Volatile.Read(ref _sessionGeneration)==generation
                    ? new AppleReleaseHandoffClient.Scope(generation,null)
                    : new AppleReleaseHandoffClient.Scope(-1,null), enabled:true);
            pendingAppleRelease=proof;
        }
        finally { _sessionTransition.Release(); }

        try
        {
            using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);
            deadline.CancelAfter(TimeSpan.FromMinutes(2));
            var prepared = await proof.PrepareAsync(deadline.Token).ConfigureAwait(false);
            if (prepared is null || !Eligible() || !openBrowser(prepared.Authorize)) return false;
            while(!deadline.IsCancellationRequested)
            {
                var result=await proof.PollAsync(prepared.Transaction,deadline.Token).ConfigureAwait(false);
                if(result.Status==AppleReleaseHandoffClient.Status.Pending)
                { await Task.Delay(TimeSpan.FromSeconds(2),deadline.Token).ConfigureAwait(false); continue; }
                if(result.Status!=AppleReleaseHandoffClient.Status.Ready || result.Candidate is not {} candidate) return false;
                await _sessionTransition.WaitAsync(deadline.Token).ConfigureAwait(false);
                try
                {
                    if(!Eligible() || generation!=_sessionGeneration || !ReferenceEquals(proof,pendingAppleRelease) ||
                       !CanOpenProfile(candidate,Origin)) return false;
                    SessionRestoredOffline=false;
                    Session=candidate;
                    unchecked{_sessionGeneration++;}
                    return true;
                }
                finally {_sessionTransition.Release();}
            }
            return false;
        }
        catch (OperationCanceledException){return false;}
        finally
        {
            await _sessionTransition.WaitAsync().ConfigureAwait(false);
            try { if(ReferenceEquals(proof,pendingAppleRelease)) pendingAppleRelease=null; }
            finally { _sessionTransition.Release(); proof.Dispose(); }
        }
    }
}
