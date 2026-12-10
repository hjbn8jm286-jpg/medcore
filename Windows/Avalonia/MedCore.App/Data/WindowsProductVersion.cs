namespace MedCore.App.Data;

public static class WindowsProductVersion
{
	public const string Version = "1.0.0";

	public const int Build = 101;

	public const string FileVersion = "1.0.0.101";

	public const string Informational = "1.0.0+101";

	public const string Channel = "stable";

	public const string DisplayName = "MedCore for Windows";

	public const string AlignedMacBank = "1.0.3";

	public static string ShortLabel => $"{"1.0.0"} · 构建 {101}";

	public static string AboutLabel => "MedCore for Windows " + ShortLabel;
}
