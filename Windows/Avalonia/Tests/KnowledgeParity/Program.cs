using MedCore.Core.Data;
using MedCore.App.Views;

var root = args[0];
var catalog = new TextbookFigureCatalog(root);
var figures = 0;
foreach(var policy in TextbookFigureCatalog.Policies) {
    var book = catalog.Load(policy);
    var expected = policy.Isbn == "9787524700302" ? 343 : 28;
    Require(book.Items.Length == expected && book.Missing.Length == 0, $"{policy.Name} complete catalog");
    foreach(var image in book.Items) {
        Require(catalog.Image(image).Length > 0, "fully decoded image");
        Require(catalog.OriginalPage(image).Number == image.Page, "verified printed-page link");
        figures++;
    }
    Console.WriteLine($"PASS {policy.Isbn}: {book.Items.Length} decoded images and original-page links");
}
var input = new[] {
    new Row("b","第二章","9787524703235"), new Row("a","第一章","9787524703235"),
    new Row("d","第一章","9787524703235"), new Row("c","第一章","9787524703235"),
    new Row("unknown","附录","9787524703235")
};
var ordinals = new Dictionary<string,int> { ["b"]=0,["a"]=3,["c"]=2,["d"]=2 };
var sorted = PublicKnowledgePresentation.Ordered(input,x=>x.Id,x=>x.Chapter,_=>"中医基础理论",x=>x.Edition,ordinals);
Require(string.Join(",", sorted.Select(x=>x.Id)) == "d,c,a,b,unknown", "chapter before source ordinal, stable tie and unknown last");
var otherEdition=input.Select(x=>x with { Edition="other" }).ToArray();
Require(string.Join(",",PublicKnowledgePresentation.Ordered(otherEdition,x=>x.Id,x=>x.Chapter,_=>"",x=>x.Edition,ordinals).Select(x=>x.Id)) == "a,d,c,b,unknown", "workbook ordinals never reorder another edition");
var temp=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),".medcore-image-negative-"+Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(temp);
try {
    var policy=TextbookFigureCatalog.Policies[1];var bookDir=Path.Combine(temp,policy.Isbn+policy.Suffix);Directory.CreateDirectory(bookDir);
    File.WriteAllText(Path.Combine(bookDir,"manifest.json"),"{}");
    Reject(()=>new TextbookFigureCatalog(temp).Load(policy),"tampered manifest");
    Directory.Delete(bookDir,true);
    Directory.CreateSymbolicLink(bookDir,Path.Combine(root,policy.Isbn+policy.Suffix));
    Reject(()=>new TextbookFigureCatalog(temp).Load(policy),"linked textbook directory");
    Directory.Delete(bookDir);
} finally { Directory.Delete(temp,true); }
Console.WriteLine($"PASS {figures} illustrations; ordering; tamper and link rejection");
static void Require(bool ok,string message) { if(!ok)throw new Exception(message); }
static void Reject(Action action,string message) { try { action(); } catch(Exception e) when(e is IOException or InvalidDataException) { Console.WriteLine("PASS reject "+message);return; } throw new Exception("accepted "+message); }
record Row(string Id,string Chapter,string Edition);
