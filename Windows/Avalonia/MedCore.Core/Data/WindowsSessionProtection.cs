using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

namespace MedCore.Core.Data;

internal static class WindowsSessionProtection
{
    private const int NoUi = 1;
    [StructLayout(LayoutKind.Sequential)]
    private struct Blob { public int Length; public IntPtr Data; }

    [DllImport("Crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptProtectData(ref Blob data, string? description, ref Blob entropy,
        IntPtr reserved, IntPtr prompts, int flags, out Blob output);
    [DllImport("Crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptUnprotectData(ref Blob data, IntPtr description, ref Blob entropy,
        IntPtr reserved, IntPtr prompts, int flags, out Blob output);
    [DllImport("Kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr data);

    public static byte[] Transform(byte[] bytes, byte[] entropy, bool protect)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        var b = GCHandle.Alloc(bytes, GCHandleType.Pinned);
        var e = GCHandle.Alloc(entropy, GCHandleType.Pinned);
        Blob output = default;
        try
        {
            Blob input = new() { Length = bytes.Length, Data = b.AddrOfPinnedObject() };
            Blob extra = new() { Length = entropy.Length, Data = e.AddrOfPinnedObject() };
            bool ok = protect ? CryptProtectData(ref input, null, ref extra, IntPtr.Zero, IntPtr.Zero, NoUi, out output)
                : CryptUnprotectData(ref input, IntPtr.Zero, ref extra, IntPtr.Zero, IntPtr.Zero, NoUi, out output);
            if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error());
            if (output.Length <= 0 || output.Length > 65536) throw new CryptographicException("Invalid protected session length.");
            byte[] result = new byte[output.Length];
            Marshal.Copy(output.Data, result, 0, result.Length);
            return result;
        }
        finally
        {
            if (output.Data != IntPtr.Zero)
            {
                if (output.Length is > 0 and <= 65536)
                    for (int i = 0; i < output.Length; i++) Marshal.WriteByte(output.Data, i, 0);
                LocalFree(output.Data);
            }
            b.Free(); e.Free();
        }
    }
}

