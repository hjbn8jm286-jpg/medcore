using System.Diagnostics;
using System.Reflection;

// MedCore 安装程序：把应用复制到 %LOCALAPPDATA%，创建桌面与开始菜单快捷方式，然后启动。
// 不写注册表、不需要管理员权限、不联网。

internal static class Program
{
    private const string AppName = "MedCore";

    [STAThread]
    private static int Main()
    {
        try
        {
            var here = AppContext.BaseDirectory.TrimEnd('\\');
            var source = Path.Combine(here, "MedCore");
            if (!Directory.Exists(source))
            {
                Fail("安装包不完整：缺少 MedCore 文件夹。请重新下载完整压缩包后解压再运行。");
                return 1;
            }

            var target = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), AppName, "App");
            var exe = Path.Combine(target, "MedCore.exe");

            // 1. 复制文件
            if (Directory.Exists(target)) Directory.Delete(target, true);
            CopyDirectory(source, target);
            if (!File.Exists(exe)) { Fail("安装失败：未找到 MedCore.exe。"); return 1; }

            // 2. 桌面与开始菜单快捷方式
            var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            CreateShortcut(Path.Combine(desktop, AppName + ".lnk"), exe, target);
            var programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
            CreateShortcut(Path.Combine(programs, AppName + ".lnk"), exe, target);

            // 3. 启动
            Process.Start(new ProcessStartInfo(exe) { WorkingDirectory = target, UseShellExecute = true });

            MessageBox(0,
                "MedCore 已安装完成。\n\n" +
                "· 桌面和开始菜单已创建快捷方式\n" +
                $"· 安装位置：{target}\n\n" +
                "如需卸载：删除桌面快捷方式，并删除上述文件夹即可。",
                "MedCore 安装完成", 0x40);
            return 0;
        }
        catch (Exception ex)
        {
            Fail("安装失败：" + ex.Message);
            return 1;
        }
    }

    private static void CopyDirectory(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (var dir in Directory.GetDirectories(from, "*", SearchOption.AllDirectories))
            Directory.CreateDirectory(dir.Replace(from, to));
        foreach (var file in Directory.GetFiles(from, "*", SearchOption.AllDirectories))
            File.Copy(file, file.Replace(from, to), true);
    }

    /// <summary>用 WScript.Shell 创建 .lnk，图标取目标 exe 自带的嵌入图标。</summary>
    private static void CreateShortcut(string linkPath, string targetExe, string workingDir)
    {
        var type = Type.GetTypeFromProgID("WScript.Shell");
        if (type is null) return;
        dynamic shell = Activator.CreateInstance(type)!;
        dynamic link = shell.CreateShortcut(linkPath);
        link.TargetPath = targetExe;
        link.WorkingDirectory = workingDir;
        link.IconLocation = targetExe + ",0";
        link.Description = "MedCore 医学题库与教材学习";
        link.Save();
    }

    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    private static extern int MessageBox(IntPtr hWnd, string text, string caption, uint type);

    private static void Fail(string message) => MessageBox(0, message, "MedCore 安装", 0x10);
}
