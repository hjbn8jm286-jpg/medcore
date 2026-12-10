using System.Threading.Tasks;
using Windows.Devices.Enumeration;
using Windows.Media.Capture;

namespace MedCore.App.Data;

public static class SystemPermissions
{
	public static async Task<string> RequestAndSummarizeAsync()
	{
		string camera = await ProbeCameraAsync();
		string mic = await ProbeMicrophoneAsync();
		string speech = (QuestionOcr.CanRecognize ? "✓" : "×");
		return $"相机 {camera}    麦克风 {mic}    语音识别 {speech}";
	}

	private static async Task<string> ProbeCameraAsync()
	{
		_ = 1;
		try
		{
			if ((await DeviceInformation.FindAllAsync(DeviceClass.VideoCapture)).Count == 0)
			{
				return "×";
			}
			try
			{
				using MediaCapture capture = new MediaCapture();
				await capture.InitializeAsync(new MediaCaptureInitializationSettings
				{
					StreamingCaptureMode = StreamingCaptureMode.Video,
					MediaCategory = MediaCategory.Other
				});
				return "✓";
			}
			catch
			{
				return "×";
			}
		}
		catch
		{
			return "×";
		}
	}

	private static async Task<string> ProbeMicrophoneAsync()
	{
		_ = 1;
		try
		{
			if ((await DeviceInformation.FindAllAsync(DeviceClass.AudioCapture)).Count == 0)
			{
				return "×";
			}
			try
			{
				using MediaCapture capture = new MediaCapture();
				await capture.InitializeAsync(new MediaCaptureInitializationSettings
				{
					StreamingCaptureMode = StreamingCaptureMode.Audio,
					MediaCategory = MediaCategory.Speech
				});
				return "✓";
			}
			catch
			{
				return "×";
			}
		}
		catch
		{
			return "×";
		}
	}
}
