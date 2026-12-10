using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MedCore.Core.Data;

// Private device data, intentionally outside the shared note and sync formats.
public sealed class TextbookHighlightStore(string profileDirectory, string edition, int page, string pageText)
{
    public sealed record Mark(int Start, int End);
    private const int MaxMarks = 500;
    private readonly string _path = Path.Combine(profileDirectory, "TextbookHighlights",
        Digest(edition) + "-" + page.ToString(CultureInfo.InvariantCulture) + "-" + Digest(pageText) + ".json");

    public IReadOnlyList<Mark> Read()
    {
        byte[] bytes;
        try
        {
            using var stream = File.OpenRead(_path);
            if(stream.Length>65536) throw new InvalidDataException("Invalid highlight file size.");
            bytes=new byte[(int)stream.Length];
            stream.ReadExactly(bytes);
        }
        catch(FileNotFoundException) { return Array.Empty<Mark>(); }
        catch(DirectoryNotFoundException) { return Array.Empty<Mark>(); }
        var marks = JsonSerializer.Deserialize<Mark[]>(bytes) ?? throw new InvalidDataException("Invalid highlight file.");
        if(marks.Length>MaxMarks || marks.Any(m=>m is null || !Valid(m)) ||
           marks.Zip(marks.Skip(1)).Any(x=>x.First.End>x.Second.Start))
            throw new InvalidDataException("Invalid highlight range.");
        return marks;
    }

    public bool Toggle(Mark mark)
    {
        if(!Valid(mark)) throw new ArgumentOutOfRangeException(nameof(mark));
        var items=Read().ToList();
        bool added=!items.Remove(mark);
        if(added)
        {
            if(items.Count>=MaxMarks || items.Any(m=>m.Start<mark.End && mark.Start<m.End))
                throw new InvalidOperationException("Overlapping highlights or page limit reached.");
            items.Add(mark);
        }
        Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
        var temp=_path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try
        {
            File.WriteAllBytes(temp,JsonSerializer.SerializeToUtf8Bytes(items.OrderBy(m=>m.Start).ToArray()));
            File.Move(temp,_path,overwrite:true);
        }
        finally { if(File.Exists(temp)) File.Delete(temp); }
        return added;
    }

    private bool Valid(Mark m)=>m.Start>=0 && m.End>m.Start && m.End<=pageText.Length &&
        !char.IsLowSurrogate(pageText[m.Start]) && (m.End==pageText.Length || !char.IsLowSurrogate(pageText[m.End])) &&
        !string.IsNullOrWhiteSpace(pageText[m.Start..m.End]);
    private static string Digest(string value)=>Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value)));
}
