using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public partial class ComparisonWindow : Window
{
    private readonly PhotoComparison photos;
    private readonly ComparisonCamera camera = new();
    private readonly SemaphoreSlim decoders = new(2);
    private readonly Pane left;
    private readonly Pane right;
    private CancellationTokenSource? difference;

    public ComparisonWindow(PhotoComparison photos)
    {
        this.photos = photos;
        InitializeComponent();
        if (photos.IsPaired)
        {
            Title = "До / после сжатия";
            LeftTitle.Text = "Оригинал";
            RightTitle.Text = "Сжатая копия";
            SwapButton.Visibility = Visibility.Collapsed;
            ComparisonHint.Text = "Стрелки листают пары. Колёсико масштабирует оба кадра, перетаскивание сдвигает их.";
            AutomationProperties.SetName(PreviousButton, "Предыдущая пара");
            AutomationProperties.SetName(NextButton, "Следующая пара");
        }
        left = new Pane(LeftCanvas, LeftImage, LeftCaption, LeftMessage);
        right = new Pane(RightCanvas, RightImage, RightCaption, RightMessage);
        Connect(left);
        Connect(right);
        Refresh();
    }

    private void Connect(Pane pane)
    {
        var canvas = pane.Canvas;
        canvas.SizeChanged += (_, _) => Render(pane);
        canvas.MouseWheel += (_, args) =>
        {
            Magnify(pane, Math.Pow(1.25, args.Delta / 120.0), args.GetPosition(canvas));
            args.Handled = true;
        };
        canvas.MouseLeftButtonDown += (_, args) =>
        {
            if (args.ClickCount == 2)
            {
                Fit();
                return;
            }
            if (camera.Zoom > 1 && canvas.CaptureMouse())
                pane.Drag = args.GetPosition(canvas);
        };
        canvas.MouseMove += (_, args) =>
        {
            if (pane.Drag is not { } before)
                return;
            var point = args.GetPosition(canvas);
            pane.Drag = point;
            if (pane.Geometry is { } geometry)
            {
                camera.Pan(new ImagePoint(point.X - before.X, point.Y - before.Y), geometry.Viewport, geometry.Image);
                Render();
            }
        };
        canvas.MouseLeftButtonUp += (_, _) => canvas.ReleaseMouseCapture();
        canvas.LostMouseCapture += (_, _) => pane.Drag = null;
    }

    private void Refresh()
    {
        _ = Load(left, photos.Reference);
        _ = Load(right, photos.Candidate);
        _ = UpdateDifferenceAsync();
        PreviousButton.IsEnabled = photos.CanStep(-1);
        NextButton.IsEnabled = photos.CanStep(1);
    }

    private async Task Load(Pane pane, PhotoFile photo)
    {
        if (pane.Photo == photo)
            return;
        pane.Load?.Cancel();
        pane.Photo = photo;
        pane.Original = null;
        pane.Caption.Text = $"{photo.DisplayName} · {FileSize.Display(photo.Stamp.Length)}";
        pane.Image.Source = null;
        pane.Message.Text = "Открываем снимок…";
        using var request = new CancellationTokenSource();
        pane.Load = request;
        try
        {
            await decoders.WaitAsync(request.Token);
            try
            {
                var image = await Task.Run(() =>
                {
                    if (photos.IsPaired && !PhotoFolder.IsUnchanged(photo))
                        throw new IOException("Снимок изменился или исчез после сжатия.");
                    return PreviewImage.Read(photo.Path, maxEdge: 3200);
                }, request.Token);
                request.Token.ThrowIfCancellationRequested();
                pane.Original = image;
                pane.Message.Text = "";
                _ = UpdateDifferenceAsync();
            }
            finally
            {
                decoders.Release();
            }
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested)
        {
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
        {
            if (!request.IsCancellationRequested)
            {
                pane.Message.Text = $"Не удалось открыть снимок.\n{error.Message}";
                _ = UpdateDifferenceAsync();
            }
        }
        finally
        {
            if (pane.Load == request)
                pane.Load = null;
        }
    }

    private void ToggleDifference(object sender, RoutedEventArgs e) => _ = UpdateDifferenceAsync();

    private async Task UpdateDifferenceAsync()
    {
        difference?.Cancel();
        left.Image.Source = left.Original;
        right.Image.Source = right.Original;
        DifferenceStatus.Text = "";
        Render();
        if (DifferenceToggle.IsChecked != true)
            return;
        if (left.Original is not { } reference || right.Original is not { } candidate)
        {
            DifferenceStatus.Text = "Для наложения нужны оба снимка.";
            return;
        }

        DifferenceStatus.Text = "Строим наложение…";
        using var request = new CancellationTokenSource();
        difference = request;
        try
        {
            var result = await Task.Run(() => DifferencePreview.Render(reference, candidate, request.Token), request.Token);
            request.Token.ThrowIfCancellationRequested();
            left.Image.Source = result.Overlay;
            right.Image.Source = result.Candidate;
            DifferenceStatus.Text = "Оранжевым показаны отличия от правого кадра.";
            Render();
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested)
        {
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
        {
            if (!request.IsCancellationRequested)
                DifferenceStatus.Text = $"Не удалось построить наложение: {error.Message}";
        }
        finally
        {
            if (difference == request)
                difference = null;
        }
    }

    private void Render()
    {
        Render(left);
        Render(right);
    }

    private void Render(Pane pane)
    {
        if (pane.Geometry is not { } geometry)
            return;
        var frame = camera.Frame(geometry.Viewport, geometry.Image);
        pane.Image.Width = frame.Width;
        pane.Image.Height = frame.Height;
        Canvas.SetLeft(pane.Image, frame.X);
        Canvas.SetTop(pane.Image, frame.Y);
    }

    private void Magnify(Pane pane, double factor, Point anchor)
    {
        if (pane.Geometry is not { } geometry)
            return;
        camera.Magnify(factor, new ImagePoint(anchor.X, anchor.Y), geometry.Viewport, geometry.Image);
        Render();
    }

    private void CenteredZoom(double factor)
    {
        var pane = left.Geometry is null ? right : left;
        Magnify(pane, factor, new Point(pane.Canvas.ActualWidth / 2, pane.Canvas.ActualHeight / 2));
    }

    private void Fit()
    {
        camera.Reset();
        Render();
    }

    private void ZoomIn(object sender, RoutedEventArgs e) => CenteredZoom(1.5);
    private void ZoomOut(object sender, RoutedEventArgs e) => CenteredZoom(1 / 1.5);
    private void Fit(object sender, RoutedEventArgs e) => Fit();
    private void Previous(object sender, RoutedEventArgs e) => Step(-1);
    private void Next(object sender, RoutedEventArgs e) => Step(1);

    private void Step(int direction)
    {
        if (photos.Step(direction))
            Refresh();
    }

    private void Swap(object sender, RoutedEventArgs e)
    {
        photos.Swap();
        Refresh();
    }

    private void HandleKey(object sender, KeyEventArgs e)
    {
        if (e.Key is not (Key.Left or Key.Right) || Keyboard.Modifiers != ModifierKeys.None)
            return;
        Step(e.Key == Key.Left ? -1 : 1);
        e.Handled = true;
    }

    protected override void OnClosed(EventArgs e)
    {
        left.Load?.Cancel();
        right.Load?.Cancel();
        difference?.Cancel();
        base.OnClosed(e);
    }

    private sealed class Pane(Canvas canvas, Image image, TextBlock caption, TextBlock message)
    {
        public Canvas Canvas { get; } = canvas;
        public Image Image { get; } = image;
        public TextBlock Caption { get; } = caption;
        public TextBlock Message { get; } = message;
        public PhotoFile? Photo { get; set; }
        public BitmapSource? Original { get; set; }
        public CancellationTokenSource? Load { get; set; }
        public Point? Drag { get; set; }

        public (ImageSize Viewport, ImageSize Image)? Geometry =>
            Image.Source is BitmapSource bitmap && Canvas.ActualWidth > 0 && Canvas.ActualHeight > 0
                ? (new ImageSize(Canvas.ActualWidth, Canvas.ActualHeight), new ImageSize(bitmap.PixelWidth, bitmap.PixelHeight))
                : null;
    }
}
