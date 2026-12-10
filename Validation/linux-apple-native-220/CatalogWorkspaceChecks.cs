using System.Reflection;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Interactivity;
using Avalonia.LogicalTree;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using MedCore.App;
using MedCore.Core.Data;
using MedCore.Core.Models;

if(!OperatingSystem.IsLinux() || args.Length!=1 || !args[0].StartsWith("/tmp/medcore-apple-catalog-proof.") ||
    Environment.GetEnvironmentVariable("DISPLAY")!=":148") return 77;
Proof.Root=args[0];
AppBuilder.Configure<Proof>().UsePlatformDetect().StartWithClassicDesktopLifetime(Array.Empty<string>(),ShutdownMode.OnExplicitShutdown);
return Proof.ExitCode;
public sealed class Proof:Application
{
    public static string Root="";
    public static int ExitCode=1;
    public override void Initialize()=>Styles.Add(new FluentTheme());
    public override void OnFrameworkInitializationCompleted()
    {
        if(ApplicationLifetime is not IClassicDesktopStyleApplicationLifetime shell)throw new InvalidOperationException();
        Dispatcher.UIThread.Post(async ()=>{
            try{await Run();ExitCode=0;}
            catch(Exception e){Console.Error.WriteLine(e.GetType()+": "+e.Message); }
            finally{shell.Shutdown(ExitCode);}
        });
        base.OnFrameworkInitializationCompleted();
    }
    static void Check(bool ok,string title){if(!ok)throw new Exception(title);Console.WriteLine("PASS "+title);}
    static void Set(string field,object o)=>typeof(App).GetProperty(field,BindingFlags.Static|BindingFlags.Public|BindingFlags.NonPublic)!.SetValue(null,o);
    static void Click(Button b)=>b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    static IEnumerable<Button> Buttons(Control c)=>c.GetLogicalDescendants().OfType<Button>();
    static Button ByName(Control c,string name)=>Buttons(c).First(x=>AutomationProperties.GetName(x)==name);
    static Button ById(Control c,string id)=>Buttons(c).Single(x=>AutomationProperties.GetAutomationId(x)==id);
    static bool HasText(Control c,string text)=>c.GetLogicalDescendants().OfType<TextBlock>().Any(x=>x.Text==text);
    static async Task Run()
    {
        var root=Directory.CreateDirectory(Path.Combine(Root,"profile")).FullName;
        using var store=new BankStore(root);
        Set("Store",store);Set("UserDataDirectory",root);
        var a=typeof(App).Assembly;
        var signed=a.GetType("MedCore.App.PackagedSignedBank")!;
        var load=signed.GetMethods(BindingFlags.Static|BindingFlags.Public|BindingFlags.NonPublic).Single(m=>m.Name=="LoadFromAssembly");
        var snapshot=load.Invoke(null,null) ?? throw new InvalidOperationException("Official bank failed verification");
        object Read(string p)=>snapshot.GetType().GetProperty(p)!.GetValue(snapshot)!;
        Set("Bank",Read("Questions"));Set("Catalog",Read("Catalog"));Set("Evidence",Read("Evidence"));
        Set("Account",new AccountService(root,"https://never-network.invalid",new Reject()));
        Set("Ai",new AiService(root,new Reject()));Set("Settings",new SettingsStore(root));
        var w=new MainWindow {Title="MedCore Catalog Parity QA"};
        w.Show();
        await Task.Delay(350);
        var host=w.FindControl<ContentControl>("Host")!;
        var page=(Control)host.Content!;
        Check(w.IsVisible && page.Name=="MacCatalogWorkspace","native default opens Mac-style resources workspace");
        Check(AutomationProperties.GetName(ById(w,"sidebar-all-textbooks"))=="全部教材（47）","47 courses in sidebar");
        Check(HasText(page,"章节目录"),"empty right chapter pane until selection");
        var groups=new[]{"中医基础学科","中医经典学科","中医临床学科","西医基础","人文、伦理与法规学科","西医临床学科"};
        Check(Buttons(page).Select(AutomationProperties.GetName).Where(x=>x is not null && groups.Contains(x)).SequenceEqual(groups),"six groups in Mac order");
        Click(ByName(page,"中医基础理论"));
        var ch=Buttons(page).Select(AutomationProperties.GetName).Where(x=>x=="绪论"||x?.Contains("章 ")==true).ToArray();
        Check(ch.Length==10 && ch[0]=="绪论" && ch[5]=="第五章 经络" && ch[9]=="第九章 养生与防治原则","Li sixth printed chapter sequence");
        Click(ByName(page,"第五章 经络"));
        Check(HasText(page,"第五章 经络") && HasText(page,"第一节 概述"),"chapter shows textbook sections on the right");
        Click(Buttons(page).Single(b=>b.Content is string s&&s=="练习本章"));
        Check(host.Content?.GetType().Name=="PracticeView","open actual edition-specific chapter practice");
        Click(ById(w,"sidebar-practice"));
        Check((host.Content as Control)?.Name=="MacCatalogWorkspace","sidebar returns to the catalog");
        var all=Directory.CreateDirectory(Path.Combine(root,"Textbooks"));
        File.WriteAllText(Path.Combine(all.FullName,"9787524703235.txt"),"第2页\n第六章 体质\nWRONG EDITION");
        Click(ByName(page=(Control)host.Content!,"中医基础理论"));
        var version=page.GetLogicalDescendants().OfType<ComboBox>().Single();
        version.SelectedIndex=1;
        Click(ByName(page,"第六章 体质"));
        var zero=Buttons(page).Single(b=>b.Content is string s&&s=="练习本章");
        Check(!zero.IsEnabled,"printed zero-question chapter remains visible");
        var read=Buttons(page).Single(b=>b.Content is string s&&s=="教材原文 · 在右侧打开");
        Click(read);
        Check(HasText(page,"本机未找到此版教材的对应章节。请在教材阅读页导入同版原文。"),"does not open different ISBN when exact original is absent");
        File.WriteAllText(Path.Combine(all.FullName,"9787513269056.txt"),"第21页\n第六章 体质\nEXACT ZERO-QUESTION CHAPTER");
        Click(read);
        var view=page.GetLogicalDescendants().OfType<MedCore.App.Views.TextbookView>().Single();
        Check(view.FindControl<TextBlock>("Body")?.Text?.Contains("EXACT ZERO-QUESTION CHAPTER")==true,
            "zero-question chapter opens exact local original in right pane");
        var catalog=System.Text.Json.JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Assets","MacWorkspaceCatalog.json")));
        var editions=catalog.RootElement.EnumerateArray().SelectMany(g=>g.GetProperty("courses").EnumerateArray())
            .SelectMany(c=>c.GetProperty("editions").EnumerateArray())
            .Where(e=>e.GetProperty("isbn").GetString() is "9787524700302" or "9787524703235" or "9787513269056")
            .ToDictionary(e=>e.GetProperty("isbn").GetString()!,
                e=>e.GetProperty("chapters").EnumerateArray().Select(ch=>ch.GetProperty("title").GetString()!).ToArray());
        var bank=(IReadOnlyList<Question>)Read("Questions");
        Check(bank.Count==2536,"official bank remains 2,536 questions");
        foreach(var scope in new[]{("9787524700302","人体解剖学",1577),("9787524703235","中医基础理论",804),("9787513269056","中医基础理论",155)})
        {
            var editionRows=bank.Where(q=>q.CatalogEditionID==scope.Item1).ToArray();
            var expected=editions[scope.Item1];
            if(scope.Item1=="9787524700302")
            {
              var previousReview=new[]{"内脏学复习","感觉器内分泌复习","感觉器与内分泌系统","循环系统复习"};
              var moved=editionRows.Where(q=>previousReview.Contains(q.SourceChapter?.Trim())).ToArray();
              Check(moved.Length==125 && moved.All(q=>expected.Contains(q.Chapter) && q.Section.StartsWith("第"))&&
                    moved.Select(q=>q.Id).Distinct().Count()==125,"all 125 legacy review questions have one printed chapter and section");
              var expectedCounts=new Dictionary<string,int>{{"第二章 消化系统",41},{"第三章 呼吸系统",25},{"第四章 泌尿系统",12},
                    {"第五章 生殖系统",22},{"第六章 循环系统",1},{"第七章 内分泌系统",5},{"第八章 感觉器",19}};
              Check(moved.GroupBy(q=>q.Chapter).All(g=>expectedCounts.GetValueOrDefault(g.Key)==g.Count())&&moved.Select(q=>q.Chapter).Distinct().Count()==7,"verified 125 chapter distribution");
              Check(moved.All(q=>q.LinkedChapters.All(ch=>ch!=q.Chapter&&expected.Contains(ch))),"cross-chapter associations use only real secondary chapters");
              Check(editionRows.Count(q=>q.SourceChapter=="循环系统"&&q.Chapter=="第六章 循环系统")==65,"65 anatomy circulation aliases normalize");
              Check(editionRows.Count(q=>q.SourceChapter=="第一节 运动系统"&&q.Chapter=="第一章 运动系统")==1,"first chapter typo normalizes");
            }
            Check(editionRows.Length==scope.Item3 && editionRows.All(q=>q.Textbook==scope.Item2&&expected.Contains(q.Chapter)),
                $"all {scope.Item3} questions tied to exact source edition and chapter {scope.Item1}");
            var practice=new MedCore.App.Views.PracticeView(scope.Item2,null,scope.Item1);
            var chapters=(IEnumerable<string>)practice.FindControl<ComboBox>("ChapterBox")!.ItemsSource!;
            Check(chapters.Skip(1).SequenceEqual(expected),$"practice chapter picker preserves all printed chapters {scope.Item1}");
        }
        Click(ById(w,"sidebar-settings"));
        var settings=(Control)host.Content!;
        var settingsNav=settings.GetLogicalDescendants().OfType<ListBox>().Single(x=>x.Name=="SettingsMacNavigation");
        string[] settingKeys=["学习偏好","全智能模式","语言与外观","账号与同步","通知与权限","关于 MedCore"];
        Check(settingsNav.Items.OfType<ListBoxItem>().Select(i=>i.Content as string).SequenceEqual(settingKeys),"six settings groups in Mac order");
        for(int i=0;i<settingKeys.Length;i++)
        {
            settingsNav.SelectedIndex=i;
            Check(settings.GetLogicalDescendants().OfType<ContentControl>().Single(c=>c.Name=="SettingsDetail").Content is Control,
                "settings route renders: "+settingKeys[i]);
        }
        var first=bank.First(q=>q.Kind=="单选");
        Check(store.Private.Add("QA 私人题库","QA review private sample",["A","B"],1,"QA explanation"),"private synthetic review row inserted");
        var second=store.Private.All().Single();
        store.SetFavorite(first.Id,true);store.SetFavorite(second.Id,true);
        store.RecordAttempt(first.Id,0,false);store.RecordAttempt(second.Id,0,false);
        foreach(var mode in new[]{("mistakes","MistakesWorkspace"),("favorites","FavoritesWorkspace")})
        {
            Click(ById(w,"sidebar-"+mode.Item1));
            var workspace=(Control)host.Content!;
            Check(workspace.Name==mode.Item2,"review route "+mode.Item1);
            var list=workspace.GetLogicalDescendants().OfType<ListBox>().Single(x=>x.Name=="ReviewQuestionList");
            var right=workspace.GetLogicalDescendants().OfType<ContentControl>().Single(x=>x.Name=="ReviewQuestionDetail");
            var searchBox=workspace.GetLogicalDescendants().OfType<TextBox>().First();
            Check(list.ItemCount==2,"public and private items both visible "+mode.Item1);
            list.SelectedIndex=0;Check(right.Content is MedCore.App.Views.PracticeView,"click opens actual practice "+mode.Item1);
            searchBox.Text="QA review private sample";await Task.Delay(100);
            Check(list.ItemCount==1,"search narrows to private question "+mode.Item1);
            list.SelectedIndex=0;
            var actual=(Control)right.Content!;
            Check(actual.FindControl<TextBlock>("Prompt")?.Text==second.Prompt,"search preserves exact selected private question "+mode.Item1);
        }
        Click(ById(w,"sidebar-knowledge"));
        var kw=(Control)host.Content!;
        Check(kw.Name=="KnowledgeWorkspace","knowledge route uses authored workspace");
        T KnowledgeNode<T>(string n) where T:Control=>kw.GetLogicalDescendants().OfType<T>().Single(x=>x.Name==n);
        var kl=KnowledgeNode<ListBox>("KnowledgeRows");
        var km=KnowledgeNode<Button>("MoreKnowledge");
        string Chapter(ListBoxItem item)=>(item.Content as Panel)!.Children.OfType<TextBlock>().Last().Text!;
        Check(kl.ItemCount==50 && Chapter((ListBoxItem)kl.Items[0]!)=="第一章 中医学的哲学基础","published source chapter order starts at first chapter");
        var selected=kl.Items.OfType<ListBoxItem>().Select(x=>x.Tag).ToArray();
        kl.SelectedIndex=0;
        var authored=KnowledgeNode<SelectableTextBlock>("AuthoredKnowledgeBody");
        Check(authored.Text?.Length>15,"public point opens authored body rather than a question tag");
        Click(km);
        Check(kl.ItemCount==100&&kl.Items.OfType<ListBoxItem>().Take(50).Select(x=>x.Tag).SequenceEqual(selected),"50/100 boundary preserves earlier global order");
        for(int i=0;i<6;i++) Click(km);
        Check(kl.ItemCount==362&&kl.Items.OfType<ListBoxItem>().Select(i=>i.Tag).Distinct().Count()==362,"all 362 authored points are unique and reachable");
        Check(Chapter((ListBoxItem)kl.Items[0]!)=="第一章 中医学的哲学基础"&&Chapter((ListBoxItem)kl.Items[361]!)=="绪论","global chapter order survives every page");
        store.ApplyPrivateKnowledge(new PrivateKnowledgeRow("QA subject","QA chapter","QA private note","private-only body"));
        KnowledgeNode<ComboBox>("KnowledgeLayer").SelectedIndex=1;
        Check(kl.ItemCount==1,"public and private knowledge are not combined");
        kl.SelectedIndex=0;
        Check(KnowledgeNode<SelectableTextBlock>("AuthoredKnowledgeBody").Text=="private-only body","private authored body remains accessible");
        var newNote=KnowledgeNode<Button>("AddPrivateKnowledge");
        Check(newNote.IsVisible,"private authoring is visible in private layer");
        Click(newNote);await Task.Delay(130);
        var desktopLife=(IClassicDesktopStyleApplicationLifetime)Current!.ApplicationLifetime!;
        Window Editor()=>desktopLife.Windows.Single(x=>x.Title is "新建私人知识点" or "编辑私人知识点");
        T EditorNode<T>(Window window,string n) where T:Control=>window.GetLogicalDescendants().OfType<T>().Single(x=>x.Name==n);
        var note=Editor();
        Click(EditorNode<Button>(note,"NoteSave"));
        Check(EditorNode<TextBlock>(note,"NoteEditorStatus").Text=="请填写标题和正文。","empty new note cannot be saved");
        EditorNode<TextBox>(note,"NoteTitle").Text="Test only new knowledge";
        EditorNode<TextBox>(note,"NoteBody").Text="New local draft\nSecond line";
        Click(EditorNode<Button>(note,"NoteSave"));await Task.Delay(130);
        var saved=store.ReadPrivateKnowledgeForWorkspace().Single(x=>x.Title=="Test only new knowledge");
        var begin=store.ReadKnowledgeEdit(saved.Id)!;
        Check(Guid.TryParse(saved.Id,out _)&&begin.Body=="New local draft\nSecond line"&&kl.ItemCount==2&&
            KnowledgeNode<SelectableTextBlock>("AuthoredKnowledgeBody").Text==begin.Body,"new private note persists with stable ID and auto-selection");
        Click(KnowledgeNode<Button>("EditPrivateKnowledge"));await Task.Delay(130);
        note=Editor();
        Check(EditorNode<TextBox>(note,"NoteBody").Text==begin.Body,"editor reopens exact saved body");
        EditorNode<TextBox>(note,"NoteBody").Text="Discard this no-save redraft";
        Click(EditorNode<Button>(note,"NoteCancel"));await Task.Delay(130);
        Check(store.ReadKnowledgeEdit(saved.Id)==begin,"Cancel preserves both body and revision");
        Click(KnowledgeNode<Button>("EditPrivateKnowledge"));await Task.Delay(130);
        note=Editor();
        EditorNode<TextBox>(note,"NoteTitle").Text="Edited knowledge";
        EditorNode<TextBox>(note,"NoteBody").Text="Saved edited body";
        Click(EditorNode<Button>(note,"NoteSave"));await Task.Delay(130);
        using(var reopened=new BankStore(root))
            Check(reopened.ReadKnowledgeEdit(saved.Id) is {Title:"Edited knowledge",Body:"Saved edited body",Revision:2} &&
                reopened.ReadPrivateKnowledgeForWorkspace().Count==2,"edit survives reopening storage without duplicating note");
        Click(KnowledgeNode<Button>("EditPrivateKnowledge"));await Task.Delay(130);
        note=Editor();
        var original=store.ReadKnowledgeEdit(saved.Id)!;
        Check(store.SaveKnowledgeEdit(original,original.Title,"Newer note outside editor").Outcome==BankStore.KnowledgeSaveOutcome.Saved,"simulated concurrent database update");
        EditorNode<TextBox>(note,"NoteBody").Text="Stale edit must not replace newer body";
        Click(EditorNode<Button>(note,"NoteSave"));await Task.Delay(130);
        Check(store.ReadKnowledgeEdit(saved.Id)!.Body=="Newer note outside editor"&&EditorNode<TextBlock>(note,"NoteEditorStatus").Text!.Contains("未覆盖"),"stale editor cannot overwrite concurrent update");
        Click(EditorNode<Button>(note,"NoteCancel"));await Task.Delay(130);
        var importButton=KnowledgeNode<Button>("ImportPrivateKnowledge");
        var exportButton=KnowledgeNode<Button>("ExportPrivateKnowledge");
        Check(importButton.IsVisible&&exportButton.IsVisible,"JSON import/export entries present in private mode only");
        var synthetic=File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory,"Assets","MacPrivateKnowledgeFixture.json"));
        var cfm=kw.GetType().GetMethod("ConfirmPrivateKnowledgeImport",BindingFlags.Instance|BindingFlags.NonPublic)!;
        var want=BankStore.DecodeMacPrivateKnowledge(synthetic).Single();
        Check(want.EditionID=="9787524703235"&&want.QuestionReferences.SequenceEqual(new[]{"QA-MAC:23"}),"Swift-encoded Mac JSON retains ISBN and question link");
        Task Preview()=> (Task)cfm.Invoke(kw,[w,store,synthetic])!;
        Window ImportDialog()=>desktopLife.Windows.Single(x=>x.Title=="确认导入私人知识点");
        var ptask=Preview();await Task.Delay(120);
        Check(store.ReadKnowledgeEdit(want.Id) is null,"import preview does not write records");
        Click(EditorNode<Button>(ImportDialog(),"CancelKnowledgeImport"));await ptask;
        Check(store.ReadKnowledgeEdit(want.Id) is null,"canceling import does not write records");
        ptask=Preview();await Task.Delay(120);Click(EditorNode<Button>(ImportDialog(),"ConfirmKnowledgeImport"));await ptask;
        Check(store.ReadKnowledgeEdit(want.Id)?.Body==want.Body,"confirmed import saves authentic Mac record");
        var dup=store.ImportMacPrivateKnowledge([want with {Body="Do not overwrite"}]);
        Check(dup.Added==0&&dup.Skipped==1&&store.ReadKnowledgeEdit(want.Id)?.Body==want.Body,"duplicate same ID does not overwrite");
        bool badRejected=false;
        try {BankStore.DecodeMacPrivateKnowledge(System.Text.Encoding.UTF8.GetBytes("[{"+(char)34+"title"+(char)34+":")); }
        catch(System.Text.Json.JsonException){badRejected=true;}
        Check(badRejected&&store.ReadKnowledgeEdit(want.Id)?.Body==want.Body,"malformed file cannot change existing notes");
        bool publicRejected=false;
        try{store.ImportMacPrivateKnowledge([want with {Id="do-not-insert"},want with {Id="wrong-public",IsPublic=true}]);}
        catch(InvalidDataException){publicRejected=true;}
        Check(publicRejected&&store.ReadKnowledgeEdit("do-not-insert") is null,"invalid batch is rejected before any insert");
        var exports=store.ExportMacPrivateKnowledge();
        var roundtrip=BankStore.DecodeMacPrivateKnowledge(exports).Single(x=>x.Id==want.Id);
        Check(roundtrip.EditionID==want.EditionID&&roundtrip.QuestionReferences.SequenceEqual(want.QuestionReferences)&&
            roundtrip.Body==want.Body&&!roundtrip.IsPublic,"export has Mac-compatible shape and retains exact metadata");
        File.WriteAllBytes(Path.Combine(Root,"synthetic-roundtrip.json"),exports);
        var entry=KnowledgeNode<Button>("KnowledgeImages");
        Check(!entry.IsVisible,"image entry belongs only to public knowledge");
        KnowledgeNode<ComboBox>("KnowledgeLayer").SelectedIndex=0;
        Check(!importButton.IsVisible&&!exportButton.IsVisible,"no private JSON actions on public knowledge layer");
        Click(entry);await Task.Delay(160);
        var lifetime=(IClassicDesktopStyleApplicationLifetime)Current!.ApplicationLifetime!;
        var viewer=lifetime.Windows.Single(x=>x.Title=="图片资源");
        T ImageNode<T>(Window window,string n) where T:Control=>window.GetLogicalDescendants().OfType<T>().Single(x=>x.Name==n);
        var cp=ImageNode<ComboBox>(viewer,"KnowledgeImagePicker");
        var pic=ImageNode<Image>(viewer,"KnowledgeImage");
        Check(cp.Items.OfType<string>().SequenceEqual(new[]{"全身主要动脉分布图","全身主要静脉分布图"})&&pic.Source is not null,"Chinese figures open from actual public knowledge entry");
        cp.SelectedIndex=1;
        Check(pic.Source is not null&&ImageNode<TextBlock>(viewer,"PictureAttribution").Text!.Contains("仅本机学习资料"),"Chinese vein image opens and retains local-only attribution");
        var zoom=viewer.GetLogicalDescendants().OfType<Slider>().Single();
        zoom.Value=2;Click(ImageNode<Button>(viewer,"ImageFit"));
        Check(zoom.Value==1,"image zoom fits to window");
        viewer.Close();
        var viewType=typeof(App).Assembly.GetType("MedCore.App.Views.KnowledgeImageWindow")!;
        Window With(string lang)=>(Window)Activator.CreateInstance(viewType,[lang])!;
        var en=With("en");en.Show(w);
        var ep=ImageNode<ComboBox>(en,"KnowledgeImagePicker");
        Check(en.Title=="Image resources"&&ep.Items.OfType<string>().SequenceEqual(new[]{"Major Systemic Arteries","Major Systemic Veins"})&&
            ImageNode<Image>(en,"KnowledgeImage").Source is not null&&ImageNode<TextBlock>(en,"PictureAttribution").Text!.Contains("CC BY 3.0"),"English figures switch to exact language and keep attribution");
        ep.SelectedIndex=1;
        Check(ImageNode<Image>(en,"KnowledgeImage").Source is not null&&ImageNode<TextBlock>(en,"PictureAttribution").Text!.Contains("local study resource only"),"English vein image opens and remains local-only");
        en.Close();
        var tw=With("zh-Hant");tw.Show(w);
        Check(HasText(tw,"目前顯示簡體中文圖片。")&&ImageNode<Image>(tw,"KnowledgeImage").Source is not null,"traditional Chinese explicitly labels simplified figure fallback");
        tw.Close();
        var fr=With("fr");fr.Show(w);
        Check(ImageNode<ComboBox>(fr,"KnowledgeImagePicker").ItemCount==0&&ImageNode<Image>(fr,"KnowledgeImage").Source is null,"unchecked language shows no borrowed figures");
        fr.Close();
        var path=Path.Combine(AppContext.BaseDirectory,"Assets","LocalKnowledgeImages","arteries-en.png");
        File.Move(path,path+".preserved");File.WriteAllText(path,"tampered test raster");
        try { var bad=With("en");bad.Show(w);
            Check(ImageNode<Image>(bad,"KnowledgeImage").Source is null&&ImageNode<TextBlock>(bad,"ImageStatus").Text=="Image resource missing or invalid","tampered figure fails closed");
            bad.Close();
        } finally {File.Delete(path);File.Move(path+".preserved",path);}
        const string official="5D4BC0A9-3107-56D5-B3CE-AD1E2D0DDC2F:1";
        var linked=bank.Single(x=>x.Id==official);
        var realIndex=(TextbookEvidenceIndex)Read("Evidence");
        var proof=realIndex.For(official);
        Check(linked.CatalogEditionID=="9787524700302" && proof.Select(x=>x.Page).SequenceEqual(new[]{5,94}),
            "stable signed question retains two official source pages");
        string segment1="QA exact source passage one";string segment2="QA exact source passage two";
        byte[] bytes=System.Text.Encoding.UTF8.GetBytes("第5页\n"+segment1+"\n第94页\n"+segment2);
        File.WriteAllBytes(Path.Combine(root,"Textbooks","9787524700302.txt"),bytes);
        string H(byte[] input)=>Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(input));
        object Anchor(int page,string segment)=>new {questionID=official,edition="9787524700302",page,
            heading="",anchor="sha256:"+H(System.Text.Encoding.UTF8.GetBytes(segment)),paragraphHash=H(System.Text.Encoding.UTF8.GetBytes(segment)),
            bookHash=H(bytes),inferred=false};
        var fake=Path.Combine(root,"native-evidence-qa.json");
        File.WriteAllBytes(fake,System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new[]{Anchor(5,segment1),Anchor(94,segment2),Anchor(94,"stale paragraph digest")}));
        Set("Evidence",TextbookEvidenceIndex.Load(fake));
        store.RecordAttempt(official,0,false);
        var inputLinks=new[]{
            want with {Id="linked-evidence-qa",Body="Exact private note tie",EditionID="9787524700302",QuestionReferences=[official]},
            want with {Id="wrong-edition-evidence-qa",Body="DO NOT DISPLAY DIFFERENT EDITION",EditionID="9787524703235",QuestionReferences=[official]}
        };
        store.ImportMacPrivateKnowledge(inputLinks);
        Click(ById(w,"sidebar-mistakes"));
        var rr=(Control)host.Content!;
        var rl=rr.GetLogicalDescendants().OfType<ListBox>().Single(x=>x.Name=="ReviewQuestionList");
        int row=rl.Items.OfType<ListBoxItem>().ToList().FindIndex(x=>(x.Content as Panel)!.Children.OfType<TextBlock>().First().Text==linked.Prompt);
        Check(row>=0,"exact official multi-anchor question is carried from mistakes");
        rl.SelectedIndex=row;await Task.Delay(260);
        var chosenView=rr.GetLogicalDescendants().OfType<ContentControl>().Single(x=>x.Name=="ReviewQuestionDetail").Content as Control;
        Check(chosenView?.FindControl<TextBlock>("Prompt")?.Text==linked.Prompt,"original selected mistake rendered");
        var tick=chosenView!.GetLogicalDescendants().OfType<RadioButton>().FirstOrDefault();
        if(tick is not null)tick.IsChecked=true;
        Click(chosenView.FindControl<Button>("OpenExact")!);await Task.Delay(100);
        for(int tries=0;tries<12&&!desktopLife.Windows.Any(x=>x.Title=="教材原文依据");tries++)await Task.Delay(100);
        Check(desktopLife.Windows.Any(x=>x.Title=="教材原文依据"),"evidence dialog opens once review detail mounts");
        var ew=desktopLife.Windows.Single(x=>x.Title=="教材原文依据");
        var allAnchors=ew.GetLogicalDescendants().OfType<Button>().Where(b=>b.Name=="ExactEvidenceAnchor").ToArray();
        Check(allAnchors.Length==3,"opens every exact same-edition locator plus stale fixture");
        Click(allAnchors[0]);
        Check(EditorNode<SelectableTextBlock>(ew,"ExactEvidenceBody").Text==segment1,"first anchor resolves exact passage");
        Click(allAnchors[1]);
        Check(EditorNode<SelectableTextBlock>(ew,"ExactEvidenceBody").Text==segment2,"second anchor resolves separately");
        Click(allAnchors[2]);
        Check(EditorNode<SelectableTextBlock>(ew,"ExactEvidenceBody").Text==""&&EditorNode<TextBlock>(ew,"ExactEvidenceStatus").Text!.Contains("未跳转"),"stale anchor clears old text and does not jump");
        Click(EditorNode<Button>(ew,"ReturnFromEvidence"));await Task.Delay(110);
        Check(rl.SelectedIndex==row&&chosenView.FindControl<TextBlock>("Prompt")?.Text==linked.Prompt&&
            (tick is null||tick.IsChecked==true),"return preserves exact question and current selection");
        Click(chosenView.FindControl<Button>("OpenLinkedPrivateKnowledge")!);await Task.Delay(100);
        var kn=desktopLife.Windows.Single(x=>x.Title=="关联的私人知识点");
        Check(kn.GetLogicalDescendants().OfType<SelectableTextBlock>().Single().Text=="Exact private note tie","question shows only exact private links from same edition");
        kn.Close();
        var studyFile=Path.Combine(root,"Textbooks","9787524700302.txt");
        File.WriteAllText(studyFile,"第5页\n第一章 运动系统\nOnly this selected sentence. Do not capture this neighbor.\n第6页\nOther page.");
        var moreNavigation=w.GetLogicalDescendants().OfType<Expander>().First(x=>x.Header is TextBlock tb&&tb.Text=="更多");
        moreNavigation.IsExpanded=true;
        Click(ById(w,"sidebar-textbook"));await Task.Delay(180);
        var reader=(Control)host.Content!;
        var readerText=reader.FindControl<SelectableTextBlock>("Body")!;
        var capture=reader.FindControl<Button>("SaveTextbookSelection")!;
        Check(!capture.IsEnabled&&readerText.Text!.Contains("Only this selected sentence."),"blank reader selection cannot be saved");
        const string quoted ="Only this selected sentence.";
        int offset=readerText.Text!.IndexOf(quoted,StringComparison.Ordinal);
        readerText.SelectionStart=offset;readerText.SelectionEnd=offset+quoted.Length;
        Check(capture.IsEnabled&&readerText.SelectedText==quoted,"actual textbook selection enables capture");
        Click(capture);await Task.Delay(160);
        var snippet=Editor();
        Check(EditorNode<TextBox>(snippet,"NoteBody").Text==quoted&&EditorNode<TextBlock>(snippet,"NoteCitation").Text!.Contains("第 5 页"),"only selected text and source page appear in draft");
        Click(EditorNode<Button>(snippet,"NoteCancel"));await Task.Delay(140);
        Check(!store.ReadPrivateKnowledgeForWorkspace().Any(x=>x.Body.Contains(quoted)),"cancelled textbook capture creates no note");
        Click(capture);await Task.Delay(160);
        snippet=Editor();Click(EditorNode<Button>(snippet,"NoteSave"));await Task.Delay(140);
        var savedClip=store.ReadPrivateKnowledgeForWorkspace().Single(x=>x.Body.Contains(quoted));
        Check(savedClip.Edition=="9787524700302"&&savedClip.Chapter=="第一章 运动系统"&&savedClip.Textbook=="人体解剖学"&&
            savedClip.Body.Contains("第 5 页")&&!savedClip.Body.Contains("neighbor"),"saved clipping retains correct ISBN, chapter and page; excludes adjacent text");
        var portableClip=BankStore.DecodeMacPrivateKnowledge(store.ExportMacPrivateKnowledge()).Single(x=>x.Id==savedClip.Id);
        Check(portableClip.Body==savedClip.Body&&portableClip.EditionID==savedClip.Edition,"textbook source survives Mac JSON export format");
        var chapterText=readerText.Text!;
        var originalBytes=File.ReadAllBytes(studyFile);
        var toggle=reader.FindControl<Button>("ToggleTextbookHighlight")!;
        Check(toggle.IsEnabled,"highlight enabled only on actual text selection");
        Click(toggle);await Task.Delay(140);
        static string[] Marks(SelectableTextBlock text)=>text.Inlines!.OfType<Avalonia.Controls.Documents.Run>()
            .Where(r=>r.Background is not null).Select(r=>r.Text!).ToArray();
        Check(Marks(readerText).SequenceEqual(new[]{quoted}),"native reader colors only the exact selected span");
        Check(readerText.Inlines!.OfType<Avalonia.Controls.Documents.Run>().Select(r=>r.Text).Aggregate("",(a,b)=>a+b)==chapterText,
            "colored runs preserve every original page character");
        Check(File.ReadAllBytes(studyFile).SequenceEqual(originalBytes)&&
            store.ReadPrivateKnowledgeForWorkspace().Count(x=>x.Body.Contains(quoted))==1,"highlight leaves textbook bytes and notes untouched");
        Click(reader.GetLogicalDescendants().OfType<Button>().Single(b=>b.Content?.ToString()=="下一页"));
        Check(Marks(readerText).Length==0&&!toggle.IsEnabled,"adjacent page does not inherit highlight or selection");
        Click(reader.GetLogicalDescendants().OfType<Button>().Single(b=>b.Content?.ToString()=="上一页"));
        Check(Marks(readerText).SequenceEqual(new[]{quoted}),"flipping back restores stored highlight");
        async Task<Control> ReopenReader() {
            Click(ById(w,"sidebar-practice"));await Task.Delay(90);
            Click(ById(w,"sidebar-textbook"));await Task.Delay(160);return (Control)host.Content!;
        }
        var highlightReader=await ReopenReader();
        var retext=highlightReader.FindControl<SelectableTextBlock>("Body")!;
        Check(!ReferenceEquals(reader,highlightReader)&&Marks(retext).SequenceEqual(new[]{quoted}),"fresh reader restores native highlight from disk");
        retext.SelectionStart=offset;
        retext.SelectionEnd=offset+quoted.Length;
        var remove=highlightReader.FindControl<Button>("ToggleTextbookHighlight")!;
        Check(remove.IsEnabled&&retext.SelectedText==quoted&&remove.Content?.ToString()=="取消选中高亮",
            "highlighted text stays selectable for either removal or private notebook");
        retext.SelectionEnd=offset+quoted.Length+2;
        Click(remove);
        Check(Marks(retext).Length==1&&highlightReader.FindControl<TextBlock>("ReaderStatus")!.Text!.Contains("重叠"),
            "overlapping selection rejected without losing existing highlight");
        retext.SelectionEnd=offset+quoted.Length;
        File.WriteAllText(studyFile,System.Text.Encoding.UTF8.GetString(originalBytes).Replace("Only this", "Changed: Only this",StringComparison.Ordinal));
        var revised=await ReopenReader();
        Check(Marks(revised.FindControl<SelectableTextBlock>("Body")!).Length==0,"revised page bytes do not inherit an old highlight position");
        File.WriteAllBytes(studyFile,originalBytes);
        highlightReader=await ReopenReader();retext=highlightReader.FindControl<SelectableTextBlock>("Body")!;
        retext.SelectionStart=offset;retext.SelectionEnd=offset+quoted.Length;
        Click(highlightReader.FindControl<Button>("ToggleTextbookHighlight")!);
        Check(Marks(retext).Length==0&&Marks((await ReopenReader()).FindControl<SelectableTextBlock>("Body")!).Length==0,
            "explicit removal survives reopening");
        Check(new TextbookHighlightStore(store.DataDirectory,"different-edition",5,chapterText).Read().Count==0&&
            new TextbookHighlightStore(Path.Combine(root,"different-profile"),"9787524700302",5,chapterText).Read().Count==0,
            "private highlight persistence isolated by edition and profile");
        const string repeated="气机升降";
        File.WriteAllText(studyFile,"第5页\n第一章 运动系统\n甲𠮷："+repeated+"。\n乙："+repeated+"，复核。");
        var unicodeReader=await ReopenReader();
        var unicodeBody=unicodeReader.FindControl<SelectableTextBlock>("Body")!;
        var unicodePage=unicodeBody.Text!;
        int occurrence=unicodePage.LastIndexOf(repeated,StringComparison.Ordinal);
        Check(unicodePage.IndexOf(repeated,StringComparison.Ordinal)<occurrence && unicodePage.Contains("𠮷"),
            "fixture places an astral character before two identical phrases");
        unicodeBody.SelectionStart=occurrence;unicodeBody.SelectionEnd=occurrence+repeated.Length;
        Click(unicodeReader.FindControl<Button>("ToggleTextbookHighlight")!);
        var zoomButton=Buttons(unicodeReader).Single(b=>b.Tag?.ToString()=="mc-i18n:放大");
        var widthBefore=unicodeBody.Bounds.Width;
        var sizeBefore=unicodeBody.FontSize;
        unicodeReader.Width=680;
        Click(zoomButton);Click(zoomButton);await Task.Delay(200);
        var colorRuns=unicodeBody.Inlines!.OfType<Avalonia.Controls.Documents.Run>().ToArray();
        Check(unicodeBody.FontSize>sizeBefore&&unicodeBody.Bounds.Width<widthBefore&&
            colorRuns.Length==3&&colorRuns[0].Text==unicodePage[..occurrence]&&colorRuns[0].Background is null&&
            colorRuns[1].Text==repeated&&colorRuns[1].Background is not null&&colorRuns[2].Background is null,
            "only the second identical phrase is marked after native narrower reflow and zoom");
        unicodeBody.SelectionStart=occurrence;unicodeBody.SelectionEnd=occurrence+repeated.Length;
        Click(unicodeReader.FindControl<Button>("SaveTextbookSelection")!);await Task.Delay(160);
        var unicodeClip=Editor();
        Check(EditorNode<TextBox>(unicodeClip,"NoteBody").Text==repeated&&
            EditorNode<TextBlock>(unicodeClip,"NoteCitation").Text!.Contains("第 5 页")&&
            EditorNode<TextBlock>(unicodeClip,"NoteCitation").Text!.Contains("9787524700302"),
            "second-phrase excerpt preserves exact selection and citation after zoom");
        Click(EditorNode<Button>(unicodeClip,"NoteCancel"));await Task.Delay(150);
        w.Close();
    }
    sealed class Reject:HttpMessageHandler
    { protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r,CancellationToken ct)=>throw new InvalidOperationException("Fixture forbids network"); }
}
