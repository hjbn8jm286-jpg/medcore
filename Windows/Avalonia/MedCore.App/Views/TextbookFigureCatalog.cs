using System.Globalization;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;
using SkiaSharp;

namespace MedCore.App.Views;

internal sealed class TextbookFigureCatalog
{
    internal sealed record Policy(string Isbn,string Name,string Suffix,string TextSha,string ManifestSha,
        int LastPage,int MaxCount,int? ExactCount,int TotalCap,bool MissingAllowed,
        string? AlternateManifestSha=null)
    {
        internal bool AcceptsManifest(string hash)=>hash==ManifestSha||
            (AlternateManifestSha is not null&&hash==AlternateManifestSha);
    }
    internal sealed record Figure(string Isbn,string Book,string Chapter,int Page,string Caption,string File,string Sha)
    {
        public string Id=>string.Join('\u001f',Isbn,Page.ToString(CultureInfo.InvariantCulture),Caption,File);
    }
    internal sealed record Result(Policy Book,Figure[] Items,int[] Missing);
    sealed record Manifest(string EditionID,string TextSHA256,string? TextFile,int? FirstPage,int? LastPage,ImageRecord[] Figures);
    sealed record ImageRecord(int Page,string Caption,string File,string Sha256);
    static readonly JsonSerializerOptions Json=new(){PropertyNameCaseInsensitive=true};
    static readonly Regex PageMark=new(@"^第([0-9]+)页(?:〔[^〕]*〕)?$",RegexOptions.CultureInvariant);
    static readonly Regex FigureMark=new(@"^图\s*([0-9]+)",RegexOptions.CultureInvariant);
    static readonly Regex FigureFile=new(@"\Afigures/[^/\\\x00]+\.png\z",RegexOptions.CultureInvariant);
    static readonly string[] Chapters=["一","二","三","四","五","六","七","八","九","十"];
    internal static readonly Policy[] Policies=[
        new("9787524700302","人体解剖学","-figures","43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c",
            "68220f0e563a96ff5834ac40bb4dfb0d6ad177da0350133cd6f82c45c1c708cc",244,1000,null,500_000_000,true,
            "e85da52eb68730aa1f18cf9b5fd0629f3856fb43022e45f9594fe8905db7b072"),
        new("9787524703235","中医基础理论","-illustrated","eb9eba35b0755847801fb94ac69cf1fb7a8e81537cd3b782f95344bd6b1e1925",
            "7907b6f6f49db61dc99351877b5bfa158f1f0960a31a5db222a224e0b8070c89",194,28,28,200_000_000,false)
    ];
    readonly string root;
    readonly IReadOnlyList<Policy> validPolicies;
    public TextbookFigureCatalog(string root):this(root,Policies){}
    internal TextbookFigureCatalog(string root,IReadOnlyList<Policy> validPolicies)
        {this.root=root;this.validPolicies=validPolicies;}
    internal static string SelectRoot(string local,string bundled,Policy policy,string? selectedRoot=null)
    {
        if(selectedRoot is not null)return selectedRoot;
        try
        {
            // Presence includes invalid files, links and inaccessible directories:
            // they must be reported rather than hidden by bundled substitution.
            _=File.GetAttributes(Path.Combine(local,policy.Isbn+policy.Suffix));
            return local;
        }
        catch(FileNotFoundException){return bundled;}
        catch(DirectoryNotFoundException){return bundled;}
    }
    static string Hash(byte[] bytes)=>Convert.ToHexStringLower(SHA256.HashData(bytes));
    static bool IsHash(string n)=>n is {Length:64}&&n.All(c=>c is >= '0' and <= '9' or >= 'a' and <= 'f');
    static InvalidDataException Bad(string msg)=>new(msg);
    static string FileName(string raw)
    {
        if(string.IsNullOrEmpty(raw)||raw is "." or ".."||raw.Contains('/')||raw.Contains('\\')||raw.Contains('\0'))
            throw Bad("无效的本机资源路径。");
        return raw;
    }

    // Every resource is read-only and hash pinned. Reject reparse points at every
    // level; Windows FileShare.Read also prevents replacement during the read.
    sealed class DirectoryRef : IDisposable
    {
        public string Path { get; }
        public DirectoryRef(string path) { Path=System.IO.Path.GetFullPath(path); CheckPath(Path,true); }
        public void Dispose() { }
    }
    static void CheckPath(string path,bool directory)
    {
        var full=System.IO.Path.GetFullPath(path);
        var current=System.IO.Path.GetPathRoot(full)!;
        foreach(var part in full[current.Length..].Split(System.IO.Path.DirectorySeparatorChar,StringSplitOptions.RemoveEmptyEntries))
        {
            current=System.IO.Path.Combine(current,part);
            if((File.GetAttributes(current)&FileAttributes.ReparsePoint)!=0)throw Bad("不读取链接教材资源。");
        }
        if(((File.GetAttributes(full)&FileAttributes.Directory)!=0)!=directory)throw Bad("教材资源类型不符。");
    }
    DirectoryRef Root()=>new(root);
    static DirectoryRef Dir(DirectoryRef parent,string name)=>new(System.IO.Path.Combine(parent.Path,FileName(name)));
    static byte[] ReadLocalRegularFile(DirectoryRef parent,string name,int limit)
    {
        var path=System.IO.Path.Combine(parent.Path,FileName(name)); CheckPath(path,false);
        using var file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read);
        CheckPath(path,false);
        if(file.Length is <1 || file.Length>limit)throw Bad("教材资源大小不符。");
        var bytes=new byte[(int)file.Length];file.ReadExactly(bytes);
        if(file.ReadByte()!=-1)throw Bad("教材资源读取期间发生变化。");
        return bytes;
    }
    static bool AnimatedPng(byte[] data)
    {
        var i=8;
        while(i+12<=data.Length)
        {
            var length=System.Buffers.Binary.BinaryPrimitives.ReadUInt32BigEndian(data.AsSpan(i,4));
            if(length>int.MaxValue || (long)i+12+length>data.Length)throw Bad("PNG 数据不完整。");
            if(data.AsSpan(i+4,4).SequenceEqual("acTL"u8))return true;
            i+=12+(int)length;
        }
        return false;
    }
    static byte[] CheckPng(DirectoryRef directory,string name,string pin,bool full)
    {
        var img=ReadLocalRegularFile(directory,name,20_000_000);
        if(Hash(img)!=pin||!img.AsSpan().StartsWith(new byte[]{137,80,78,71,13,10,26,10}))throw Bad("教材插图内容不符。");
        using var data=SKData.CreateCopy(img);using var codec=SKCodec.Create(data);
        if(codec is null||codec.EncodedFormat!=SKEncodedImageFormat.Png||codec.FrameCount>1||
           AnimatedPng(img))throw Bad("教材插图格式不符。");
        var w=codec.Info.Width;var h=codec.Info.Height;
        if(w is <1 or >12000||h is <1 or >12000||(long)w*h>40_000_000)throw Bad("教材插图尺寸超过限制。");
        if(full)
        {
            using var bitmap=new SKBitmap(w,h);
            if(bitmap.GetPixels()==IntPtr.Zero||codec.GetPixels(bitmap.Info,bitmap.GetPixels())!=SKCodecResult.Success)
                throw Bad("教材插图无法完整读取。");
        }
        return img;
    }

    public Result Load(Policy book,CancellationToken ct=default)
    {
        using var parent=Root();
        using var overlay=Dir(parent,book.Isbn+book.Suffix);
        var raw=ReadLocalRegularFile(overlay,"manifest.json",1_000_000);
        // Linux uses the reviewed built-in pins only. A user-created receipt
        // in this folder cannot promote a changed manifest as reviewed.
        var manifestSha=Hash(raw);
        if(!book.AcceptsManifest(manifestSha))throw Bad("教材插图清单未通过本版校验。");
        var m=JsonSerializer.Deserialize<Manifest>(raw,Json);
        if(m is null||m.EditionID!=book.Isbn||m.TextSHA256!=book.TextSha||
           m.Figures is not {Length:>0}||m.Figures.Length>book.MaxCount||
           (book.ExactCount is int n&&(m.Figures.Length!=n||m.FirstPage!=1||m.LastPage!=book.LastPage||
                                        m.TextFile is null||!m.TextFile.EndsWith(".txt",StringComparison.Ordinal))))
            throw Bad("教材版本或资源清单不符。");
        var original=book.MissingAllowed?ReadLocalRegularFile(parent,book.Isbn+"-clean-reading-final.txt",10_000_000):
            ReadLocalRegularFile(overlay,FileName(m.TextFile!),10_000_000);
        if(Hash(original)!=book.TextSha)throw Bad("教材正文未通过本版校验。");
        var pages=ReadPages(original,book.LastPage);
        using var images=Dir(overlay,"figures");
        var seen=new HashSet<string>(StringComparer.Ordinal);
        var index=HeadingIndex(pages);
        var good=new List<Figure>();var missing=new List<int>();long total=0;
        foreach(var x in m.Figures)
        {
            ct.ThrowIfCancellationRequested();
            if(x is null||!pages.ContainsKey(x.Page)||string.IsNullOrWhiteSpace(x.Caption)
               ||StringInfo.ParseCombiningCharacters(x.Caption).Length>200||
               string.IsNullOrEmpty(x.File)||!FigureFile.IsMatch(x.File)||!seen.Add(x.File)||!IsHash(x.Sha256))
                throw Bad("教材插图条目无效或重复。");
            try {total+=CheckPng(images,x.File[8..],x.Sha256,full:false).Length;}
            catch(FileNotFoundException) when(book.MissingAllowed){missing.Add(x.Page);continue;}
            if(total>book.TotalCap)throw Bad("教材插图总大小超过限制。");
            good.Add(new(book.Isbn,book.Name,Chapter(index,pages,x.Page,x.Caption),x.Page,x.Caption,x.File,x.Sha256));
        }
        if(Hash(ReadLocalRegularFile(overlay,"manifest.json",1_000_000))!=manifestSha)throw Bad("教材插图清单读取期间已变化。");
        return new(book,good.OrderBy(x=>x.Page).ToArray(),missing.ToArray());
    }

    public byte[] Image(Figure row)
    {
        var policy=validPolicies.Single(p=>p.Isbn==row.Isbn);
        using var parent=Root();using var overlay=Dir(parent,policy.Isbn+policy.Suffix);
        using var images=Dir(overlay,"figures");
        if(!FigureFile.IsMatch(row.File)||!IsHash(row.Sha))throw Bad("无效的教材插图定位。");
        return CheckPng(images,row.File[8..],row.Sha,full:true);
    }

    internal sealed record Page(string Isbn,string Book,int Number,string Text,string Caption);
    public Page OriginalPage(Figure row)=>OriginalPage(row,validPolicies.Single(p=>p.Isbn==row.Isbn));
    internal Page OriginalPage(Figure row,Policy policy)
    {
        if(policy.Isbn!=row.Isbn||policy.Name!=row.Book||string.IsNullOrEmpty(row.Caption))
            throw Bad("插图与教材版次不符。");
        using var parent=Root();
        using var overlay=Dir(parent,policy.Isbn+policy.Suffix);
        var raw=ReadLocalRegularFile(overlay,"manifest.json",1_000_000);
        if(!policy.AcceptsManifest(Hash(raw)))throw Bad("教材插图清单已变化。");
        var m=JsonSerializer.Deserialize<Manifest>(raw,Json);
        if(m is null||m.EditionID!=row.Isbn||m.TextSHA256!=policy.TextSha||
           m.Figures.Count(x=>x.Page==row.Page&&x.Caption==row.Caption&&x.File==row.File&&x.Sha256==row.Sha)!=1)
            throw Bad("教材插图原始关联已变化。");
        byte[] original=policy.MissingAllowed?ReadLocalRegularFile(parent,policy.Isbn+"-clean-reading-final.txt",10_000_000):
            ReadLocalRegularFile(overlay,FileName(m.TextFile!),10_000_000);
        if(Hash(original)!=policy.TextSha)throw Bad("本版教材原文已变化，未跳转。");
        if(!ReadPages(original,policy.LastPage).TryGetValue(row.Page,out var page))
            throw Bad("本版教材没有对应的印刷页，未跳转。");
        using(var dir=Dir(overlay,"figures"))_ = CheckPng(dir,row.File[8..],row.Sha,full:false);
        return new(row.Isbn,row.Book,row.Page,page,row.Caption);
    }

    public Page VerifiedBookPage(string isbn,int page)
    {
        var book=VerifiedBook(isbn);
        if(!book.Pages.TryGetValue(page,out var text)||text.Length==0)
            throw Bad("找不到匹配的本机教材页或知识点。");
        return new(isbn,book.Title,page,text,"");
    }

    public MedCore.Core.Data.Textbook VerifiedBook(string isbn)
    {
        var policy=validPolicies.SingleOrDefault(p=>p.Isbn==isbn);
        if(policy is null)throw Bad("找不到匹配的本机教材版本。");
        using var parent=Root();
        byte[] original;
        if(policy.MissingAllowed)
            original=ReadLocalRegularFile(parent,isbn+"-clean-reading-final.txt",10_000_000);
        else
        {
            using var overlay=Dir(parent,isbn+policy.Suffix);
            var manifest=ReadLocalRegularFile(overlay,"manifest.json",1_000_000);
            if(!policy.AcceptsManifest(Hash(manifest)))throw Bad("教材插图清单已变化。");
            var m=JsonSerializer.Deserialize<Manifest>(manifest,Json);
            if(m is null||m.EditionID!=isbn||m.TextSHA256!=policy.TextSha||m.TextFile is null)
                throw Bad("教材版本或资源清单不符。");
            original=ReadLocalRegularFile(overlay,FileName(m.TextFile),10_000_000);
        }
        if(Hash(original)!=policy.TextSha)throw Bad("本版教材原文已变化，未跳转。");
        var pages=ReadPages(original,policy.LastPage);
        return new MedCore.Core.Data.Textbook{
            Title=policy.Name,EditionID=isbn,Pages=pages,
            Chapters=HeadingIndex(pages).Select(h=>new MedCore.Core.Data.ChapterRef(h.Title,h.Page)).ToArray()
        };
    }

    static Dictionary<int,string> ReadPages(byte[] buf,int limit)
    {
        var text=new UTF8Encoding(false,true).GetString(buf).Replace("\r\n","\n").Replace('\r','\n');
        var pages=new Dictionary<int,string>();
        var current=0;var lines=new List<string>();
        void Finish(){if(current>0)pages.Add(current,string.Join('\n',lines).Trim());}
        foreach(var raw in text.Split('\n'))
        {
            var match=PageMark.Match(raw.Trim());
            if(match.Success)
            {
                if(!int.TryParse(match.Groups[1].Value,out var p)||p!=current+1||p>limit)throw Bad("教材页码不完整或顺序不符。");
                Finish();lines.Clear();current=p;
            }
            else if(current>0)lines.Add(raw);
        }
        Finish();
        if(pages.Count!=limit||!pages.Values.Any(x=>x.Length>0))throw Bad("教材页码或正文不完整。");
        return pages;
    }
    sealed record Heading(int Page,int Line,string Title,int Number);
    static List<Heading> HeadingIndex(Dictionary<int,string> pages)
    {
        var outp=new List<Heading>();
        foreach(var (p,content) in pages.OrderBy(x=>x.Key))
        {
            var lines=content.Split('\n');
            for(var line=0;line<lines.Length;line++)
            {
                var v=lines[line].Trim();
                if(v=="绪论"&&outp.Count==0){outp.Add(new(p,line,v,0));continue;}
                int k=Array.FindIndex(Chapters,x=>v.StartsWith("第"+x+"章 ",StringComparison.Ordinal)||
                                                  v.StartsWith("第"+x+"章　",StringComparison.Ordinal))+1;
                if(k>0&&k==(outp.LastOrDefault()?.Number??0)+1)
                    outp.Add(new(p,line,string.Join(" ",v.Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries)),k));
            }
        }
        return outp;
    }
    static string Chapter(List<Heading> index,Dictionary<int,string> pages,int p,string caption)
    {
        var earlier=index.LastOrDefault(x=>x.Page<p);
        var here=index.Where(x=>x.Page==p).ToArray();
        if(here.Length==0)return earlier?.Title??"未定位章节";
        var possible=earlier is null?here:new[]{earlier}.Concat(here).ToArray();
        var m=FigureMark.Match(caption.Trim());
        if(m.Success&&int.TryParse(m.Groups[1].Value,out var v)&&possible.FirstOrDefault(x=>x.Number==v) is { } match)return match.Title;
        var line=Array.FindIndex(pages[p].Split('\n'),x=>x.Trim().StartsWith(caption,StringComparison.Ordinal));
        if(line>=0)return possible.LastOrDefault(x=>x.Page<p||x.Line<=line)?.Title??"未定位章节";
        return possible.Length==1?possible[0].Title:"未定位章节";
    }
}
