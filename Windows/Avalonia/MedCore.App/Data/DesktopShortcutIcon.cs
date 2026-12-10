using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using SkiaSharp;

namespace MedCore.App.Data;

[SupportedOSPlatform("windows")]
public static class DesktopShortcutIcon
{
	public enum Result
	{
		Updated,
		MissingShortcut,
		MissingTheme,
		Failed
	}

	[ComImport]
	[Guid("00021401-0000-0000-C000-000000000046")]
	private class ShellLinkCoClass
	{
	}

	[ComImport]
	[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
	[Guid("000214F9-0000-0000-C000-000000000046")]
	private interface IShellLinkW
	{
		void GetPath([Out][MarshalAs(UnmanagedType.LPWStr)] char[] pszFile, int cchMaxPath, nint pfd, int fFlags);

		void GetIDList(out nint ppidl);

		void SetIDList(nint pidl);

		void GetDescription([Out][MarshalAs(UnmanagedType.LPWStr)] char[] pszName, int cchMaxName);

		void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);

		void GetWorkingDirectory([Out][MarshalAs(UnmanagedType.LPWStr)] char[] pszDir, int cchMaxPath);

		void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);

		void GetArguments([Out][MarshalAs(UnmanagedType.LPWStr)] char[] pszArgs, int cchMaxPath);

		void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);

		void GetHotkey(out short pwHotkey);

		void SetHotkey(short wHotkey);

		void GetShowCmd(out int piShowCmd);

		void SetShowCmd(int iShowCmd);

		void GetIconLocation([Out][MarshalAs(UnmanagedType.LPWStr)] char[] pszIconPath, int cchIconPath, out int piIcon);

		void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);

		void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, int dwReserved);

		void Resolve(nint hwnd, int fFlags);

		void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
	}

	[ComImport]
	[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
	[Guid("0000010b-0000-0000-C000-000000000046")]
	private interface IPersistFile
	{
		void GetClassID(out Guid pClassID);

		[PreserveSig]
		int IsDirty();

		void Load([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, uint dwMode);

		void Save([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, bool fRemember);

		void SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string pszFileName);

		void GetCurFile([MarshalAs(UnmanagedType.LPWStr)] out string ppszFileName);
	}

	public static Result TryApply(string theme, out string detailKey)
	{
		theme = IconThemes.Normalize(theme);
		string pngPath = IconThemes.FilePath(theme);
		if (pngPath == null)
		{
			detailKey = "桌面：未能完成更新或验证。可能未授权、位置失效或同名文件不是本应用快捷方式。没有覆盖其他文件。";
			return Result.MissingTheme;
		}
		string linkPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "MedCore.lnk");
		if (!File.Exists(linkPath))
		{
			detailKey = "桌面：未能完成更新或验证。可能未授权、位置失效或同名文件不是本应用快捷方式。没有覆盖其他文件。";
			return Result.MissingShortcut;
		}
		try
		{
			string text = Path.Combine(App.Store.DataDirectory, "icon-themes");
			Directory.CreateDirectory(text);
			string icoPath = Path.Combine(text, theme + ".ico");
			WriteIcoFromPng(pngPath, icoPath);
			SetShortcutIcon(linkPath, icoPath);
			detailKey = "桌面：图标数据已写入，自定义标记已检查。Finder 画面可能有缓存，尚未确认显示已更新。";
			return Result.Updated;
		}
		catch
		{
			detailKey = "桌面：更新或验证失败，未覆盖其他文件。请确认选的是桌面且同名项是本应用快捷方式。";
			return Result.Failed;
		}
	}

	private static void WriteIcoFromPng(string pngPath, string icoPath)
	{
		using SKBitmap bitmap = SKBitmap.Decode(pngPath) ?? throw new InvalidDataException("theme png");
		int size = Math.Min(256, Math.Max(bitmap.Width, bitmap.Height));
		using SKBitmap scaled = bitmap.Resize(new SKImageInfo(size, size), new SKSamplingOptions(SKFilterMode.Linear, SKMipmapMode.Linear)) ?? bitmap;
		using SKImage image = SKImage.FromBitmap(scaled);
		using SKData data = image.Encode(SKEncodedImageFormat.Png, 95);
		byte[] png = data.ToArray();
		using FileStream fs = File.Create(icoPath);
		using BinaryWriter bw = new BinaryWriter(fs);
		bw.Write((ushort)0);
		bw.Write((ushort)1);
		bw.Write((ushort)1);
		bw.Write((byte)((size < 256) ? ((uint)size) : 0u));
		bw.Write((byte)((size < 256) ? ((uint)size) : 0u));
		bw.Write((byte)0);
		bw.Write((byte)0);
		bw.Write((ushort)1);
		bw.Write((ushort)32);
		bw.Write(png.Length);
		bw.Write(22);
		bw.Write(png);
	}

	private static void SetShortcutIcon(string linkPath, string iconPath)
	{
		IShellLinkW shellLinkW = (IShellLinkW)new ShellLinkCoClass();
		IPersistFile file = (IPersistFile)shellLinkW;
		file.Load(linkPath, 0u);
		shellLinkW.SetIconLocation(iconPath, 0);
		file.Save(linkPath, fRemember: true);
		Marshal.FinalReleaseComObject(file);
		Marshal.FinalReleaseComObject(shellLinkW);
		try
		{
			SHChangeNotify(134217728u, 0u, IntPtr.Zero, IntPtr.Zero);
		}
		catch
		{
		}
	}

	[DllImport("shell32.dll")]
	private static extern void SHChangeNotify(uint wEventId, uint uFlags, nint dwItem1, nint dwItem2);
}
