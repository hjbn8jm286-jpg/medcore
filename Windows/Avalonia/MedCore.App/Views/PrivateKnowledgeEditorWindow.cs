using System;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using MedCore.Core.Data;
using Microsoft.Data.Sqlite;

namespace MedCore.App.Views;

internal sealed class PrivateKnowledgeEditorWindow : Window
{
	public PrivateKnowledgeEditorWindow(BankStore store, BankStore.KnowledgeEdit? source)
	{
		PrivateKnowledgeEditorWindow privateKnowledgeEditorWindow = this;
		Title = (((object)source == null) ? "新建私人知识点" : "编辑私人知识点");
		Width = 720.0;
		Height = 560.0;
		MinWidth = 390.0;
		MinHeight = 360.0;
		WindowStartupLocation = WindowStartupLocation.CenterOwner;
		TextBox title = new TextBox
		{
			Text = (source?.Title ?? ""),
			Watermark = "标题",
			MaxLength = 2500
		};
		TextBox body = new TextBox
		{
			Text = (source?.Body ?? ""),
			Watermark = "正文",
			AcceptsReturn = true,
			TextWrapping = TextWrapping.Wrap,
			MaxLength = 250000
		};
		TextBlock hint = new TextBlock
		{
			TextWrapping = TextWrapping.Wrap
		};
		Button save = new Button
		{
			Content = "保存",
			IsDefault = true
		};
		Button cancel = new Button
		{
			Content = "取消",
			IsCancel = true
		};
		StackPanel actions = new StackPanel
		{
			Orientation = Orientation.Horizontal,
			Spacing = 10.0,
			HorizontalAlignment = HorizontalAlignment.Right,
			Children = 
			{
				(Control)cancel,
				(Control)save
			}
		};
		StackPanel top = new StackPanel
		{
			Spacing = 7.0,
			Children = 
			{
				(Control)new TextBlock
				{
					Text = Title,
					FontSize = 20.0,
					FontWeight = FontWeight.DemiBold
				},
				(Control)title
			}
		};
		StackPanel bottom = new StackPanel
		{
			Spacing = 8.0,
			Children = 
			{
				(Control)hint,
				(Control)actions
			}
		};
		Grid outer = new Grid
		{
			Margin = new Thickness(22.0),
			RowDefinitions = new RowDefinitions("Auto,*,Auto")
		};
		outer.Children.Add(top);
		Grid.SetRow(body, 1);
		body.Margin = new Thickness(0.0, 13.0);
		outer.Children.Add(body);
		Grid.SetRow(bottom, 2);
		outer.Children.Add(bottom);
		Content = outer;
		cancel.Click += (object? _, RoutedEventArgs _) =>
		{
			privateKnowledgeEditorWindow.Close();
		};
		save.Click += (object? _, RoutedEventArgs _) =>
		{
			if (store != App.Store)
			{
				hint.Text = "学习账户已切换，未保存这份修改。";
				return;
			}
			try
			{
				BankStore.KnowledgeSave knowledgeSave = store.SaveKnowledgeEdit(source, title.Text ?? "", body.Text ?? "");
				switch (knowledgeSave.Outcome)
				{
				case BankStore.KnowledgeSaveOutcome.Saved:
					privateKnowledgeEditorWindow.Close(knowledgeSave.Id);
					break;
				case BankStore.KnowledgeSaveOutcome.Invalid:
					hint.Text = "请填写标题和正文。";
					break;
				default:
					hint.Text = "这条知识点已在别处更新。未覆盖现有内容，请取消后重新打开。";
					break;
				}
			}
			catch (SqliteException)
			{
				hint.Text = "保存失败，正文仍保留在此窗口。";
			}
		};
		Opened += (object? _, EventArgs _) =>
		{
			title.Focus();
		};
	}
}
