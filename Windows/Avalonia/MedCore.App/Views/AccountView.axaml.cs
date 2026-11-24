using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class AccountView : UserControl
{
    public AccountView()
    {
        AvaloniaXamlLoader.Load(this);
        Refresh();
    }

    private void Refresh()
    {
        var session = App.Account.Session;
        var signedIn = session is not null;
        this.FindControl<StackPanel>("LoginPanel")!.IsVisible = !signedIn;
        this.FindControl<StackPanel>("SignedPanel")!.IsVisible = signedIn;
        this.FindControl<TextBlock>("Status")!.Text = signedIn
            ? "已登录"
            : "未登录（本地题库与学习记录不受影响，可离线使用）";
        if (signedIn)
        {
            this.FindControl<TextBlock>("AccountLabel")!.Text = $"账号 ID：{session!.UserId}";
            this.FindControl<TextBlock>("AccountEmail")!.Text = "正在获取邮箱…";
            this.FindControl<TextBlock>("DeviceLabel")!.Text = $"本机设备 ID：{App.Sync.DeviceId}";
            _ = LoadOverviewAsync();
        }
    }

    private async Task LoadOverviewAsync()
    {
        try
        {
            var o = await App.Account.OverviewAsync();
            this.FindControl<TextBlock>("AccountEmail")!.Text =
                string.IsNullOrEmpty(o.Email) ? "（服务端未返回邮箱）" : $"邮箱：{o.Email}";
        }
        catch (Exception ex)
        {
            this.FindControl<TextBlock>("AccountEmail")!.Text = $"获取账号信息失败：{ex.Message}";
        }
    }

    private string Email() => this.FindControl<TextBox>("EmailBox")!.Text?.Trim() ?? "";

    private void Say(string text) => this.FindControl<TextBlock>("Message")!.Text = text;

    private async void OnRequestCode(object? sender, RoutedEventArgs e)
    {
        var email = Email();
        if (email.Length == 0) { Say("请先填写邮箱。"); return; }
        Say("正在发送…");
        try
        {
            await App.Account.RequestCodeAsync(email);
            Say("验证码已发送，请查收邮箱。");
        }
        catch (Exception ex) { Say(ex.Message); }
    }

    private async void OnLoginCode(object? sender, RoutedEventArgs e)
    {
        var email = Email();
        var code = this.FindControl<TextBox>("CodeBox")!.Text?.Trim() ?? "";
        if (email.Length == 0 || code.Length != 6) { Say("请填写邮箱和 6 位验证码。"); return; }
        Say("正在登录…");
        try
        {
            await App.Account.LoginWithCodeAsync(email, code);
            Refresh();
        }
        catch (Exception ex) { Say(ex.Message); }
    }

    private async void OnLoginPassword(object? sender, RoutedEventArgs e)
    {
        var email = Email();
        var password = this.FindControl<TextBox>("PasswordBox")!.Text ?? "";
        if (email.Length == 0 || password.Length < 8) { Say("请填写邮箱，密码至少 8 位。"); return; }
        Say("正在登录…");
        try
        {
            await App.Account.LoginWithPasswordAsync(email, password);
            Refresh();
        }
        catch (Exception ex) { Say(ex.Message); }
    }

    private async void OnRefresh(object? sender, RoutedEventArgs e) => await LoadOverviewAsync();

    private async void OnRegisterDevice(object? sender, RoutedEventArgs e)
    {
        var session = App.Account.Session;
        if (session is null) { Say("请先登录。"); return; }
        try
        {
            await App.Sync.RegisterDeviceAsync(session.AccessToken);
            this.FindControl<TextBlock>("SyncMessage")!.Text = "本机设备注册成功，可以开始同步。";
        }
        catch (Exception ex) { this.FindControl<TextBlock>("SyncMessage")!.Text = ex.Message; }
    }

    private async void OnPush(object? sender, RoutedEventArgs e)
    {
        var session = App.Account.Session;
        if (session is null) { Say("请先登录。"); return; }
        try
        {
            var records = SyncService.BuildRecords(App.Store, session.UserId, App.Sync.DeviceId);
            var result = await App.Sync.PushAsync(session.AccessToken, session.UserId, records);
            this.FindControl<TextBlock>("SyncMessage")!.Text =
                $"上传完成：提交 {records.Count} 条，服务端确认 {result.Pushed} 条，冲突 {result.Competing} 条。";
        }
        catch (Exception ex) { this.FindControl<TextBlock>("SyncMessage")!.Text = ex.Message; }
    }

    private async void OnPull(object? sender, RoutedEventArgs e)
    {
        var session = App.Account.Session;
        if (session is null) { Say("请先登录。"); return; }
        try
        {
            var result = await App.Sync.PullAsync(session.AccessToken, session.UserId, "");
            this.FindControl<TextBlock>("SyncMessage")!.Text =
                $"拉取完成：收到 {result.Pulled} 条记录，游标 {(result.Cursor.Length == 0 ? "(空)" : result.Cursor)}。";
        }
        catch (Exception ex) { this.FindControl<TextBlock>("SyncMessage")!.Text = ex.Message; }
    }

    private async void OnLogout(object? sender, RoutedEventArgs e)
    {
        await App.Account.LogoutAsync();
        Refresh();
    }
}
