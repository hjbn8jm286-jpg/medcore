using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Markup.Xaml;
using MedCore.App.Data;
using MedCore.Core.Data;

namespace MedCore.App.Views;

public partial class CatalogHomeView : UserControl
{
    private SubjectResourcePlan? _course;
    private IReadOnlyList<ApprovedEdition> _editions = Array.Empty<ApprovedEdition>();

    public CatalogHomeView()
    {
        InitializeComponent();
        Groups.Children.Add(new TextBlock { Text = "全部教材", FontSize = 18, FontWeight = Avalonia.Media.FontWeight.SemiBold });
        foreach (var category in SubjectResourcePlan.Categories)
        {
            var courses = new StackPanel { Spacing = 3 };
            foreach (var course in category.Courses)
            {
                var button = new Button { Content = course.DisplayTitle, HorizontalAlignment = HorizontalAlignment.Stretch };
                button.Click += (_, _) => SelectCourse(course);
                courses.Children.Add(button);
            }
            Groups.Children.Add(new Expander { Header = category.Title, Content = courses, HorizontalAlignment = HorizontalAlignment.Stretch });
        }
    }

    private void SelectCourse(SubjectResourcePlan course)
    {
        _course = course;
        Heading.Text = course.DisplayTitle;
        _editions = ApprovedTextbookCatalog.EditionsFor(course.Title);
        Edition.ItemsSource = _editions.Select(e => string.Join(" · ", new[] {e.EditionLabel, e.Authors, e.Isbn}.Where(t => t.Length > 0))).ToArray();
        Edition.IsVisible = _editions.Count > 0;
        Edition.SelectedIndex = _editions.Count > 0 ? 0 : -1;
        RenderChapters();
    }

    private void OnEditionChanged(object? sender, SelectionChangedEventArgs e) => RenderChapters();

    private void RenderChapters()
    {
        Chapters.Children.Clear();
        if (_course is null || Edition.SelectedIndex < 0 || Edition.SelectedIndex >= _editions.Count)
        {
            Status.Text = "暂无已核对版本。";
            return;
        }
        var edition = _editions[Edition.SelectedIndex];
        var chapters = ApprovedTextbookCatalog.ChaptersFor(edition);
        Status.Text = chapters.Count == 0 ? "章节目录待接入" : "";
        foreach (var chapter in chapters)
        {
            var parts = new StackPanel { Spacing = 6 };
            foreach (var section in chapter.Sections)
                parts.Children.Add(new TextBlock { Text = section, TextWrapping = Avalonia.Media.TextWrapping.Wrap });
            var rows = App.Bank.Where(q => q.CatalogEditionID == edition.EditionId && q.Chapter == chapter.Title).ToArray();
            var practice = new Button { Content = $"章节练习（{rows.Length}）", IsEnabled = rows.Length > 0 };
            practice.Click += (_, _) =>
            {
                if (TopLevel.GetTopLevel(this) is Window owner)
                    new ChapterPracticeWindow(edition.Subject, chapter.Title, rows).Show(owner);
            };
            parts.Children.Add(practice);
            Chapters.Children.Add(new Expander { Header = chapter.Title, Content = parts, HorizontalAlignment = HorizontalAlignment.Stretch });
        }
    }
}
