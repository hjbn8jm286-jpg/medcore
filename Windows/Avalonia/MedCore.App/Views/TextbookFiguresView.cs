using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform.Storage;

namespace MedCore.App.Views;

/// <summary>Reviewed textbook figures, isolated from private images and user edits.</summary>
internal sealed class TextbookFiguresView : UserControl
{
    readonly Window owner;
    readonly ComboBox books = new() { MinWidth = 260 };
    readonly TextBox search = new() { Watermark = "搜索教材插图、章节或页码" };
    readonly ListBox list = new();
    readonly Image picture = new() { Stretch = Stretch.Uniform };
    readonly TextBlock caption = new() { TextWrapping = TextWrapping.Wrap, FontSize = 17 };
    readonly TextBlock status = new() { TextWrapping = TextWrapping.Wrap };
    readonly Slider zoom = new() { Minimum = 1, Maximum = 4, Value = 1, Width = 160 };
    readonly ScrollViewer preview = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly Button original = new() { Content = "打开教材原文", IsEnabled = false };
    readonly List<(TextbookFigureCatalog Catalog, TextbookFigureCatalog.Result Book)> loaded = new();
    TextbookFigureCatalog.Figure[] shown = [];
    Bitmap? bitmap;
    int generation;
    public TextbookFiguresView(Window owner)
    {
        this.owner = owner;
        var browse = new Button { Content = "选择本机教材插图目录" };
        browse.Click += async (_, _) => {
            var folders = await owner.StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions { Title = "选择本机教材插图目录", AllowMultiple = false });
            if (folders.Count == 1 && folders[0].TryGetLocalPath() is string root) await Load(root);
        };
        var header = new StackPanel { Spacing = 7, Children = {
            new WrapPanel { Children = { books, browse } }, search,
            new WrapPanel { Children = { new TextBlock { Text = "缩放", VerticalAlignment = VerticalAlignment.Center }, zoom, original } }
        }};
        var detail = new Grid { RowDefinitions = new("Auto,*"), Margin = new Thickness(12,0,0,0) };
        detail.Children.Add(caption);preview.Content = picture;Grid.SetRow(preview,1);detail.Children.Add(preview);
        var columns = new Grid { ColumnDefinitions = new("240,*"), Margin = new Thickness(0,10,0,10) };
        columns.Children.Add(list);Grid.SetColumn(detail,1);columns.Children.Add(detail);
        var shell = new Grid { RowDefinitions = new("Auto,*,Auto"), Margin = new Thickness(12) };
        shell.Children.Add(header);Grid.SetRow(columns,1);shell.Children.Add(columns);Grid.SetRow(status,2);shell.Children.Add(status);Content = shell;
        books.SelectionChanged += (_,_) => Filter();search.TextChanged += (_,_) => Filter();list.SelectionChanged += (_,_) => Show();
        zoom.PropertyChanged += (_,e) => { if(e.Property == RangeBase.ValueProperty) Resize(); };
        preview.SizeChanged += (_,_) => Resize();
        original.Click += async (_,_) => {
            if ((uint)books.SelectedIndex >= loaded.Count || (uint)list.SelectedIndex >= shown.Length) return;
            try {
                var page = loaded[books.SelectedIndex].Catalog.OriginalPage(shown[list.SelectedIndex]);
                await new Window { Title = $"{page.Book} · 第 {page.Number} 页", Width = 750, Height = 650,
                    Content = new ScrollViewer { Content = new TextBlock { Text = page.Text, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(20), FontSize = 17 } }
                }.ShowDialog(owner);
            } catch { status.Text = "教材原文缺失或未通过校验。"; }
        };
        AttachedToVisualTree += async (_,_) => await Load(null);
        DetachedFromVisualTree += (_,_) => { generation++;ClearImage(); };
    }
    async Task Load(string? selectedRoot)
    {
        var request = ++generation;ClearImage();loaded.Clear();books.ItemsSource = null;list.ItemsSource = null;
        status.Text = "正在核对教材插图…";
        var local = Path.Combine(App.Store.DataDirectory, "MedCoreTextbookOriginals");
        var bundled = Path.Combine(AppContext.BaseDirectory,"Assets","OfficialBank","TextbookOriginals");
        var result = await Task.Run(() => {
            var found = new List<(TextbookFigureCatalog,TextbookFigureCatalog.Result)>();var notes = new List<string>();
            foreach (var policy in TextbookFigureCatalog.Policies) {
                // A present but invalid user resource is reported, never silently substituted.
                try {
                    var root = TextbookFigureCatalog.SelectRoot(local,bundled,policy,selectedRoot);
                    var catalog = new TextbookFigureCatalog(root);var book = catalog.Load(policy);found.Add((catalog,book));
                    if(book.Missing.Length > 0)notes.Add($"《{policy.Name}》已登记但本机缺少 {book.Missing.Length} 幅插图。");
                } catch { notes.Add($"《{policy.Name}》插图或对应原文缺失，或未通过校验。"); }
            }
            return (found,notes);
        });
        if(request != generation)return;
        loaded.AddRange(result.found);books.ItemsSource = loaded.Select(x => $"{x.Book.Book.Name} · 第六版 · {x.Book.Items.Length} 幅").ToArray();
        books.SelectedIndex = loaded.Count > 0 ? 0 : -1;status.Text = string.Join('\n',result.notes);
    }
    void Filter()
    {
        var query = search.Text?.Trim() ?? "";
        shown = (uint)books.SelectedIndex < loaded.Count ? loaded[books.SelectedIndex].Book.Items.Where(x => query.Length == 0 || $"{x.Caption} {x.Chapter} 第{x.Page}页".Contains(query,StringComparison.OrdinalIgnoreCase)).ToArray() : [];
        list.ItemsSource = shown.Select(x => $"{x.Caption}\n{x.Chapter} · 第 {x.Page} 页").ToArray();list.SelectedIndex = shown.Length > 0 ? 0 : -1;Show();
    }
    void ClearImage() { picture.Source = null;bitmap?.Dispose();bitmap = null;original.IsEnabled = false; }
    void Show()
    {
        ClearImage();caption.Text = "";
        if((uint)list.SelectedIndex >= shown.Length || (uint)books.SelectedIndex >= loaded.Count)return;
        var row = shown[list.SelectedIndex];caption.Text = $"{row.Caption}\n{row.Book} · {row.Chapter} · 第 {row.Page} 页";
        try { using var bytes = new MemoryStream(loaded[books.SelectedIndex].Catalog.Image(row),false);bitmap = new Bitmap(bytes);picture.Source = bitmap;zoom.Value = 1;Resize();original.IsEnabled = true; }
        catch { status.Text = "图片资源缺失或校验未通过。"; }
    }
    void Resize() { if(bitmap is null || preview.Bounds.Width < 20)return;picture.Width = Math.Max(1,preview.Bounds.Width-20)*zoom.Value;picture.Height = picture.Width*bitmap.Size.Height/bitmap.Size.Width; }
}
