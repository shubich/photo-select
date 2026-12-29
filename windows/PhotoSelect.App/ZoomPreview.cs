using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public sealed class ZoomPreview : Canvas
{
    private readonly ComparisonCamera camera = new();
    private readonly Image image = new() { Stretch = Stretch.Fill, IsHitTestVisible = false };
    private Point? drag;

    public ZoomPreview()
    {
        ClipToBounds = true;
        Background = Brushes.Transparent;
        Children.Add(image);
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
    }

    internal BitmapSource? Source
    {
        get => image.Source as BitmapSource;
        set
        {
            if (IsMouseCaptured)
                ReleaseMouseCapture();
            image.Source = value;
            camera.Reset();
            Render();
        }
    }

    private (ImageSize Viewport, ImageSize Photo)? Geometry =>
        Source is { } bitmap && ActualWidth > 0 && ActualHeight > 0
            ? (new ImageSize(ActualWidth, ActualHeight), new ImageSize(bitmap.PixelWidth, bitmap.PixelHeight))
            : null;

    private void Render()
    {
        if (Geometry is not { } geometry)
            return;
        var frame = camera.Frame(geometry.Viewport, geometry.Photo);
        image.Width = frame.Width;
        image.Height = frame.Height;
        SetLeft(image, frame.X);
        SetTop(image, frame.Y);
    }

    protected override void OnRenderSizeChanged(SizeChangedInfo sizeInfo)
    {
        base.OnRenderSizeChanged(sizeInfo);
        Render();
    }

    protected override void OnMouseWheel(MouseWheelEventArgs e)
    {
        if (Geometry is not { } geometry)
            return;
        var anchor = e.GetPosition(this);
        camera.Magnify(Math.Pow(1.25, e.Delta / 120d), new ImagePoint(anchor.X, anchor.Y),
            geometry.Viewport, geometry.Photo);
        Render();
        e.Handled = true;
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        if (Source is null)
            return;
        Focus();
        if (e.ClickCount == 2)
        {
            camera.Reset();
            Render();
        }
        else if (CaptureMouse())
            drag = e.GetPosition(this);
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (drag is not { } previous || Geometry is not { } geometry)
            return;
        var current = e.GetPosition(this);
        camera.Pan(new ImagePoint(current.X - previous.X, current.Y - previous.Y), geometry.Viewport, geometry.Photo);
        drag = current;
        Render();
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e) => ReleaseMouseCapture();

    protected override void OnLostMouseCapture(MouseEventArgs e)
    {
        drag = null;
        base.OnLostMouseCapture(e);
    }
}
