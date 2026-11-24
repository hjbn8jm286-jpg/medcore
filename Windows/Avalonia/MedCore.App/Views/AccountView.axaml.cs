using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;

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

    private async void OnLogout(object? sender, RoutedEventArgs e)
    {
        await App.Account.LogoutAsync();
        Refresh();
    }
}
