using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;

namespace MedCore.App.Views;

public sealed class OcrReviewWindow : Window
{
	private readonly TextBox _editor;

	public OcrReviewWindow(string extracted)
	{
		Title = "校对识别文字";
		Width = 520.0;
		Height = 380.0;
		WindowStartupLocation = WindowStartupLocation.CenterOwner;
		_editor = new TextBox
		{
			Text = extracted,
			AcceptsReturn = true,
			TextWrapping = TextWrapping.Wrap,
			MinHeight = 220.0
		};
		DockPanel root = new DockPanel
		{
			Margin = new Thickness(16.0),
			LastChildFill = true
		};
		StackPanel head = new StackPanel
		{
			Spacing = 6.0,
			Margin = new Thickness(0.0, 0.0, 0.0, 10.0)
		};
		head.Children.Add(new TextBlock
		{
			Text = "校对识别文字",
			FontSize = 16.0,
			FontWeight = FontWeight.DemiBold
		});
		head.Children.Add(new TextBlock
		{
			Text = "首行作为标题，单独一行 --- 可分隔多条知识点。",
			FontSize = 12.0,
			Foreground = Brushes.Gray,
			TextWrapping = TextWrapping.Wrap
		});
		DockPanel.SetDock(head, Dock.Top);
		root.Children.Add(head);
		StackPanel bar = new StackPanel
		{
			Orientation = Orientation.Horizontal,
			Spacing = 10.0,
			HorizontalAlignment = HorizontalAlignment.Right,
			Margin = new Thickness(0.0, 12.0, 0.0, 0.0)
		};
		Button cancel = new Button
		{
			Content = "取消",
			IsCancel = true
		};
		Button preview = new Button
		{
			Content = "预览",
			IsDefault = true
		};
		cancel.Click += (object? _, RoutedEventArgs _) =>
		{
			Close(null);
		};
		preview.Click += (object? _, RoutedEventArgs _) =>
		{
			string text = _editor.Text?.Trim() ?? "";
			Close((text.Length == 0) ? null : text);
		};
		bar.Children.Add(cancel);
		bar.Children.Add(preview);
		DockPanel.SetDock(bar, Dock.Bottom);
		root.Children.Add(bar);
		root.Children.Add(_editor);
		Content = root;
	}
}
