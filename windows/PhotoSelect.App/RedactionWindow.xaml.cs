using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using PhotoSelect.Core;
using Rectangle = System.Windows.Shapes.Rectangle;

namespace PhotoSelect.App;

public partial class RedactionWindow : Window
{
    private readonly PhotoFile photo;
    private readonly string sourceFolder;
    private readonly BitmapSource preview;
    private readonly List<RedactionRegion> regions = [];
    private Point? anchor;
    private Point? cursor;
    private bool saving;

    public RedactionWindow(PhotoFile photo, string sourceFolder, BitmapSource preview)
    {
        this.photo = photo;
        this.sourceFolder = sourceFolder;
        this.preview = preview;
        InitializeComponent();
        Title = $"Скрыть детали · {photo.DisplayName}";
        Preview.Source = preview;
        RenderMasks();
    }

    private Rect ImageBounds()
    {
        var scale = Math.Min(Masks.ActualWidth / preview.Width, Masks.ActualHeight / preview.Height);
        var width = preview.Width * scale;
        var height = preview.Height * scale;
        return new Rect((Masks.ActualWidth - width) / 2, (Masks.ActualHeight - height) / 2, width, height);
    }

    private static Point Normalize(Point point, Rect bounds) => new(
        Math.Clamp((point.X - bounds.X) / bounds.Width, 0, 1),
        Math.Clamp((point.Y - bounds.Y) / bounds.Height, 0, 1));

    private void StartMask(object sender, MouseButtonEventArgs e)
    {
        var bounds = ImageBounds();
        var point = e.GetPosition(Masks);
        if (saving || bounds.Width <= 0 || bounds.Height <= 0 || !bounds.Contains(point) || !Masks.CaptureMouse())
            return;
        anchor = cursor = Normalize(point, bounds);
        e.Handled = true;
    }

    private void MoveMask(object sender, MouseEventArgs e)
    {
        if (anchor is null)
            return;
        var bounds = ImageBounds();
        if (bounds.Width <= 0 || bounds.Height <= 0)
            return;
        cursor = Normalize(e.GetPosition(Masks), bounds);
        RenderMasks();
    }

    private RedactionRegion? PendingMask() =>
        anchor is { } start && cursor is { } end && start.X != end.X && start.Y != end.Y
            ? new RedactionRegion(Math.Min(start.X, end.X), Math.Min(start.Y, end.Y),
                Math.Max(start.X, end.X), Math.Max(start.Y, end.Y))
            : null;

    private void FinishMask(object sender, MouseButtonEventArgs e)
    {
        if (anchor is null)
            return;
        MoveMask(sender, e);
        if (PendingMask() is { } region)
            regions.Add(region);
        Masks.ReleaseMouseCapture();
        e.Handled = true;
    }

    private void CancelMask(object sender, MouseEventArgs e)
    {
        anchor = cursor = null;
        RenderMasks();
    }

    private void ResizeMasks(object sender, SizeChangedEventArgs e) => RenderMasks();

    private void RenderMasks()
    {
        var bounds = ImageBounds();
        Masks.Children.Clear();
        foreach (var region in regions)
            AddMask(bounds, region);
        if (PendingMask() is { } draft)
            AddMask(bounds, draft);
        SaveButton.IsEnabled = UndoButton.IsEnabled = !saving && regions.Count > 0;
    }

    private void AddMask(Rect bounds, RedactionRegion region)
    {
        var mask = new Rectangle
        {
            Fill = Brushes.Black, Stroke = Brushes.DodgerBlue, StrokeThickness = 1, IsHitTestVisible = false,
            Width = bounds.Width * (region.Right - region.Left),
            Height = bounds.Height * (region.Bottom - region.Top)
        };
        Canvas.SetLeft(mask, bounds.X + bounds.Width * region.Left);
        Canvas.SetTop(mask, bounds.Y + bounds.Height * region.Top);
        Masks.Children.Add(mask);
    }

    private void Undo(object sender, RoutedEventArgs e)
    {
        if (regions.Count == 0)
            return;
        regions.RemoveAt(regions.Count - 1);
        RenderMasks();
    }

    private async void Save(object sender, RoutedEventArgs e)
    {
        if (saving || regions.Count == 0)
            return;
        var dialog = new OpenFolderDialog { Title = "Куда сохранить PNG-копию?" };
        if (dialog.ShowDialog(this) != true)
            return;
        var destination = dialog.FolderName;
        var relative = Path.GetRelativePath(sourceFolder, destination);
        if (!Path.IsPathRooted(relative) && relative != ".." &&
            !relative.StartsWith($"..{Path.DirectorySeparatorChar}", StringComparison.Ordinal))
        {
            Status.Text = "Выберите папку вне открытой папки со снимками.";
            return;
        }
        var snapshot = regions.ToArray();
        saving = true;
        RenderMasks();
        CloseButton.IsEnabled = false;
        Status.Text = "Сохраняем PNG-копию…";
        try
        {
            var path = await Task.Run(() => OriginalExport.WriteRedactedPng(photo, destination, output => Encode(output, snapshot)));
            Status.Text = $"Копия сохранена: {path}";
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
        {
            Status.Text = $"Не удалось сохранить копию: {error.Message}";
        }
        finally
        {
            saving = false;
            RenderMasks();
            CloseButton.IsEnabled = true;
        }
    }

    private void Encode(Stream output, RedactionRegion[] snapshot)
    {
        var dimensions = PreviewImage.ReadDimensions(photo.Path);
        CheckSize(dimensions.Width, dimensions.Height);
        var source = PreviewImage.Read(photo.Path, maxEdge: int.MaxValue);
        var width = source.PixelWidth;
        var height = source.PixelHeight;
        CheckSize(width, height);
        var converted = new FormatConvertedBitmap(source, PixelFormats.Bgra32, null, 0);
        var pixels = new byte[width * height * 4];
        converted.CopyPixels(pixels, width * 4, 0);
        PhotoRedaction.Cover(pixels, width, height, snapshot);
        var bitmap = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgra32, null, pixels, width * 4);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        encoder.Save(output);
    }

    private static void CheckSize(int width, int height)
    {
        if ((long)width * height > 64_000_000)
            throw new IOException("Редактор поддерживает снимки до 64 мегапикселей.");
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (saving)
            e.Cancel = true;
        base.OnClosing(e);
    }
}
