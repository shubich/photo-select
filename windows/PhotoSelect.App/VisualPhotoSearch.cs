using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using PhotoSelect.Core;

namespace PhotoSelect.App;

internal static class VisualPhotoSearch
{
    public static PhotoMatchResult Find((PhotoFile File, PhotoMark Mark)[] photos, CancellationToken cancellation)
    {
        var entries = new List<(PhotoFile File, PhotoMark Mark, VisualSignature Signature)>();
        var errors = new List<string>();
        foreach (var (file, mark) in photos)
        {
            cancellation.ThrowIfCancellationRequested();
            try
            {
                if (!PhotoFolder.IsUnchanged(file))
                    throw new IOException("Снимок изменился или исчез после открытия папки.");
                var image = PreviewImage.Read(file.Path, maxEdge: 128);
                var signature = Sample(image);
                if (!PhotoFolder.IsUnchanged(file))
                    throw new IOException("Снимок изменился во время поиска.");
                entries.Add((file, mark, signature));
            }
            catch (Exception error) when (PreviewImage.IsReadError(error))
            {
                errors.Add($"{file.DisplayName}: {error.Message}");
            }
        }
        return new PhotoMatchResult(VisualSimilarity.Group(entries, cancellation), errors.ToArray());
    }

    private static VisualSignature Sample(BitmapSource image)
    {
        const int edge = VisualSignature.Edge;
        var bgr = new FormatConvertedBitmap(image, PixelFormats.Bgr24, null, 0);
        var stride = bgr.PixelWidth * 3;
        var source = new byte[stride * bgr.PixelHeight];
        bgr.CopyPixels(source, stride, 0);
        Span<byte> pixels = stackalloc byte[edge * edge * 3];
        for (var y = 0; y < edge; y++)
            for (var x = 0; x < edge; x++)
            {
                var left = x * bgr.PixelWidth / edge;
                var top = y * bgr.PixelHeight / edge;
                var right = Math.Max(left + 1, (x + 1) * bgr.PixelWidth / edge);
                var bottom = Math.Max(top + 1, (y + 1) * bgr.PixelHeight / edge);
                var count = (right - left) * (bottom - top);
                for (var channel = 0; channel < 3; channel++)
                {
                    var total = 0;
                    for (var row = top; row < bottom; row++)
                        for (var column = left; column < right; column++)
                            total += source[row * stride + column * 3 + channel];
                    pixels[(y * edge + x) * 3 + channel] = (byte)(total / count);
                }
            }
        return new VisualSignature(pixels, image.PixelWidth, image.PixelHeight);
    }
}
