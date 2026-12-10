using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public sealed class TopicSummaryWindow : Window
{
	private readonly ComboBox _books;

	private readonly ListBox _list;

	private readonly TextBlock _empty;

	private List<StudyTopics.Row> _rows = new List<StudyTopics.Row>();

	private string _source = "";

	public TopicSummaryWindow(string? initialTextbook = null)
	{
		Title = "考点汇总";
		Width = 550.0;
		Height = 440.0;
		WindowStartupLocation = WindowStartupLocation.CenterOwner;
		CanResize = true;
		List<string> books = StudyTopics.Textbooks(App.Bank).ToList();
		_source = (books.Contains(initialTextbook ?? "") ? initialTextbook : (books.FirstOrDefault() ?? ""));
		_books = new ComboBox
		{
			HorizontalAlignment = HorizontalAlignment.Stretch,
			ItemsSource = books,
			SelectedItem = (string.IsNullOrEmpty(_source) ? null : _source)
		};
		_books.SelectionChanged += (object? _, SelectionChangedEventArgs _) =>
		{
			_source = (_books.SelectedItem as string) ?? "";
			Reload();
		};
		_list = new ListBox
		{
			HorizontalAlignment = HorizontalAlignment.Stretch
		};
		_list.DoubleTapped += (object? _, TappedEventArgs _) =>
		{
			OpenSelected();
		};
		_list.KeyDown += (object? _, KeyEventArgs e) =>
		{
			if (e.Key == Key.Return)
			{
				OpenSelected();
				e.Handled = true;
			}
		};
		_empty = new TextBlock
		{
			Text = "当前题库暂无关联考点",
			Foreground = Brushes.Gray,
			IsVisible = false,
			Margin = new Thickness(0.0, 8.0, 0.0, 0.0)
		};
		Grid titleRow = new Grid
		{
			ColumnDefinitions = new ColumnDefinitions("*,Auto")
		};
		titleRow.Children.Add(new TextBlock
		{
			Text = "考点汇总",
			FontSize = 16.0,
			FontWeight = FontWeight.DemiBold,
			VerticalAlignment = VerticalAlignment.Center
		});
		Button close = new Button
		{
			Content = "关闭"
		};
		Grid.SetColumn(close, 1);
		close.Click += (object? _, RoutedEventArgs _) =>
		{
			Close();
		};
		titleRow.Children.Add(close);
		StackPanel top = new StackPanel
		{
			Spacing = 8.0
		};
		top.Children.Add(titleRow);
		top.Children.Add(new TextBlock
		{
			Text = "题库",
			Foreground = Brushes.Gray,
			FontSize = 12.0
		});
		top.Children.Add(_books);
		DockPanel shell = new DockPanel
		{
			Margin = new Thickness(16.0),
			LastChildFill = true
		};
		DockPanel.SetDock(top, Dock.Top);
		shell.Children.Add(top);
		DockPanel.SetDock(_empty, Dock.Bottom);
		shell.Children.Add(_empty);
		shell.Children.Add(_list);
		Content = shell;
		Reload();
	}

	private void Reload()
	{
		if (string.IsNullOrEmpty(_source))
		{
			_rows = new List<StudyTopics.Row>();
			_list.ItemsSource = null;
			_empty.IsVisible = true;
			return;
		}
		_rows = StudyTopics.ForTextbook(App.Bank, _source).ToList();
		_list.ItemsSource = _rows.Select((StudyTopics.Row r) => string.IsNullOrEmpty(r.Chapter) ? $"{r.Name}    {r.Count} 题" : $"{r.Name}  ·  {r.Chapter}    {r.Count} 题").ToList();
		_empty.IsVisible = _rows.Count == 0;
	}

	private void OpenSelected()
	{
		int i = _list.SelectedIndex;
		if (i >= 0 && i < _rows.Count && !string.IsNullOrEmpty(_source))
		{
			StudyTopics.Row row = _rows[i];
			Window window = new Window();
			window.Title = _source + " · " + row.Name;
			window.Width = 900.0;
			window.Height = 640.0;
			window.WindowStartupLocation = WindowStartupLocation.CenterOwner;
			window.Content = new PracticeView(_source, (row.Chapter.Length == 0) ? null : row.Chapter, row.Name);
			window.Show(this);
		}
	}
}
