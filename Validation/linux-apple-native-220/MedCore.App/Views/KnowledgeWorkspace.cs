using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using MedCore.Portable.Localization;

namespace MedCore.App.Views;

internal sealed partial class KnowledgeWorkspace : UserControl
{
    internal sealed record Row(string Id,string Title,string Body,string Chapter,string Textbook,string? Edition,int Ordinal,bool Reviewed);
    readonly TextBlock heading=new(){FontWeight=FontWeight.Bold,FontSize=17};
    readonly TextBlock message=new(){Opacity=.65,TextWrapping=TextWrapping.Wrap};
    readonly TextBlock total=new(){Opacity=.65};
    readonly TextBox search=new(){Name="KnowledgeSearch"};
    readonly ComboBox scope=new(){Name="KnowledgeLayer"};
    readonly Button images=new(){Name="KnowledgeImages"};
    readonly Button add=new(){Name="AddPrivateKnowledge"};
    readonly ComboBox chapter=new(){Name="KnowledgeChapter"};
    readonly ListBox list=new(){Name="KnowledgeRows"};
    readonly Button more=new(){Name="MoreKnowledge"};
    readonly ContentControl detail=new(){Name="KnowledgeDetail"};
    static readonly Lazy<Row[]> LocalPreview=new(LoadLocalPreview);
    Row[] ordered=[];
    int shown;
    InterfaceCatalog? locale;
    bool changing;
    public KnowledgeWorkspace()
    {
        Name="KnowledgeWorkspace";
        var chrome=new StackPanel{Margin=new Thickness(14),Spacing=7,Children={heading,images,add,scope,chapter,search,message,total}};
        add.Click+=async(_,_)=>await OpenEditor(null);
        importNotes.Click+=async(_,_)=>await ImportNotes();
        exportNotes.Click+=async(_,_)=>await ExportNotes();
        chrome.Children.Insert(4,new WrapPanel{Children={importNotes,exportNotes}});
        images.Click+=async(_,_)=>{
            if(scope.SelectedIndex==0&&TopLevel.GetTopLevel(this) is Window owner)
                await new KnowledgeImageWindow(locale?.Code??"zh-Hans").ShowDialog(owner);
        };
        var rail=new DockPanel {LastChildFill=true};
        DockPanel.SetDock(chrome,Dock.Top);rail.Children.Add(chrome);
        more.Margin=new Thickness(14,6);DockPanel.SetDock(more,Dock.Bottom);rail.Children.Add(more);rail.Children.Add(list);
        var shell=new Grid{ColumnDefinitions=new ColumnDefinitions("275,1,*"),Children={rail}};
        var rule=new Border{Background=Brushes.LightGray};Grid.SetColumn(rule,1);shell.Children.Add(rule);Grid.SetColumn(detail,2);shell.Children.Add(detail);
        Content=shell;
        scope.ItemsSource=new[]{"公共知识点","私人知识点"};scope.SelectedIndex=0;
        scope.SelectionChanged+=(_,_)=>RebuildChapters();chapter.SelectionChanged+=(_,_)=>Refilter();
        search.TextChanged+=(_,_)=>Refilter();more.Click+=(_,_)=>Page(false);
        list.SelectionChanged+=(_,_)=>Show();RebuildChapters();
    }
    string L(string s)=>locale?.Text(s)??s;
    internal void UseLocale(InterfaceCatalog c)
    {
        if(ReferenceEquals(locale,c))return;
        locale=c;var index=scope.SelectedIndex;changing=true;
        scope.ItemsSource=new[]{L("公共知识点"),L("私人知识点")};scope.SelectedIndex=index;changing=false;
        Refilter();
    }
    Row[] Raw()=>scope.SelectedIndex==0?LocalPreview.Value:App.Store.ReadPrivateKnowledgeForWorkspace()
        .Select(p=>new Row(p.Id,p.Title,p.Body,p.Chapter,p.Textbook,p.Edition,int.MaxValue,false)).ToArray();

    void RebuildChapters()
    {
        if(changing)return;
        string[] choices=Raw().OrderBy(Rank).Select(x=>x.Chapter).Where(x=>x.Length>0).Distinct().ToArray();
        changing=true;
        chapter.ItemsSource=new[]{L("全部章节")}.Concat(choices).ToArray();chapter.SelectedIndex=0;
        search.Text="";changing=false;Refilter();
    }
    void Refilter()
    {
        if(changing)return;
        heading.Text=L("知识点");search.Watermark=L("搜索知识点");more.Content=L("载入更多");
        AutomationProperties.SetName(scope,L("知识点来源"));AutomationProperties.SetName(chapter,L("章节目录"));
        var publicView=scope.SelectedIndex==0;
        add.IsVisible=!publicView;add.Content=L("新建");
        importNotes.IsVisible=exportNotes.IsVisible=!publicView;
        importNotes.Content=L("导入 JSON…");exportNotes.Content=L("导出 JSON…");
        images.IsVisible=publicView;images.Content=locale?.Code=="en"?"Image resources":"图片资源";
        var source=Raw();
        message.Text=publicView ? source.Length==0 ? L("当前范围尚无已安装的公共知识点")
          :L("Mac 本机公共资料 · 私测副本 · 未公开发布") :L("私人知识点");
        var term=search.Text?.Trim();
        ordered=source.Where(p=>(chapter.SelectedIndex<=0||(chapter.SelectedItem as string)==p.Chapter)&&
            (string.IsNullOrEmpty(term)||p.Title.Contains(term,StringComparison.OrdinalIgnoreCase)||p.Body.Contains(term,StringComparison.OrdinalIgnoreCase)))
            .OrderBy(Rank).ThenBy(p=>p.Ordinal).ThenBy(p=>p.Id,StringComparer.Ordinal).ToArray();
        Page(true);
    }
    void Page(bool start)
    {
        var selected=!start ? list.SelectedIndex:-1;
        shown=Math.Min(start?50:shown+50,ordered.Length);
        list.ItemsSource=ordered.Take(shown).Select(p=>new ListBoxItem{
            Tag=p.Id,Content=new StackPanel{Spacing=3,Children={
                new TextBlock{Text=p.Title,TextWrapping=TextWrapping.Wrap},
                new TextBlock{Text=p.Chapter,FontSize=11,Opacity=.65,TextWrapping=TextWrapping.Wrap}}}
        }).ToArray();
        list.SelectedIndex=selected;
        total.Text=$"{L("已载入")} {shown}/{ordered.Length}";
        more.IsVisible=shown<ordered.Length;
        Show();
    }
    static int Rank(Row p)
    {
        if(p.Chapter is "绪论" or "序论" or "导论")return int.MaxValue;
        var chapters=MacCatalogWorkspace.ChaptersOf(p.Edition??"");
        var rank=Array.FindIndex(chapters,x=>x.Title==p.Chapter);
        return rank<0?int.MaxValue-1:rank;
    }
    void Show()
    {
        if(list.SelectedIndex<0||list.SelectedIndex>=shown)
        {
            detail.Content=new TextBlock{Text=L("请选择知识点"),FontSize=22,Opacity=.55,
              HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};return;
        }
        var point=ordered[list.SelectedIndex];bool publicView=scope.SelectedIndex==0;
        string body=point.Body;
        if(publicView&&point.Textbook=="中医基础理论")
        {
            body=Regex.Replace(body,@"(?m)^[ \t　]*归类[：:][ \t　]*第[^。\r\n]*节[^。\r\n]*。[ \t　]*","");
            body=Regex.Replace(body,@"(?m)(?:\r?\n[ \t　]*)*^[ \t　]*依据[：:][^\r\n]*(?:\r?\n[ \t　]*)*\z","");
        }
        var text=new StackPanel{Margin=new Thickness(24),Spacing=12,Children={
            new TextBlock{Text=publicView?L("公共知识点 · 只读"):L("私人知识点"),Opacity=.65},
            new TextBlock{Text=point.Title,FontSize=21,FontWeight=FontWeight.SemiBold,TextWrapping=TextWrapping.Wrap},
            new SelectableTextBlock{Name="AuthoredKnowledgeBody",Text=body,TextWrapping=TextWrapping.Wrap}}};
        if(!publicView)
        {
            var edit=new Button{Name="EditPrivateKnowledge",Content=L("编辑")};
            edit.Click+=async(_,_)=>await OpenEditor(point.Id);
            text.Children.Add(edit);
        }
        detail.Content=new ScrollViewer{Content=text};
    }
    async Task OpenEditor(string? id)
    {
        if(scope.SelectedIndex!=1||TopLevel.GetTopLevel(this) is not Window owner)return;
        var store=App.Store;
        var source=id is null?null:store.ReadKnowledgeEdit(id);
        if(id is not null&&source is null){message.Text=L("这条知识点已不存在。");return;}
        var result=await new PrivateKnowledgeEditorWindow(store,source,L).ShowDialog<string?>(owner);
        if(result is null||!ReferenceEquals(store,App.Store)||scope.SelectedIndex!=1)return;
        RebuildChapters();
        var i=Array.FindIndex(ordered,x=>x.Id==result);
        if(i>=0)
        {
            while(i>=shown)Page(false);
            list.SelectedIndex=i;
            list.ScrollIntoView(i);
        }
        message.Text=L("已保存私人知识点");
    }
    static Row[] LoadLocalPreview()
    {
        try
        {
            var pin=typeof(KnowledgeWorkspace).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
              .SingleOrDefault(a=>a.Key=="MedCoreLocalKnowledgePreviewPin")?.Value;
            if(pin is null||pin.Length!=64)return [];
            var p=Path.Combine(AppContext.BaseDirectory,"Assets","LocalPublicKnowledgePreview.json");
            var f=new FileInfo(p);
            if(!f.Exists||f.Length is <1 or >4_000_000||f.Attributes.HasFlag(FileAttributes.ReparsePoint))return [];
            var data=File.ReadAllBytes(p);
            if(Convert.ToHexStringLower(SHA256.HashData(data))!=pin)return [];
            var points=JsonSerializer.Deserialize<Row[]>(data,new JsonSerializerOptions{PropertyNameCaseInsensitive=true})??[];
            return points.Length==362&&points.Select(r=>r.Id).Distinct(StringComparer.Ordinal).Count()==362&&
                points.All(r=>!string.IsNullOrWhiteSpace(r.Id)&&!string.IsNullOrWhiteSpace(r.Body)&&r.Edition=="9787524703235"&&r.Textbook=="中医基础理论")
                ?points:[];
        }
        catch(Exception e)when(e is IOException or UnauthorizedAccessException or JsonException or InvalidOperationException){return [];}
    }
}
