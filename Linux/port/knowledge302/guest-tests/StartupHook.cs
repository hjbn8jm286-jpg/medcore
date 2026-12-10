using System.Reflection;
using System.Text.Json;
public class StartupHook
{
 public static void Initialize()
 {
  try { Run(); Console.WriteLine("PASS Linux302 catalog, fallback, 371 PNGs and source pages, tamper rejection");Environment.Exit(0); }
  catch(Exception e){Console.Error.WriteLine(e);Environment.Exit(1);}
 }
 static void Run()
 {
  var assembly=Assembly.Load("MedCore");
  var ordering=assembly.GetType("MedCore.App.LinuxKnowledgeOrder",true)!;
  var orderMethod=ordering.GetMethod("Ordered",BindingFlags.NonPublic|BindingFlags.Static)!.MakeGenericMethod(typeof(string));
  var ordered=(IReadOnlyList<string>)orderMethod.Invoke(null,new object[]{
      new[]{"late","b","a","other","intro"}, (Func<string,string>)(x=>x),
      (Func<string,string>)(x=>x=="late"?"第二章 思维方式":x=="intro"?"绪论":"第一章 哲学基础"),
      (Func<string,string?>)(x=>x=="other"?"other":"9787524703235"),
      (Func<string,IReadOnlyList<string>>)(x=>new[]{"第一章 哲学基础","第二章 思维方式"}),
      new Dictionary<string,int>{{"late",0},{"a",1},{"b",2},{"other",0}} })!;
  if(string.Join(',',ordered)!="a,b,other,late,intro")throw new Exception("Production ordering precedence mismatch");
  Console.WriteLine("PASS production chapter/source order and edition isolation");
  var type=assembly.GetType("MedCore.App.Views.Linux229TextbookFigureCatalog",true)!;
  var policyType=type.GetNestedType("Policy",BindingFlags.NonPublic)!;
  var policies=(Array)type.GetField("Policies",BindingFlags.NonPublic|BindingFlags.Static)!.GetValue(null)!;
  var constructor=type.GetConstructors(BindingFlags.Instance|BindingFlags.NonPublic).Single(c=>c.GetParameters().Length==3);
  var bundled=Path.Combine(AppContext.BaseDirectory,"Assets","MedCoreTextbookOriginals");
  var scratch=Path.Combine(Path.GetTempPath(),"medcore302-catalog-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(scratch);
  try
  {
   var catalog=constructor.Invoke(new object?[]{Path.Combine(scratch,"absent"),policies,bundled});
   var load=type.GetMethod("Load")!;var image=type.GetMethod("Image")!;
   var page=type.GetMethods().Single(m=>m.Name=="OriginalPage"&&m.GetParameters().Length==1);
   var defaultCatalog=type.GetConstructor(new[]{typeof(string)})!.Invoke(new object[]{Path.Combine(scratch,"absent")});
   var verifiedBook=type.GetMethod("VerifiedBook")!;
   foreach(var isbn in new[]{"9787524700302","9787524703235"})
       _=verifiedBook.Invoke(defaultCatalog,new object[]{isbn});
   Console.WriteLine("PASS production favorites/original-text constructor fallback");
   var count=0;
   foreach(var policy in policies)
   {
    var result=load.Invoke(catalog,new object?[]{policy,CancellationToken.None})!;
    var items=(Array)result.GetType().GetProperty("Items")!.GetValue(result)!;
    foreach(var item in items)
    {
     var bytes=(byte[])image.Invoke(catalog,new[]{item})!;
     if(bytes.Length<8)throw new Exception("Empty PNG");
     var original=page.Invoke(catalog,new[]{item})!;
     if(string.IsNullOrWhiteSpace((string)original.GetType().GetProperty("Text")!.GetValue(original)!))throw new Exception("Empty source page");
     count++;
    }
    Console.WriteLine("Verified "+policyType.GetProperty("Isbn")!.GetValue(policy)+": "+items.Length+" PNGs/source pages");
   }
   if(count!=371)throw new Exception("Expected371 figures, got "+count);
   var explicitRoot=Path.Combine(scratch,"explicit");Directory.CreateDirectory(explicitRoot);
   var explicitCatalog=constructor.Invoke(new object?[]{explicitRoot,policies,null});
   try{load.Invoke(explicitCatalog,new object?[]{policies.GetValue(1),CancellationToken.None});throw new Exception("Explicit directory unexpectedly fell back");}
   catch(TargetInvocationException e)when(e.InnerException is FileNotFoundException){Console.WriteLine("PASS explicit chosen directory does not silently fall back");}
   var local=Path.Combine(scratch,"local");
   var tcm=Path.Combine(local,"9787524703235-illustrated");Directory.CreateDirectory(tcm);
   File.WriteAllText(Path.Combine(tcm,"manifest.json"),"{}");
   var broken=constructor.Invoke(new object?[]{local,policies,bundled});
   try {load.Invoke(broken,new object?[]{policies.GetValue(1),CancellationToken.None});throw new Exception("Tampered local manifest hidden by fallback");}
   catch(TargetInvocationException e)when(e.InnerException is InvalidDataException){Console.WriteLine("PASS tampered local edition rejected, no bundled substitution");}
   // Existing valid local edition wins even if the supplied bundle does not exist.
   Directory.Delete(tcm,true);
   foreach(var src in Directory.EnumerateFiles(Path.Combine(bundled,"9787524703235-illustrated"),"*",SearchOption.AllDirectories))
   {
    var dest=Path.Combine(tcm,Path.GetRelativePath(Path.Combine(bundled,"9787524703235-illustrated"),src));
    Directory.CreateDirectory(Path.GetDirectoryName(dest)!);File.Copy(src,dest);
   }
   var preferred=constructor.Invoke(new object?[]{local,policies,Path.Combine(scratch,"no-bundle")});
   load.Invoke(preferred,new object?[]{policies.GetValue(1),CancellationToken.None});
   Console.WriteLine("PASS valid local edition preferred");
  }
  finally{Directory.Delete(scratch,true);}
 }
}
