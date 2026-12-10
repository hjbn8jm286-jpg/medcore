using System.Text.Json;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Platform.Storage;
using MedCore.Core.Data;

namespace MedCore.App.Views;

internal sealed partial class KnowledgeWorkspace
{
    readonly Button importNotes=new(){Name="ImportPrivateKnowledge"};
    readonly Button exportNotes=new(){Name="ExportPrivateKnowledge"};
    bool exchanging;
    static readonly FilePickerFileType KnowledgeJson=new("MedCore JSON"){Patterns=["*.json"],MimeTypes=["application/json"]};
    async Task ImportNotes()
    {
        if(exchanging||scope.SelectedIndex!=1||TopLevel.GetTopLevel(this) is not Window owner)return;
        exchanging=true;var store=App.Store;
        try
        {
            var files=await owner.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions{
                Title=L("导入私人知识点"),AllowMultiple=false,FileTypeFilter=[KnowledgeJson]});
            if(files.Count!=1||!ReferenceEquals(store,App.Store))return;
            await using var stream=await files[0].OpenReadAsync();
            using var data=new MemoryStream();
            byte[] buffer=new byte[64*1024];
            while(true)
            {
                int size=await stream.ReadAsync(buffer.AsMemory());
                if(size==0)break;
                if(data.Length+size>BankStore.MaxKnowledgeFile)throw new InvalidDataException();
                data.Write(buffer,0,size);
            }
            await ConfirmPrivateKnowledgeImport(owner,store,data.ToArray());
        }
        catch(Exception e)when(e is IOException or UnauthorizedAccessException or JsonException or Microsoft.Data.Sqlite.SqliteException or NotSupportedException || e is InvalidDataException)
        {message.Text=L("导入失败。请检查 JSON 文件；原笔记未更改。");}
        finally{exchanging=false;}
    }
    internal async Task ConfirmPrivateKnowledgeImport(Window owner,BankStore store,byte[] data)
    {
        if(!ReferenceEquals(store,App.Store)||scope.SelectedIndex!=1)return;
        var rows=BankStore.DecodeMacPrivateKnowledge(data);
        var modal=new Window {Title=L("确认导入私人知识点"),Width=620,Height=445,MinWidth=360,MinHeight=280,
            WindowStartupLocation=WindowStartupLocation.CenterOwner};
        var shell=new DockPanel{Margin=new Thickness(18),LastChildFill=true};
        var text=new TextBlock{Text=$"{L("待导入")} {rows.Count} · {L("重复记录会跳过，不覆盖原笔记。")}",
            Margin=new Thickness(0,0,0,10),TextWrapping=Avalonia.Media.TextWrapping.Wrap};
        DockPanel.SetDock(text,Dock.Top);shell.Children.Add(text);
        var proceed=new Button{Name="ConfirmKnowledgeImport",Content=L("确认导入"),IsDefault=true};
        var cancel=new Button{Name="CancelKnowledgeImport",Content=L("取消"),IsCancel=true};
        proceed.Click+=(_,_)=>modal.Close(true);cancel.Click+=(_,_)=>modal.Close(false);
        var bar=new StackPanel{Margin=new Thickness(0,12,0,0),Orientation=Orientation.Horizontal,Spacing=10,
            HorizontalAlignment=HorizontalAlignment.Right,Children={cancel,proceed}};
        DockPanel.SetDock(bar,Dock.Bottom);shell.Children.Add(bar);
        shell.Children.Add(new ListBox{Name="KnowledgeImportPreview",ItemsSource=rows.Select(r=>r.Title).ToArray()});
        modal.Content=shell;
        if(await modal.ShowDialog<bool>(owner)&&ReferenceEquals(store,App.Store)&&scope.SelectedIndex==1)
        {
            var result=store.ImportMacPrivateKnowledge(rows);
            RebuildChapters();
            message.Text=$"{L("已导入")} {result.Added} · {L("已跳过")} {result.Skipped}";
        }
    }
    async Task ExportNotes()
    {
        if(exchanging||scope.SelectedIndex!=1||TopLevel.GetTopLevel(this) is not Window owner)return;
        exchanging=true;var store=App.Store;
        try
        {
            var file=await owner.StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions{
                Title=L("导出私人知识点"),SuggestedFileName="MedCore-私人知识点.json",DefaultExtension="json",FileTypeChoices=[KnowledgeJson]});
            if(file is null||!ReferenceEquals(store,App.Store))return;
            var data=store.ExportMacPrivateKnowledge();
            var path=file.TryGetLocalPath();
            if(path is null)throw new NotSupportedException("A local filesystem destination is required");
            path=Path.GetFullPath(path);
            var dir=Path.GetDirectoryName(path)??throw new IOException();
            var stage=Path.Combine(dir,".medcore-"+Guid.NewGuid().ToString("N")+".tmp");
            try
            {
                var options=new FileStreamOptions{Access=FileAccess.Write,Mode=FileMode.CreateNew,Share=FileShare.None};
                if(!OperatingSystem.IsWindows())options.UnixCreateMode=UnixFileMode.UserRead|UnixFileMode.UserWrite;
                await using(var output=new FileStream(stage,options))
                {await output.WriteAsync(data);await output.FlushAsync();}
                if(!ReferenceEquals(store,App.Store))return;
                File.Move(stage,path,true);
                message.Text=L("已导出私人知识点 JSON。");
            }
            finally{if(File.Exists(stage))File.Delete(stage);}
        }
        catch(Exception e)when(e is IOException or UnauthorizedAccessException or JsonException or Microsoft.Data.Sqlite.SqliteException or NotSupportedException || e is InvalidDataException)
        {message.Text=L("导出失败。请选择可写入的本地文件夹。");}
        finally{exchanging=false;}
    }
}
