using Avalonia;
using Avalonia.Media;
using Avalonia.Layout;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Markup.Xaml;
using Avalonia.Platform.Storage;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class StatsView : UserControl
{
    public StatsView()
    {
        AvaloniaXamlLoader.Load(this);
        ReloadSummary();
    }

    private void ReloadSummary()
    {
        var service = new StatsService(App.Store);
        var overall = service.Overall(App.Bank);
        this.FindControl<TextBlock>("Summary")!.Text =
            $"题库 {overall.QuestionTotal} 题 · 已作答 {overall.Attempted} 次 · " +
            $"正确率 {overall.Accuracy:P1} · 错题 {overall.MistakeCount} · 收藏 {overall.FavoriteCount}";

        var rows = service.ByChapter(App.Bank)
            .Select(s => new Row(
                $"{s.Textbook} · {s.Chapter}",
                $"作答 {s.Attempted} 次，正确 {s.Correct} 次",
                $"{s.Accuracy:P0}"))
            .ToList();
        this.FindControl<ItemsControl>("List")!.ItemsSource = rows;
    }

    public sealed record Row(string Header, string Body, string Right);

    private void OnOpenPrivate(object? sender, RoutedEventArgs e) =>
        (VisualRoot as MainWindow)?.ShowPage("private");

    private void OnOpenContribute(object? sender, RoutedEventArgs e) =>
        (VisualRoot as MainWindow)?.ShowPage("contribute");

    private void OnOpenAi(object? sender, RoutedEventArgs e) =>
        (VisualRoot as MainWindow)?.ShowPage("ai");

    private void OnPaneRecords(object? sender, RoutedEventArgs e) => ShowPane(records: true);

    private void OnPaneSync(object? sender, RoutedEventArgs e) => ShowPane(records: false);

    private void ShowPane(bool records)
    {
        this.FindControl<StackPanel>("RecordsPane")!.IsVisible = records;
        this.FindControl<ScrollViewer>("RecordsScroll")!.IsVisible = records;
        this.FindControl<StackPanel>("SyncPane")!.IsVisible = !records;
        if (records) this.FindControl<ScrollViewer>("SyncScroll")!.IsVisible = false;
        if (!records) RefreshSyncPanel();
    }

    private void OnRefreshSync(object? sender, RoutedEventArgs e) => RefreshSyncPanel();

    public sealed record ConflictRow(string Id, string Title, string TimeLine, string Entity);

	private void RefreshSyncPanel()
	{
		bool signedIn = (object)App.Account.Session != null;
		IReadOnlyList<SyncConflictStore.ConflictItem> conflicts = App.SyncConflicts.Items;
		this.FindControl<TextBlock>("SyncEmptyTitle").IsVisible = !signedIn;
		this.FindControl<TextBlock>("SyncEmptyBody").IsVisible = !signedIn;
		this.FindControl<TextBlock>("SyncListEmpty").IsVisible = signedIn && conflicts.Count == 0;
		this.FindControl<TextBlock>("SyncCapNote").IsVisible = signedIn && conflicts.Count >= 100;
		this.FindControl<ScrollViewer>("SyncScroll").IsVisible = signedIn && conflicts.Count > 0;
		this.FindControl<TextBlock>("SyncStatus").Text = (signedIn ? $"待同步 {App.SyncConflicts.Pending} · 冲突 {App.SyncConflicts.ConflictCount}" : "");
		this.FindControl<TextBlock>("SyncMessage").Text = "";
		this.FindControl<ItemsControl>("ConflictList").ItemsSource = conflicts.Select((SyncConflictStore.ConflictItem c) => new ConflictRow(c.Id, c.Title, "本机：" + FormatTime(c.LocalModifiedAt) + " · 云端：" + FormatTime(c.CloudModifiedAt), c.Entity)).ToList();
	}

	private static string FormatTime(double unix)
	{
		if (unix <= 0.0)
		{
			return "—";
		}
		return DateTimeOffset.FromUnixTimeSeconds((long)unix).ToLocalTime().ToString("yyyy-MM-dd HH:mm");
	}

	private async void OnCompareConflict(object? sender, RoutedEventArgs e)
	{
		if (!(sender is Button button))
		{
			return;
		}
		object tag = button.Tag;
		string id = tag as string;
		if (id == null)
		{
			return;
		}
		SyncConflictStore.ConflictItem item = App.SyncConflicts.Items.FirstOrDefault((SyncConflictStore.ConflictItem x) => x.Id == id);
		if ((object)item == null || !(TopLevel.GetTopLevel(this) is Window top))
		{
			return;
		}
		SyncConflictStore.Resolution? choice = await ShowConflictComparison(top, item);
		if (choice.HasValue)
		{
			if (!App.SyncConflicts.Resolve(item.Id, choice.Value, App.Store))
			{
				this.FindControl<TextBlock>("SyncMessage").Text = "处理未完成：数据可能已更新或同步正在进行，请刷新后重试。本机数据仍保留。";
				RefreshSyncPanel();
			}
			else
			{
				this.FindControl<TextBlock>("SyncMessage").Text = "冲突已处理。本机选择产生的变更将在后续同步时上传。";
				RefreshSyncPanel();
			}
		}
	}

	private static async Task<SyncConflictStore.Resolution?> ShowConflictComparison(Window owner, SyncConflictStore.ConflictItem item)
	{
		SyncConflictStore.Resolution? picked = null;
		StackPanel panel = new StackPanel
		{
			Margin = new Thickness(18.0),
			Spacing = 12.0
		};
		panel.Children.Add(new TextBlock
		{
			Text = "比较冲突版本",
			FontSize = 20.0,
			FontWeight = FontWeight.Bold
		});
		panel.Children.Add(new TextBlock
		{
			Text = ((item.Entity == "privateKnowledge") ? "选择保留的版本。保留两份会将本机内容保存为独立私人知识点，原记录采用云端版本。" : "比较内容后选择保留本机或云端版本。此类记录不支持保留两份。"),
			TextWrapping = TextWrapping.Wrap,
			Foreground = Brushes.Gray
		});
		Grid columns = new Grid
		{
			ColumnDefinitions = new ColumnDefinitions("*,*")
		};
		columns.Children.Add(PreviewBox("本机", item.LocalPreview));
		Border cloud = PreviewBox("云端", item.CloudPreview);
		Grid.SetColumn(cloud, 1);
		columns.Children.Add(cloud);
		panel.Children.Add(new ScrollViewer
		{
			Content = columns,
			Height = 260.0
		});
		StackPanel actions = new StackPanel
		{
			Orientation = Orientation.Horizontal,
			Spacing = 8.0
		};
		Button keepCloud = new Button
		{
			Content = "保留云端"
		};
		Button keepLocal = new Button
		{
			Content = "保留本机"
		};
		Button keepBoth = new Button
		{
			Content = "保留两份",
			IsEnabled = (item.Entity == "privateKnowledge")
		};
		Button cancel = new Button
		{
			Content = "取消"
		};
		actions.Children.Add(keepCloud);
		actions.Children.Add(keepLocal);
		actions.Children.Add(keepBoth);
		actions.Children.Add(cancel);
		panel.Children.Add(actions);
		Window dialog = new Window
		{
			Title = "比较冲突版本",
			Width = 750.0,
			Height = 530.0,
			MinWidth = 360.0,
			MinHeight = 360.0,
			WindowStartupLocation = WindowStartupLocation.CenterOwner,
			Content = panel
		};
		keepCloud.Click += async (object? _, RoutedEventArgs _) =>
		{
			await Confirm(SyncConflictStore.Resolution.Cloud, "确认保留云端版本");
		};
		keepLocal.Click += async (object? _, RoutedEventArgs _) =>
		{
			await Confirm(SyncConflictStore.Resolution.Local, "确认保留本机版本");
		};
		keepBoth.Click += async (object? _, RoutedEventArgs _) =>
		{
			await Confirm(SyncConflictStore.Resolution.Both, "确认保留两份");
		};
		cancel.Click += (object? _, RoutedEventArgs _) =>
		{
			dialog.Close();
		};
		await dialog.ShowDialog(owner);
		return picked;
		async Task Confirm(SyncConflictStore.Resolution resolution, string title)
		{
			Window ask = new Window
			{
				Title = title,
				Width = 420.0,
				Height = 180.0,
				WindowStartupLocation = WindowStartupLocation.CenterOwner
			};
			StackPanel body = new StackPanel
			{
				Margin = new Thickness(20.0),
				Spacing = 12.0
			};
			body.Children.Add(new TextBlock
			{
				Text = title,
				FontWeight = FontWeight.DemiBold
			});
			body.Children.Add(new TextBlock
			{
				Text = "将按所选方式更新私人数据。若内容已变化，会保留冲突并提示刷新。",
				TextWrapping = TextWrapping.Wrap
			});
			StackPanel row = new StackPanel
			{
				Orientation = Orientation.Horizontal,
				Spacing = 10.0,
				HorizontalAlignment = HorizontalAlignment.Right
			};
			Button no = new Button
			{
				Content = "取消"
			};
			Button yes = new Button
			{
				Content = title
			};
			no.Click += (object? _, RoutedEventArgs _) =>
			{
				ask.Close(false);
			};
			yes.Click += (object? _, RoutedEventArgs _) =>
			{
				ask.Close(true);
			};
			row.Children.Add(no);
			row.Children.Add(yes);
			body.Children.Add(row);
			ask.Content = body;
			if (await ask.ShowDialog<bool>(dialog))
			{
				picked = resolution;
				dialog.Close();
			}
		}
	}

	private static Border PreviewBox(string title, string body)
	{
		return new Border
		{
			Margin = new Thickness(0.0, 0.0, 8.0, 0.0),
			Padding = new Thickness(12.0),
			Child = new StackPanel
			{
				Spacing = 6.0,
				Children = 
				{
					(Control)new TextBlock
					{
						Text = title,
						FontWeight = FontWeight.DemiBold
					},
					(Control)new TextBlock
					{
						Text = body,
						TextWrapping = TextWrapping.Wrap
					}
				}
			}
		};
	}

    private async void OnDataMenu(object? sender, RoutedEventArgs e)
    {
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var menu = new Window
        {
            Title = "数据管理",
            Width = 320,
            Height = 160,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Content = BuildDataMenu()
        };
        var choice = await menu.ShowDialog<string?>(top);
        if (choice == "backup") OnBackup(sender, e);
        else if (choice == "restore") OnRestore(sender, e);
    }

    private static Control BuildDataMenu()
    {
        var panel = new StackPanel { Margin = new Avalonia.Thickness(20), Spacing = 12 };
        panel.Children.Add(new TextBlock { Text = "数据管理", FontSize = 16, FontWeight = Avalonia.Media.FontWeight.SemiBold });
        var backup = new Button { Content = "完整私人备份…" };
        var restore = new Button { Content = "从备份恢复…" };
        var cancel = new Button { Content = "取消" };
        panel.Children.Add(backup);
        panel.Children.Add(restore);
        panel.Children.Add(cancel);
        backup.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close("backup");
        restore.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close("restore");
        cancel.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close(null);
        return panel;
    }

    private async void OnBackup(object? sender, RoutedEventArgs e)
    {
        var note = this.FindControl<TextBlock>("BackupNote")!;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var file = await top.StorageProvider.SaveFilePickerAsync(new Avalonia.Platform.Storage.FilePickerSaveOptions
        {
            Title = "完整私人备份…",
            SuggestedFileName = "MedCore私人备份.sqlite",
            DefaultExtension = "sqlite",
            FileTypeChoices = new[]
            {
                new Avalonia.Platform.Storage.FilePickerFileType("SQLite") { Patterns = new[] { "*.sqlite" } }
            }
        });
        if (file is null) return;
        var dest = file.TryGetLocalPath();
        string? snapshot = null;
        try
        {
            if (string.IsNullOrEmpty(dest))
            {
                snapshot = Path.Combine(App.Store.DataDirectory, $".export-{Guid.NewGuid():N}.sqlite");
                App.Store.WriteSnapshot(snapshot);
                await using var stream = await file.OpenWriteAsync();
                if (stream.CanSeek) stream.SetLength(0);
                await using var input = File.OpenRead(snapshot);
                await input.CopyToAsync(stream);
            }
            else
            {
                App.Store.WriteSnapshot(dest, overwrite: true);
            }
            note.Text = "私人备份已保存。";
        }
        catch (Exception ex)
        {
            note.Text = "操作未完成 " + ex.Message;
        }
        finally { if (snapshot != null && File.Exists(snapshot)) File.Delete(snapshot); }
    }

    private async void OnRestore(object? sender, RoutedEventArgs e)
    {
        var note = this.FindControl<TextBlock>("BackupNote")!;
        var top = TopLevel.GetTopLevel(this) as Window;
        if (top is null) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new Avalonia.Platform.Storage.FilePickerOpenOptions
        {
            Title = "从备份恢复…",
            AllowMultiple = false,
            FileTypeFilter = new[]
            {
                new Avalonia.Platform.Storage.FilePickerFileType("SQLite") { Patterns = new[] { "*.sqlite" } }
            }
        });
        var file = files.Count > 0 ? files[0] : null;
        if (file is null) return;

        var confirm = new Window
        {
            Title = "从备份恢复…",
            Width = 520,
            Height = 260,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Content = BuildRestoreConfirm()
        };
        var ok = await confirm.ShowDialog<bool>(top);
        if (!ok) return;

        var src = file.TryGetLocalPath();
        var safetyDir = Path.Combine(App.Store.DataDirectory, "MedCoreSafetyBackups");
        Directory.CreateDirectory(safetyDir);
        var safety = Path.Combine(safetyDir, Guid.NewGuid().ToString("N") + ".sqlite");
        try
        {
            if (string.IsNullOrEmpty(src) || !File.Exists(src))
            {
                note.Text = "操作未完成";
                return;
            }
            note.Text = "恢复前安全备份：" + safety;
            App.ReplacePrivateStoreFromBackup(src, safety);
            note.Text = "恢复完成。安全备份：" + safety;
            ReloadSummary();
        }
        catch (Exception ex)
        {
            note.Text = "操作未完成 " + ex.Message;
        }
    }

    private static Control BuildRestoreConfirm()
    {
        var panel = new StackPanel { Margin = new Avalonia.Thickness(20), Spacing = 16 };
        panel.Children.Add(new TextBlock
        {
            Text = "恢复并替换当前私人数据？",
            FontSize = 16,
            FontWeight = Avalonia.Media.FontWeight.SemiBold,
            TextWrapping = Avalonia.Media.TextWrapping.Wrap
        });
        panel.Children.Add(new TextBlock
        {
            Text = "恢复前会自动创建安全备份。当前私人题目、记录、备注与草稿将被选中的备份替换。新备份同时替换试卷、模板与考试作答；旧备份不含试卷时保留现有试卷。请先关闭考试窗口；公共教材资源保留。",
            TextWrapping = Avalonia.Media.TextWrapping.Wrap
        });
        var buttons = new StackPanel
        {
            Orientation = Avalonia.Layout.Orientation.Horizontal,
            Spacing = 10,
            HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Right
        };
        var cancel = new Button { Content = "取消" };
        var ok = new Button { Content = "恢复" };
        buttons.Children.Add(cancel);
        buttons.Children.Add(ok);
        panel.Children.Add(buttons);
        cancel.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close(false);
        ok.Click += (_, _) => (TopLevel.GetTopLevel(panel) as Window)?.Close(true);
        return panel;
    }
}
