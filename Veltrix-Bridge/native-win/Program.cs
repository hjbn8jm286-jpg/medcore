using System;
using System.IO;
using System.Security.Cryptography;

var args2 = Environment.GetCommandLineArgs();
if (args2.Length < 2) { Console.Error.WriteLine("usage: veltrix-verify-native <file> [--json]"); return 2; }
var path = args2[1];
if (!File.Exists(path)) { Console.Error.WriteLine($"error: file not found: {path}"); return 2; }
try
{
    using var stream = File.OpenRead(path);
    using var sha = SHA256.Create();
    var digest = Convert.ToHexString(sha.ComputeHash(stream)).ToLowerInvariant();
    if (Array.IndexOf(args2, "--json") >= 0)
        Console.WriteLine($"{{\"path\":\"{path}\",\"algorithm\":\"sha256\",\"digest\":\"{digest}\"}}");
    else
        Console.WriteLine($"{digest}  {path}");
    return 0;
}
catch (Exception ex) { Console.Error.WriteLine($"error: {ex.Message}"); return 2; }
