using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using PhotoSelect.Core;

namespace PhotoSelect.App;

internal static class DifferencePreview
{
    public static (BitmapSource Overlay, BitmapSource Candidate) Render(
        BitmapSource reference, BitmapSource candidate, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var edge = Math.Min(1600, Math.Max(LongEdge(reference), LongEdge(candidate)));
        var first = Scale(reference, edge);
        var second = Scale(candidate, edge);
        var width = Math.Max(first.PixelWidth, second.PixelWidth);
        var height = Math.Max(first.PixelHeight, second.PixelHeight);
        var before = Raster(first, width, height, token);
        var after = Raster(second, width, height, token);
        PhotoDifference.Highlight(before, after, token);
        return (Create(before, PixelFormats.Bgra32), Create(after, PixelFormats.Pbgra32));

        BitmapSource Create(byte[] pixels, PixelFormat format)
        {
            var image = BitmapSource.Create(width, height, 96, 96, format, null, pixels, width * 4);
            image.Freeze();
            return image;
        }
    }

    private static int LongEdge(BitmapSource image) => Math.Max(image.PixelWidth, image.PixelHeight);

    private static BitmapSource Scale(BitmapSource image, int edge)
    {
        var scale = (double)edge / LongEdge(image);
        var x = Math.Max(1, Math.Round(image.PixelWidth * scale)) / image.PixelWidth;
        var y = Math.Max(1, Math.Round(image.PixelHeight * scale)) / image.PixelHeight;
        var scaled = new TransformedBitmap(image, new ScaleTransform(x, y));
        return new FormatConvertedBitmap(scaled, PixelFormats.Pbgra32, null, 0);
    }

    private static byte[] Raster(BitmapSource image, int width, int height, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var pixels = new byte[width * height * 4];
        var x = (width - image.PixelWidth) / 2;
        var y = (height - image.PixelHeight) / 2;
        var stride = width * 4;
        var rowSize = image.PixelWidth * 4;
        var source = new byte[rowSize * image.PixelHeight];
        image.CopyPixels(Int32Rect.Empty, source, rowSize, 0);
        for (var row = 0; row < image.PixelHeight; row++)
            source.AsSpan(row * rowSize, rowSize).CopyTo(pixels.AsSpan((y + row) * stride + x * 4, rowSize));
        return pixels;
    }
}
