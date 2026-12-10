using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using MedCore.Core.Data;
using PDFtoImage;
using SkiaSharp;

namespace MedCore.App.Views;

internal sealed class KnowledgeImageWindow : Window
{
	private readonly Image _picture = new Image
	{
		Stretch = Stretch.Uniform,
		HorizontalAlignment = HorizontalAlignment.Left,
		VerticalAlignment = VerticalAlignment.Top
	};

	private readonly ScrollViewer _preview = new ScrollViewer
	{
		HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
		VerticalScrollBarVisibility = ScrollBarVisibility.Auto
	};

	private readonly TextBlock _info = new TextBlock
	{
		TextWrapping = TextWrapping.Wrap,
		Opacity = 0.75
	};

	private readonly TextBlock _status = new TextBlock
	{
		TextWrapping = TextWrapping.Wrap
	};

	private readonly TextBlock _ratio = new TextBlock
	{
		Text = "100%",
		VerticalAlignment = VerticalAlignment.Center
	};

	private readonly Slider _zoom = new Slider
	{
		Minimum = 1.0,
		Maximum = 4.0,
		Value = 1.0,
		Width = 160.0
	};

	private readonly ComboBox _picker = new ComboBox
	{
		HorizontalAlignment = HorizontalAlignment.Stretch
	};

	private readonly bool _english;

	private readonly IReadOnlyList<PublicKnowledgeImageCatalog.Item> _items;

	private Bitmap? _image;

	public KnowledgeImageWindow(string language = "zh-Hans")
	{
		_english = language == "en";
		Title = (_english ? "Image resources" : "图片资源");
		Width = 800.0;
		Height = 690.0;
		MinWidth = 370.0;
		MinHeight = 340.0;
		WindowStartupLocation = WindowStartupLocation.CenterOwner;
		DockPanel shell = new DockPanel
		{
			Margin = new Thickness(19.0),
			LastChildFill = true
		};
		StackPanel top = new StackPanel
		{
			Spacing = 8.0,
			Margin = new Thickness(0.0, 0.0, 0.0, 12.0)
		};
		top.Children.Add(new TextBlock
		{
			Text = (_english ? "Public knowledge · local images" : "公共知识点库 · 本机图片"),
			FontSize = 17.0,
			FontWeight = FontWeight.DemiBold
		});
		if (language == "zh-Hant")
		{
			top.Children.Add(new TextBlock
			{
				Text = "当前显示：简体中文图片",
				Opacity = 0.7
			});
		}
		StackPanel controls = new StackPanel
		{
			Orientation = Orientation.Horizontal,
			Spacing = 9.0
		};
		controls.Children.Add(new TextBlock
		{
			Text = (_english ? "Zoom" : "缩放"),
			VerticalAlignment = VerticalAlignment.Center
		});
		controls.Children.Add(_zoom);
		controls.Children.Add(_ratio);
		Button fit = new Button
		{
			Content = (_english ? "Fit" : "适合窗口")
		};
		fit.Click += (object? _, RoutedEventArgs _) =>
		{
			_zoom.Value = 1.0;
		};
		controls.Children.Add(fit);
		top.Children.Add(_picker);
		top.Children.Add(controls);
		top.Children.Add(_status);
		DockPanel.SetDock(top, Dock.Top);
		shell.Children.Add(top);
		_info.Margin = new Thickness(0.0, 10.0, 0.0, 0.0);
		DockPanel.SetDock(_info, Dock.Bottom);
		shell.Children.Add(_info);
		_preview.Content = _picture;
		shell.Children.Add(_preview);
		Content = new TabControl { ItemsSource = new[] {
            new TabItem { Header = "原有图库", Content = shell },
            new TabItem { Header = "教材插图", Content = new TextbookFiguresView(this) }
        }};
		IReadOnlyList<PublicKnowledgeImageCatalog.Item> items;
		try
		{
			items = PublicKnowledgeImageCatalog.Load(language);
		}
		catch
		{
			items = Array.Empty<PublicKnowledgeImageCatalog.Item>();
			_status.Text = FailText();
		}
		_items = items;
		_picker.ItemsSource = _items.Select((PublicKnowledgeImageCatalog.Item x) => x.Title).ToArray();
		_picker.SelectionChanged += (object? _, SelectionChangedEventArgs _) =>
		{
			if (_picker.SelectedIndex >= 0 && _picker.SelectedIndex < _items.Count)
			{
				ShowImage(_items[_picker.SelectedIndex]);
			}
		};
		_zoom.PropertyChanged += (object? _, AvaloniaPropertyChangedEventArgs e) =>
		{
			if (e.Property == RangeBase.ValueProperty)
			{
				Resize();
			}
		};
		_preview.SizeChanged += (object? _, SizeChangedEventArgs _) =>
		{
			Resize();
		};
		Closed += (object? _, EventArgs _) =>
		{
			_picture.Source = null;
			_image?.Dispose();
			_image = null;
		};
		if (_items.Count > 0)
		{
			_picker.SelectedIndex = 0;
			return;
		}
		controls.IsVisible = false;
		_picker.IsVisible = false;
		if (string.IsNullOrEmpty(_status.Text))
		{
			_status.Text = ((PublicKnowledgeImageCatalog.AssetLanguage(language) == null) ? "此界面语言暂无已核对图片，请切换为简体中文或 English。" : (_english ? "No image resources added yet" : "暂无图片资源"));
		}
	}

	private string FailText()
	{
		if (!_english)
		{
			return "图片资源缺失或校验未通过";
		}
		return "Image resource missing or invalid";
	}

	private void Resize()
	{
		_ratio.Text = $"{(int)(_zoom.Value * 100.0)}%";
		if (_image != null && !(_preview.Bounds.Width < 10.0))
		{
			Size extent = _image.Size;
			if (!(extent.Width <= 0.0) && !(extent.Height <= 0.0))
			{
				double fit = Math.Min(_preview.Bounds.Width - 16.0, Math.Max(30.0, _preview.Bounds.Height - 8.0) * extent.Width / extent.Height);
				_picture.Width = Math.Max(1.0, fit) * _zoom.Value;
				_picture.Height = _picture.Width * extent.Height / extent.Width;
			}
		}
	}

	private void ShowImage(PublicKnowledgeImageCatalog.Item entry)
	{
		_picture.Source = null;
		_image?.Dispose();
		_image = null;
		_status.Text = "";
		_info.Text = entry.Attribution;
		try
		{
			byte[] data = PublicKnowledgeImageCatalog.ReadVerifiedBytes(entry);
			if (entry.File.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase))
			{
				_image = RenderPdf(data);
			}
			else
			{
				using MemoryStream stream = new MemoryStream(data, writable: false);
				_image = new Bitmap(stream);
			}
			if (_image.PixelSize.Width > 5200 || _image.PixelSize.Height > 6500)
			{
				throw new InvalidDataException();
			}
			_picture.Source = _image;
			_zoom.Value = 1.0;
			Resize();
		}
		catch
		{
			_picture.Source = null;
			_image?.Dispose();
			_image = null;
			_status.Text = FailText();
		}
	}

	private static Bitmap RenderPdf(byte[] pdf)
	{
		using SKBitmap sk = Conversion.ToImage(pdf, 0);
		using SKImage image = SKImage.FromBitmap(sk);
		using SKData encoded = image.Encode(SKEncodedImageFormat.Png, 92);
		return new Bitmap(new MemoryStream(encoded.ToArray()));
	}
}
