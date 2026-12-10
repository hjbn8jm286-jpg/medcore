using Avalonia;

namespace MedCore.App;

internal static class Program
{
    [STAThread]
    public static void Main(string[] args) =>
        BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);

    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<global::MedCore.App.App>()
            .UsePlatformDetect()
            .WithInterFont()
            .LogToTrace();
}
