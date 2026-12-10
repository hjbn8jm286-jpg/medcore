using System.Diagnostics;
using Avalonia.Controls;
using Avalonia.LogicalTree;

namespace MedCore.App.Views;

public partial class LoginWindow
{
    private void AddReleaseAppleLogin()
    {
        var account=App.Account;
        if(this.FindControl<TextBlock>("Message")?.GetLogicalParent() is not StackPanel layout) return;
        var row=new StackPanel {Orientation=Avalonia.Layout.Orientation.Horizontal,Spacing=8};
        var apple=new Button{Name="AppleReleaseLogin",Content="使用 Apple 登录",IsVisible=false};
        var cancel=new Button{Content="取消",IsVisible=false};
        row.Children.Add(apple);
        row.Children.Add(cancel);
        layout.Children.Insert(layout.Children.Count-1,row);
        var lifetime=new CancellationTokenSource();
        CancellationTokenSource? attempt=null;
        Closed+=(_,_)=>{lifetime.Cancel(); attempt?.Cancel();};
        Opened+=async (_,_)=>{ apple.IsVisible=await account.LinuxAppleAvailableAsync(lifetime.Token); };
        cancel.Click+=(_,_)=>attempt?.Cancel();
        apple.Click+=async (_,_)=>{
            if(_busy||lifetime.IsCancellationRequested||!CheckTerms()) return;
            using var stop=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            attempt=stop; apple.IsEnabled=false; cancel.IsVisible=true;
            SetBusy(true);
            try
            {
                Info("请在浏览器中完成 Apple 授权，然后返回 MedCore。");
                bool StillCurrent()=>!stop.IsCancellationRequested && ReferenceEquals(account,App.Account) &&
                  new LinuxSavedSelection(App.UserDataDirectory).Read(account.Origin)?.RemovalPending!=true;
                bool Open(Uri url)
                {
                    if (stop.IsCancellationRequested || url.Scheme!=Uri.UriSchemeHttps ||
                        url.Host!="appleid.apple.com" || url.AbsolutePath!="/auth/authorize" ||
                        !url.IsDefaultPort || url.UserInfo.Length!=0) return false;
                    try
                    {
                        using var process=Process.Start(new ProcessStartInfo(url.AbsoluteUri){UseShellExecute=true});
                        return true;
                    }
                    catch (Exception ex) when(ex is System.ComponentModel.Win32Exception or InvalidOperationException or PlatformNotSupportedException)
                    { return false; }
                }
                bool signedIn=await account.LoginWithLinuxAppleAsync(Open,StillCurrent,stop.Token);
                if(lifetime.IsCancellationRequested)return;
                if(signedIn && ReferenceEquals(account,App.Account)){await AfterAuthAsync();return;}
                if(stop.IsCancellationRequested)Info("已取消 Apple 登录。");
                else Error("Apple 登录未完成，请重试或使用邮箱。");
            }
            catch (OperationCanceledException){ if(!lifetime.IsCancellationRequested) Info("已取消 Apple 登录。"); }
            finally
            {
                attempt=null;
                if(!lifetime.IsCancellationRequested) {SetBusy(false); apple.IsEnabled=true; cancel.IsVisible=false;}
            }
        };
    }
}
