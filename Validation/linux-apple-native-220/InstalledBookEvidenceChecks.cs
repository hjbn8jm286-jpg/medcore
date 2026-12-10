using System;using System.IO;using System.Linq;using System.Collections.Generic;
using MedCore.Core.Data;
var index=TextbookEvidenceIndex.Load(args[0]);
foreach(var (question, isbn, hash, pages) in new[]{
("5D4BC0A9-3107-56D5-B3CE-AD1E2D0DDC2F:1","9787524700302","43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c",new[]{5,94}),
("D1E13881-8A2F-5C5F-8542-6D3366A69D18:101","9787524703235","eb9eba35b0755847801fb94ac69cf1fb7a8e81537cd3b782f95344bd6b1e1925",new[]{105,120})})
{
    var path=Directory.EnumerateFiles(args[1],"*.txt",SearchOption.AllDirectories)
        .Concat(Directory.Exists(args[2])?Directory.EnumerateFiles(args[2],"*.txt",SearchOption.AllDirectories):Array.Empty<string>())
        .Where(f=>Path.GetFileName(f).Contains(isbn)&&new FileInfo(f).Length<10_000_000)
        .FirstOrDefault(f=>Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(File.ReadAllBytes(f)))==hash);
    if(path is null)throw new Exception("Exact original is not installed");
    var hits=index.For(question);
    if(!hits.Select(x=>x.Page).SequenceEqual(pages)||hits.Any(h=>h.EditionId!=isbn||VerifiedParagraphReader.TryOpen(path,h) is null))
      throw new Exception("Exact source paragraph verification failed "+isbn);
    Console.WriteLine("PASS installed edition "+isbn+" exact paragraphs verified on pages "+string.Join(", ",pages));
}
