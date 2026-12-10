using Avalonia.Controls;
using Avalonia.Markup.Xaml;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class TextbookOriginalWindow : Window
{
    public TextbookOriginalWindow() => AvaloniaXamlLoader.Load(this);

    public TextbookOriginalWindow(Textbook book, int initialPage) : this()
    {
        Title = book.Title;
        var pages = this.FindControl<ComboBox>("Pages")!;
        pages.ItemsSource = book.Pages.Keys.OrderBy(page => page).ToArray();
        var translation = this.FindControl<Button>("Translation")!;
        ReviewedTextbookPages.Page? review = null;
        translation.Click += async (_, _) =>
        {
            if (review is null) return;
            var sheet = new Window { Title = "已核译文 · 节选", Width = 620, Height = 580, WindowStartupLocation = WindowStartupLocation.CenterOwner };
            var close = new Button { Content = "返回原文" };
            close.Click += (_, _) => sheet.Close();
            var body = new StackPanel { Spacing = 12, Margin = new Avalonia.Thickness(18) };
            void Paragraph(string text) => body.Children.Add(new SelectableTextBlock { Text = text, TextWrapping = Avalonia.Media.TextWrapping.Wrap });
            body.Children.Add(close);
            Paragraph($"ISBN {review.EditionID} · 第 {review.PageNumber} 页 · {review.Language}");
            Paragraph(review.PrintedNumberVisible ? "本页原照页码可见" : "本页页码据对页或连续顺序推定");
            string? previousSection = null;
            foreach (var segment in review.Segments)
            {
                if (!string.IsNullOrEmpty(segment.Section) && segment.Section != previousSection) Paragraph(segment.Section);
                Paragraph(segment.Text);
                previousSection = segment.Section;
            }
            foreach (var figure in review.Figures)
            {
                Paragraph(figure.Caption);
                foreach (var label in figure.Labels) Paragraph(label);
            }
            if (review.ReviewQuestions is { } questions)
            {
                Paragraph(questions.Title);
                foreach (var question in questions.Items) Paragraph(question.Text);
            }
            if (!string.IsNullOrWhiteSpace(review.Note)) Paragraph("独立编校说明（非原文）\n" + review.Note);
            sheet.Content = new ScrollViewer { Content = body };
            await sheet.ShowDialog(this);
        };
        pages.SelectionChanged += (_, _) =>
        {
            if (pages.SelectedItem is not int page) return;
            review = ReviewedTextbookPages.Find(book.EditionID, book.FileDigest, page, App.Settings.Current.UiLanguage);
            translation.IsVisible = review != null;
            this.FindControl<SelectableTextBlock>("PageText")!.Text = book.PageText(page);
            this.FindControl<ScrollViewer>("Scroller")!.ScrollToHome();
        };
        pages.SelectedItem = book.Pages.ContainsKey(initialPage) ? initialPage : book.MinPage;
    }
}
