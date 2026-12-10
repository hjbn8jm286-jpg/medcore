using System;
using System.IO;
using Microsoft.Win32;

namespace MedCore.App.Data;

public static class ProtocolRegistration
{
	public static void EnsureMedCoreScheme(string? executablePath = null)
	{
		if (!OperatingSystem.IsWindows())
		{
			return;
		}
		string exe = executablePath ?? Environment.ProcessPath;
		if (string.IsNullOrWhiteSpace(exe) || !File.Exists(exe))
		{
			return;
		}
		try
		{
			using RegistryKey key = Registry.CurrentUser.CreateSubKey("Software\\Classes\\medcore");
			if (key == null)
			{
				return;
			}
			key.SetValue("", "URL:MedCore");
			key.SetValue("URL Protocol", "");
			using RegistryKey command = key.CreateSubKey("shell\\open\\command");
			command?.SetValue("", "\"" + exe + "\" \"%1\"");
		}
		catch
		{
		}
	}
}
