using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using MedCore.Core.Data;

namespace MedCore.App.Views;

internal sealed class PrivateKnowledgeEditorWindow : Window
{
    public PrivateKnowledgeEditorWindow(BankStore store,BankStore.KnowledgeEdit? source,Func<string,string> t, BankStore.KnowledgeCitation? citation=null,string? excerpt=null)
    {
        Title=t(source is null?"新建私人知识点":"编辑私人知识点");
        Width=720;Height=560;MinWidth=390;MinHeight=360;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;
        var title=new TextBox{Name="NoteTitle",Text=source?.Title??(citation is null?null:$"{citation.Textbook} · 第 {citation.Page} 页摘录"),Watermark=t("标题"),MaxLength=2500};
        var body=new TextBox{Name="NoteBody",Text=source?.Body??excerpt,Watermark=t("正文"),AcceptsReturn=true,
            TextWrapping=TextWrapping.Wrap,MaxLength=250_000};
        var hint=new TextBlock{Name="NoteEditorStatus",TextWrapping=TextWrapping.Wrap};
        var save=new Button{Name="NoteSave",Content=t("保存"),IsDefault=true};
        var cancel=new Button{Name="NoteCancel",Content=t("取消"),IsCancel=true};
        var actions=new StackPanel{Orientation=Orientation.Horizontal,Spacing=10,HorizontalAlignment=HorizontalAlignment.Right,Children={cancel,save}};
        var top=new StackPanel{Spacing=7,Children={new TextBlock{Text=Title,FontSize=20,FontWeight=FontWeight.SemiBold},title}};
        if(citation is not null)top.Children.Add(new TextBlock{Name="NoteCitation",Text=citation.Label,Opacity=.7,TextWrapping=TextWrapping.Wrap});
        var bottom=new StackPanel{Spacing=8,Children={hint,actions}};
        var outer=new Grid{Margin=new Thickness(22),RowDefinitions=new RowDefinitions("Auto,*,Auto")};
        outer.Children.Add(top);Grid.SetRow(body,1);body.Margin=new Thickness(0,13);outer.Children.Add(body);
        Grid.SetRow(bottom,2);outer.Children.Add(bottom);Content=outer;
        cancel.Click+=(_,_)=>Close();
        save.Click+=(_,_)=>{
            if(!ReferenceEquals(store,App.Store)){hint.Text=t("学习账户已切换，未保存这份修改。");return;}
            try
            {
                var result=store.SaveKnowledgeEdit(source,title.Text??"",body.Text??"",citation);
                switch(result.Outcome)
                {
                    case BankStore.KnowledgeSaveOutcome.Saved:
                        Close(result.Id);break;
                    case BankStore.KnowledgeSaveOutcome.Invalid:
                        hint.Text=t("请填写标题和正文。");break;
                    default:
                        hint.Text=t("这条知识点已在别处更新。未覆盖现有内容，请取消后重新打开。");break;
                }
            }
            catch(Microsoft.Data.Sqlite.SqliteException){hint.Text=t("保存失败，正文仍保留在此窗口。");}
        };
        Opened+=(_,_)=>title.Focus();
    }
}
