using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using MedCore.Core.Models;
using MedCore.Portable.Localization;

namespace MedCore.App.Views;

internal sealed class ReviewWorkspace : UserControl
{
    readonly bool favorite;
    readonly TextBlock title=new(){FontSize=16,FontWeight=FontWeight.Bold};
    readonly TextBlock tally=new(){Opacity=.65};
    readonly TextBox search=new();
    readonly ComboBox subject=new(){HorizontalAlignment=HorizontalAlignment.Stretch};
    readonly ComboBox kind=new(){HorizontalAlignment=HorizontalAlignment.Stretch};
    readonly ListBox questions=new(){Name="ReviewQuestionList"};
    readonly ContentControl detail=new(){Name="ReviewQuestionDetail"};
    Question[] sources=[];
    Question[] visible=[];
    readonly TextBlock empty=new(){FontSize=22,Opacity=.55,
        HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
    InterfaceCatalog? locale;
    public ReviewWorkspace(bool favorite)
    {
        this.favorite=favorite;
        Name=favorite?"FavoritesWorkspace":"MistakesWorkspace";
        var body=new Grid{ColumnDefinitions=new ColumnDefinitions("260,1,*")};
        body.ColumnDefinitions[0].MinWidth=225;body.ColumnDefinitions[0].MaxWidth=360;
        var split=new GridSplitter{Background=Brushes.LightGray,ResizeDirection=GridResizeDirection.Columns,
            ResizeBehavior=GridResizeBehavior.PreviousAndNext,HorizontalAlignment=HorizontalAlignment.Stretch};
        Grid.SetColumn(split,1);body.Children.Add(split);
        var rail=new Grid{RowDefinitions=new RowDefinitions("Auto,*")};
        var tools=new StackPanel{Margin=new Thickness(14),Spacing=8};
        var filter=new Expander{Content=new StackPanel{Spacing=6,Children={subject,kind}}};
        tools.Children.Add(title);tools.Children.Add(search);tools.Children.Add(tally);tools.Children.Add(filter);
        rail.Children.Add(tools);Grid.SetRow(questions,1);rail.Children.Add(questions);
        body.Children.Add(rail);Grid.SetColumn(detail,2);body.Children.Add(detail);
        Content=body;
        var ids=favorite?App.Store.FavoriteIds():App.Store.MistakeIds();
        sources=App.Bank.Concat(App.Store.Private.All()).Where(q=>ids.Contains(q.Id)).DistinctBy(q=>q.Id).ToArray();
        subject.ItemsSource=new[]{"全部教材"}.Concat(sources.Select(q=>q.Textbook).Distinct().Order()).ToArray();
        kind.ItemsSource=new[]{"全部题型"}.Concat(sources.Select(q=>q.Kind).Distinct().Order()).ToArray();
        subject.SelectedIndex=0;kind.SelectedIndex=0;
        search.TextChanged+=(_,_)=>Refresh();
        subject.SelectionChanged+=(_,_)=>Refresh();
        kind.SelectionChanged+=(_,_)=>Refresh();
        questions.SelectionChanged+=(_,_)=>OpenSelected();
        void Labels(){
            title.Text=L(favorite?"我的收藏":"错题复习");search.Watermark=L("搜索当前题库");
            filter.Header=L("筛选"); empty.Text=L("请选择题目");
            AutomationProperties.SetName(subject,L("教材"));AutomationProperties.SetName(kind,L("全部题型"));
        }
        Labels();
        UseLabels=Labels;
        Refresh();
    }
    readonly Action UseLabels;
    string L(string key)=>locale?.Text(key)??key;
    internal void UseLocale(InterfaceCatalog current)
    {
        if(ReferenceEquals(current,locale))return;
        locale=current;UseLabels();tally.Text=$"{visible.Length} {L("题")}";
    }
    void Refresh()
    {
        var term=search.Text?.Trim();
        visible=sources.Where(q=>(subject.SelectedIndex<=0||(subject.SelectedItem as string)==q.Textbook)&&
            (kind.SelectedIndex<=0||(kind.SelectedItem as string)==q.Kind)&&
            (string.IsNullOrEmpty(term)||q.Prompt.Contains(term,StringComparison.OrdinalIgnoreCase)||
                q.Knowledge.Contains(term,StringComparison.OrdinalIgnoreCase))).ToArray();
        questions.SelectedIndex=-1;
        questions.ItemsSource=visible.Select(q=>new ListBoxItem{
            Content=new StackPanel{Spacing=3,Children={
                new TextBlock{Text=q.Prompt,TextWrapping=TextWrapping.Wrap,MaxLines=3},
                new TextBlock{Text=string.Join(" · ",new[]{q.Textbook,q.Chapter,q.Kind}.Where(s=>s.Length>0)),
                    FontSize=11,Opacity=.62,TextWrapping=TextWrapping.Wrap}}}
        }).ToArray();
        tally.Text=$"{visible.Length} {L("题")}";
        detail.Content=empty;
    }
    void OpenSelected()
    {
        int n=questions.SelectedIndex;
        if(n<0||n>=visible.Length){detail.Content=empty;return;}
        var q=visible[n];
        if(detail.Content is PracticeView p && p.PinnedQuestionId==q.Id)return;
        detail.Content=new PracticeView(q);
    }
}
