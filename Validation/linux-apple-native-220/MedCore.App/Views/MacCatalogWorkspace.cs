using System.Text.Json;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using MedCore.Portable.Localization;

namespace MedCore.App.Views;

// Mac course metadata is a navigation aid only; questions still come from the verified edition-specific bank.
internal sealed class MacCatalogWorkspace : UserControl
{
    internal sealed record Chapter(string Title, string[] Sections);
    internal sealed record Edition(string Label, string Isbn, string Id, Chapter[] Chapters);
    internal sealed record Course(string Title, string DisplayTitle, Edition[] Editions);
    internal sealed record Group(string Title, Course[] Courses);
    static readonly Lazy<Group[]> Data = new(() =>
        JsonSerializer.Deserialize<Group[]>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Assets","MacWorkspaceCatalog.json")),
            new JsonSerializerOptions {PropertyNameCaseInsensitive=true}) ?? []);
    internal static int Count => Data.Value.Sum(g=>g.Courses.Length);
    internal static Chapter[] ChaptersOf(string isbn) => string.IsNullOrEmpty(isbn)?[]:
       Data.Value.SelectMany(g=>g.Courses).SelectMany(c=>c.Editions)
           .FirstOrDefault(e=>e.Isbn==isbn)?.Chapters ?? [];

    readonly StackPanel directory=new(){Spacing=0,Margin=new Thickness(12,12,14,6)};
    readonly ContentControl detail=new(){Name="CatalogChapterPane"};
    readonly HashSet<string> expanded=new(StringComparer.Ordinal){ "中医基础学科" };
    readonly Action<string,string,string,string?> practice;
    readonly string page;
    InterfaceCatalog? locale;
    Course? current;
    int editionIndex;
    Chapter? chapter;
    bool showKinds;
    public MacCatalogWorkspace(string page, Action<string,string,string,string?> practice)
    {
        this.page=page;
        this.practice=practice;
        Name="MacCatalogWorkspace";
        Render();
    }
    public void UseLocale(InterfaceCatalog catalog)
    {
        if(ReferenceEquals(locale,catalog))return;
        locale=catalog;
        Render();
    }
    string L(string key)=>locale?.Text(key)??key;
    static TextBlock Text(string title,double size=14,FontWeight weight=FontWeight.Normal) =>
        new(){Text=title,FontSize=size,FontWeight=weight,TextWrapping=TextWrapping.Wrap,VerticalAlignment=VerticalAlignment.Center};
    static Button ActionButton(string caption,Action action)
    {
        var b=new Button {Content=caption};
        b.Click+=(_,_)=>action();
        return b;
    }
    void Render()
    {
        if(Content is Grid outer){outer.Children.Clear();}
        else Content=outer=new Grid {RowDefinitions=new RowDefinitions("46,*")};
        var bar=new StackPanel {Orientation=Orientation.Horizontal,Spacing=10,Margin=new Thickness(12,5,10,5)};
        var back=ActionButton("‹",Back);back.IsEnabled=current is not null;
        AutomationProperties.SetName(back,L("返回题库"));
        bar.Children.Add(back);bar.Children.Add(Text(L(page),16,FontWeight.Bold));
        outer.Children.Add(new Border {BorderThickness=new Thickness(0,0,0,1),BorderBrush=Brushes.LightGray,Child=bar});
        var panes=new Grid {ColumnDefinitions=new ColumnDefinitions("345,1,*")};
        panes.ColumnDefinitions[0].MinWidth=265; panes.ColumnDefinitions[0].MaxWidth=520;
        Grid.SetRow(panes,1);outer.Children.Add(panes);
        if(directory.Parent is ScrollViewer old)old.Content=null;
        if(detail.Parent is Grid oldPanes) oldPanes.Children.Remove(detail);
        panes.Children.Add(new ScrollViewer {Content=directory,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
        var split=new GridSplitter {Background=Brushes.LightGray,ResizeDirection=GridResizeDirection.Columns,
            ResizeBehavior=GridResizeBehavior.PreviousAndNext,HorizontalAlignment=HorizontalAlignment.Stretch};
        Grid.SetColumn(split,1);panes.Children.Add(split);
        Grid.SetColumn(detail,2);panes.Children.Add(detail);
        Draw();
    }
    void Back()
    {
        if(chapter is not null)chapter=null;
        else {current=null;editionIndex=0;showKinds=false;}
        Render();
    }
    void Row(string caption,string arrow,Action action,int indent=0)
    {
        var content=new Grid {ColumnDefinitions=new ColumnDefinitions("*,Auto")};
        content.Children.Add(Text(L(caption)));
        var accessory=Text(arrow);accessory.Opacity=.58; Grid.SetColumn(accessory,1);content.Children.Add(accessory);
        var button=new Button {Content=content,Background=Brushes.Transparent,HorizontalAlignment=HorizontalAlignment.Stretch,
            HorizontalContentAlignment=HorizontalAlignment.Stretch,MinHeight=29,Padding=new Thickness(4,5)};
        AutomationProperties.SetName(button,L(caption));
        button.Click+=(_,_)=>action();
        directory.Children.Add(new Border {Margin=new Thickness(indent,0,0,0),BorderThickness=new Thickness(0,0,0,1),BorderBrush=Brushes.LightGray,Child=button});
    }
    void Draw()
    {
        directory.Children.Clear();
        if(current is null)
        {
            directory.Children.Add(new Border{Margin=new Thickness(0,0,0,15),Child=Text(L("全部教材"),16,FontWeight.SemiBold)});
            foreach(var group in Data.Value)
            {
                Row(group.Title,expanded.Contains(group.Title)?"⌄":"›",()=>{if(!expanded.Add(group.Title))expanded.Remove(group.Title);Draw();});
                if(expanded.Contains(group.Title))
                    foreach(var course in group.Courses)
                        Row(course.DisplayTitle,"›",()=>{current=course;editionIndex=0;chapter=null;showKinds=false;Render();},14);
            }
            Empty("章节目录");
            return;
        }
        var courseNow=current;
        directory.Children.Add(new Border{Margin=new Thickness(0,0,0,10),Child=Text(L(courseNow.DisplayTitle),16,FontWeight.SemiBold)});
        if(courseNow.Editions.Length==0){Empty("章节目录待接入");return;}
        var picker=new ComboBox {ItemsSource=courseNow.Editions.Select(e=>e.Label).ToArray(),SelectedIndex=editionIndex,
            HorizontalAlignment=HorizontalAlignment.Stretch,Margin=new Thickness(0,0,0,8)};
        AutomationProperties.SetName(picker,L("教材版本"));
        picker.SelectionChanged+=(_,_)=>{if(picker.SelectedIndex<0||picker.SelectedIndex==editionIndex)return;editionIndex=picker.SelectedIndex;chapter=null;Draw();};
        directory.Children.Add(picker);
        var edition=courseNow.Editions[editionIndex];
        var rows=App.Bank.Where(q=>q.CatalogEditionID==edition.Isbn && !string.IsNullOrEmpty(edition.Isbn) && q.Textbook==courseNow.Title).ToArray();
        var modes=new StackPanel {Orientation=Orientation.Horizontal,Spacing=6,Margin=new Thickness(0,0,0,8)};
        modes.Children.Add(ActionButton(L("章节资源"),()=>{showKinds=false;Draw();}));
        modes.Children.Add(ActionButton(L("全部题型"),()=>{showKinds=true;Draw();}));
        directory.Children.Add(modes);
        if(showKinds)
        {
            foreach(var kind in rows.GroupBy(q=>q.Kind))
                Row(kind.Key,$"{kind.Count()} ›",()=>practice(courseNow.Title,edition.Isbn,"",kind.Key));
            if(rows.Length==0) Empty("此版暂无已安装题目");
            else Empty("全部题型");
            return;
        }
        foreach(var item in edition.Chapters)
        {
            var n=rows.Count(q=>q.Chapter==item.Title);
            Row(item.Title,n>0?$"{n} ›":"›",()=>{chapter=item;Render();});
        }
        if(chapter is not { } chosen){Empty(edition.Chapters.Length==0?"章节目录待接入":"章节目录");return;}
        var content=new StackPanel {Spacing=8, Margin=new Thickness(22,16,22,16)};
        content.Children.Add(Text(L(chosen.Title),20,FontWeight.SemiBold));
        foreach(var section in chosen.Sections) content.Children.Add(Text(L(section)));
        var available=rows.Any(q=>q.Chapter==chosen.Title);
        var open=ActionButton(L("练习本章"),()=>practice(courseNow.Title,edition.Isbn,chosen.Title,null));
        open.IsEnabled=available;content.Children.Add(open);
        if(!available)content.Children.Add(Text(L("本章暂无已安装题目")));
        if(edition.Isbn.Length==13 && edition.Isbn.All(char.IsAsciiDigit) && edition.Chapters.Contains(chosen))
        {
            var original=ActionButton(L("教材原文 · 在右侧打开"),()=>{
                var viewer=TextbookView.OpenScopedChapter(App.UserDataDirectory,edition.Isbn,courseNow.Title,chosen.Title);
                if(viewer is null)
                {
                    var notice=Text(L("本机未找到此版教材的对应章节。请在教材阅读页导入同版原文。"));
                    if(content.Children.OfType<TextBlock>().All(label=>label.Text!=notice.Text))content.Children.Add(notice);
                    return;
                }
                var panel=new DockPanel();
                var back=ActionButton(L("返回章节目录"),Draw);
                DockPanel.SetDock(back,Dock.Top);panel.Children.Add(back);panel.Children.Add(viewer);
                detail.Content=panel;
            });
            content.Children.Add(original);
        }

        detail.Content=new ScrollViewer {Content=content};
    }
    void Empty(string label)
    {
        var stack=new StackPanel{Spacing=12,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,Opacity=.55};
        var icon=Text("▱",38);icon.HorizontalAlignment=HorizontalAlignment.Center;
        stack.Children.Add(icon);stack.Children.Add(Text(L(label),23,FontWeight.SemiBold));detail.Content=stack;
    }
}
