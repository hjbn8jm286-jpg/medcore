using MedCore.App;
using System.Text.Json;
record Point(string Id,string Chapter,string Edition);
class Program
{
 static void Main(string[] args)
 {
  var chapterNames=new[]{"第一章 哲学基础","第二章 思维方式","第十章 示例"};
  var p=new[]{new Point("late","第二章 思维方式","9787524703235"),new Point("b","第一章 哲学基础","9787524703235"),new Point("a","第一章 哲学基础","9787524703235"),new Point("other","第一章 哲学基础","other"),new Point("intro","绪论","9787524703235")};
  var ordered=LinuxKnowledgeOrder.Ordered(p,x=>x.Id,x=>x.Chapter,x=>x.Edition,x=>chapterNames,new Dictionary<string,int>{{"late",0},{"a",1},{"b",2},{"other",0}});
  if(string.Join(',',ordered.Select(x=>x.Id))!="a,b,other,late,intro")throw new Exception("Chapter/edition/ordinal precedence");
  if(LinuxKnowledgeOrder.Rank("第１０章 示例",chapterNames)!=1010 || LinuxKnowledgeOrder.Rank("第十一章 示例",[])!=1011)throw new Exception("Numeric / normalized chapter");
  var stable=LinuxKnowledgeOrder.Ordered(p,x=>x.Id,x=>"",x=>x.Edition,x=>Array.Empty<string>(),new Dictionary<string,int>());
  if(!stable.SequenceEqual(p))throw new Exception("Stable fallback");
  if(args.Length==2)
  {
   using var doc=JsonDocument.Parse(File.ReadAllBytes(args[0]));
   var map=JsonSerializer.Deserialize<Dictionary<string,int>>(File.ReadAllBytes(args[1]))!;
   var rows=doc.RootElement.EnumerateArray().Select(x=>x.GetProperty("point")).Select(x=>new Point(x.GetProperty("id").GetString()!,x.GetProperty("chapter").GetString()!,x.GetProperty("editionID").GetString()!)).ToArray();
   var result=LinuxKnowledgeOrder.Ordered(rows,x=>x.Id,x=>x.Chapter,x=>x.Edition,x=>Array.Empty<string>(),map);
   if(result.Count!=460||result.Select(x=>x.Id).Distinct().Count()!=460||!result.Select(x=>x.Id).Order().SequenceEqual(rows.Select(x=>x.Id).Order()))throw new Exception("Real dataset identities changed");
   Console.WriteLine($"PASS real dataset: {result.Count} records, {rows.Count(x=>map.ContainsKey(x.Id))} source ordinals");
  }
  Console.WriteLine("PASS chapter rank, normalized/fullwidth numbers, edition-specific ordinals, stable missing-order fallback");
 }
}
