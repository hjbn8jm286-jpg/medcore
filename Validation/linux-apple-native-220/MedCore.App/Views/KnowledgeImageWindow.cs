using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Controls.Primitives;

namespace MedCore.App.Views;

internal sealed class KnowledgeImageWindow : Window
{
    sealed record Item(string Id,string Language,string Title,string Attribution,string File,string Sha256,string OriginalSha256,bool LocalStudyOnly);
    static readonly string Root=Path.Combine(AppContext.BaseDirectory,"Assets","LocalKnowledgeImages");
    static readonly Lazy<Item[]> Entries=new(LoadCatalog);
    readonly Image picture=new(){Name="KnowledgeImage",Stretch=Stretch.Uniform,
        HorizontalAlignment=HorizontalAlignment.Left,VerticalAlignment=VerticalAlignment.Top};
    readonly ScrollViewer preview=new(){HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
    readonly TextBlock info=new(){Name="PictureAttribution",TextWrapping=TextWrapping.Wrap,Opacity=.75};
    readonly Slider zoom=new(){Minimum=1,Maximum=4,Value=1,Width=160};
    readonly TextBlock ratio=new(){Text="100%"};
    readonly TextBlock status=new(){Name="ImageStatus",TextWrapping=TextWrapping.Wrap};
    readonly ComboBox picker=new(){Name="KnowledgeImagePicker",HorizontalAlignment=HorizontalAlignment.Stretch};
    Bitmap? image;
    string? selectedId;
    public KnowledgeImageWindow(string language)
    {
        bool en=language=="en";
        Title=en?"Image resources":"图片资源";
        Width=800;Height=690;MinWidth=370;MinHeight=340;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;
        var shell=new DockPanel{Margin=new Thickness(19),LastChildFill=true};
        var top=new StackPanel{Spacing=8,Margin=new Thickness(0,0,0,12)};
        top.Children.Add(new TextBlock{Text=en?"Public knowledge · local images":"公共知识点库 · 本机图片",FontSize=17,FontWeight=FontWeight.SemiBold});
        if(language=="zh-Hant")top.Children.Add(new TextBlock{Text="目前顯示簡體中文圖片。",Opacity=.7});
        var controls=new StackPanel{Orientation=Orientation.Horizontal,Spacing=9};
        controls.Children.Add(new TextBlock{Text=en?"Zoom":"缩放",VerticalAlignment=VerticalAlignment.Center});
        controls.Children.Add(zoom);controls.Children.Add(ratio);
        var fit=new Button {Name="ImageFit",Content=en?"Fit":"适合窗口"};
        fit.Click+=(_,_)=>zoom.Value=1;controls.Children.Add(fit);
        top.Children.Add(picker);top.Children.Add(controls);top.Children.Add(status);
        DockPanel.SetDock(top,Dock.Top);shell.Children.Add(top);
        info.Margin=new Thickness(0,10,0,0);
        DockPanel.SetDock(info,Dock.Bottom);shell.Children.Add(info);
        preview.Content=picture;shell.Children.Add(preview);Content=shell;
        var code=language switch {"en"=>"en","zh-Hans" or "zh-Hant"=>"zh-Hans",_=>null};
        var rows=Entries.Value.Where(x=>x.Language==code).OrderBy(x=>x.Id,StringComparer.Ordinal).ToArray();
        picker.ItemsSource=rows.Select(x=>x.Title).ToArray();
        AutomationProperties.SetName(picker,en?"Image":"图片");
        picker.SelectionChanged+=(_,_)=>{
            if(picker.SelectedIndex<0)return;
            var entry=rows[picker.SelectedIndex];
            selectedId=entry.Id;
            ShowImage(entry,en);
        };
        zoom.PropertyChanged+=(_,ob)=>{if(ob.Property==RangeBase.ValueProperty)Resize();};
        preview.SizeChanged+=(_,_)=>Resize();
        Closed+=(_,_)=>{picture.Source=null;image?.Dispose();image=null;};
        if(rows.Length>0)picker.SelectedIndex=0;
        else
        {
            controls.IsVisible=false;picker.IsVisible=false;
            status.Text=code is null?"此界面语言暂无已核对图片，请切换为简体中文或 English。":
                en?"No verified local image resources.":"暂无已核验的本机图片资源。";
        }
    }
    void Resize()
    {
        ratio.Text=$"{(int)(zoom.Value*100)}%";
        if(image is null||preview.Bounds.Width<10)return;
        var extent=image.Size;
        if(extent.Width<=0||extent.Height<=0)return;
        var fit=Math.Min(preview.Bounds.Width-16, Math.Max(30,preview.Bounds.Height-8)*extent.Width/extent.Height);
        picture.Width=Math.Max(1,fit)*zoom.Value;
        picture.Height=picture.Width*extent.Height/extent.Width;
    }
    void ShowImage(Item entry,bool en)
    {
        picture.Source=null;image?.Dispose();image=null;status.Text="";
        info.Text=entry.Attribution;
        var data=ReadFixed(Path.Combine(Root,entry.File),16_000_000);
        if(data is null||Hash(data)!=entry.Sha256)
        {
            status.Text=en?"Image resource missing or invalid":"图片资源缺失或校验未通过";
            return;
        }
        try
        {
            using var stream=new MemoryStream(data,writable:false);
            image=new Bitmap(stream);
            if(image.PixelSize.Width>5200||image.PixelSize.Height>6500)throw new InvalidDataException();
            AutomationProperties.SetName(picture,entry.Title);
            picture.Source=image;zoom.Value=1;Resize();
        }
        catch(Exception e)when(e is IOException or InvalidOperationException or ArgumentException or NotSupportedException)
        {
            picture.Source=null;image?.Dispose();image=null;
            status.Text=en?"Image resource missing or invalid":"图片资源缺失或校验未通过";
        }
    }
    static string Hash(byte[] n)=>Convert.ToHexStringLower(SHA256.HashData(n));
    static bool LooksLikeHash(string s)=>s is {Length:64}&&s.All(c=>c is >='0' and <='9' or >='a' and <='f');
    static byte[]? ReadFixed(string p,int max)
    {
        var file=new FileInfo(p);
        if(!file.Exists||file.Length<1||file.Length>max||file.Attributes.HasFlag(FileAttributes.ReparsePoint))return null;
        var bytes=File.ReadAllBytes(p);
        return bytes.Length==file.Length?bytes:null;
    }
    static Item[] LoadCatalog()
    {
        try
        {
            var pin=typeof(KnowledgeImageWindow).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
                .SingleOrDefault(a=>a.Key=="MedCoreLocalKnowledgeImagePin")?.Value;
            if(string.IsNullOrEmpty(pin)||!LooksLikeHash(pin)||!Directory.Exists(Root)||
                File.GetAttributes(Root).HasFlag(FileAttributes.ReparsePoint))return [];
            var data=ReadFixed(Path.Combine(Root,"manifest.json"),64_000);
            if(data is null||Hash(data)!=pin)return [];
            var rows=JsonSerializer.Deserialize<Item[]>(data,new JsonSerializerOptions{PropertyNameCaseInsensitive=true})??[];
            if(rows.Length!=4||rows.Select(r=>(r.Id,r.Language)).Distinct().Count()!=4)return [];
            foreach(var r in rows)
            {
                if(r.Id is not ("systemic-arteries" or "systemic-veins")||r.Language is not ("en" or "zh-Hans")||
                  r.File!=(r.Id=="systemic-arteries"?"arteries":"veins")+(r.Language=="en"?"-en":"-zh")+".png"||
                  r.LocalStudyOnly!=(r.Id=="systemic-veins")||string.IsNullOrWhiteSpace(r.Title)||
                  string.IsNullOrWhiteSpace(r.Attribution)||!LooksLikeHash(r.Sha256)||!LooksLikeHash(r.OriginalSha256))return [];
            }
            return rows;
        }
        catch(Exception e)when(e is IOException or UnauthorizedAccessException or JsonException or InvalidOperationException){return [];}
    }
}
