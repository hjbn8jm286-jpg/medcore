using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using MedCore.Portable.Localization;

namespace MedCore.App.Views;

// Responsive Mac settings rail. Share the actual native settings/account/AI implementations;
// unsupported platform functions never receive dummy toggles that pretend to do work.
internal sealed class MacSettingsWorkspace : UserControl
{
    internal static readonly string[] PageKeys=["学习偏好","全智能模式","语言与外观","账号与同步","通知与权限","关于 MedCore"];
    readonly ContentControl pane=new(){Name="SettingsDetail"};
    readonly SettingsView study=new("study");
    readonly SettingsView appearance=new("appearance");
    readonly ListBox nav=new(){Name="SettingsMacNavigation",Background=Brushes.Transparent};
    readonly TextBlock title=new(){Text="设置",FontSize=16,FontWeight=FontWeight.SemiBold,Margin=new Thickness(10,8,10,10)};
    readonly ColumnDefinition rail=new(new GridLength(195));
    public MacSettingsWorkspace()
    {
        Name="MacSettingsWorkspace";
        var shell=new Grid();
        shell.ColumnDefinitions.Add(rail);shell.ColumnDefinitions.Add(new ColumnDefinition(GridLength.Star));
        var menu=new DockPanel {Margin=new Thickness(8,8,8,0)};
        DockPanel.SetDock(title,Dock.Top);menu.Children.Add(title);menu.Children.Add(nav);
        shell.Children.Add(new Border{BorderBrush=Brushes.LightGray,BorderThickness=new Thickness(0,0,1,0),Child=menu});
        Grid.SetColumn(pane,1);shell.Children.Add(pane);Content=shell;
        SizeChanged+=(_,e)=>rail.Width=new GridLength(e.NewSize.Width<720?160:195);
        foreach(var key in PageKeys){var item=new ListBoxItem{Content=key,Tag=key};AutomationProperties.SetName(item,key);nav.Items.Add(item);}
        nav.SelectionChanged+=(_,_)=>Open(nav.SelectedIndex);
        nav.SelectedIndex=0;
    }
    public void ConfigureLanguage(string language,Func<string,bool> change)=>appearance.ConfigureLanguage(language,change);
    public void UseLocale(InterfaceCatalog catalog)
    {
        title.Text=catalog.Text("设置");
        foreach(var item in nav.Items.OfType<ListBoxItem>()) if(item.Tag is string key)
        {
            item.Content=catalog.Text(key);
            AutomationProperties.SetName(item,(string)item.Content);
        }
    }
    void Open(int page)
    {
        pane.Content=page switch
        {
            0=>study,
            1=>new AiView(),
            2=>appearance,
            3=>new AccountView(),
            4=>PlatformStatus(),
            5=>About(),
            _=>null
        };
    }
    static Control PlatformStatus()
    {
        var layout=new StackPanel{Margin=new Thickness(24),Spacing=12};
        layout.Children.Add(new TextBlock{Text="通知与权限",FontSize=20,FontWeight=FontWeight.SemiBold});
        layout.Children.Add(new TextBlock{Text="通知权限由系统设置管理。此版本尚未接入学习提醒。",TextWrapping=TextWrapping.Wrap});
        return layout;
    }
    static Control About()
    {
        var layout=new StackPanel{Margin=new Thickness(24),Spacing=12};
        layout.Children.Add(new TextBlock{Text="关于 MedCore",FontSize=20,FontWeight=FontWeight.SemiBold});
        var version=typeof(MacSettingsWorkspace).Assembly.GetName().Version?.ToString(3)??"—";
        var assemblyInfo=typeof(MacSettingsWorkspace).Assembly.GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute),false)
            .OfType<System.Reflection.AssemblyInformationalVersionAttribute>().SingleOrDefault()?.InformationalVersion;
        layout.Children.Add(new TextBlock{Text=$"应用版本：{version}"});
        if(assemblyInfo?.Split('+').ElementAtOrDefault(1) is string build)layout.Children.Add(new TextBlock{Text=$"构建号：{build.Split('.')[0]}"});
        return layout;
    }
}
