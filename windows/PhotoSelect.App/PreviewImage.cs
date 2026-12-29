using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace PhotoSelect.App;

internal static class PreviewImage
{
    public static bool IsReadError(Exception error) =>
        error is IOException or UnauthorizedAccessException or ArgumentException or FormatException
            or NotSupportedException or System.Runtime.InteropServices.COMException;

    public static (int Width, int Height) ReadDimensions(string path)
    {
        using var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        var decoder = BitmapDecoder.Create(stream, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
        var frame = FirstFrame(decoder);
        var orientation = OrientationOf(decoder, frame);
        return orientation.M11 == 0
            ? (frame.PixelHeight, frame.PixelWidth)
            : (frame.PixelWidth, frame.PixelHeight);
    }

    public static BitmapSource Read(string path, int maxEdge = 2000)
    {
        using var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        var decoder = BitmapDecoder.Create(stream, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
        var frame = FirstFrame(decoder);
        var wide = frame.PixelWidth >= frame.PixelHeight;
        var size = Math.Min(maxEdge, Math.Max(frame.PixelWidth, frame.PixelHeight));
        var orientation = OrientationOf(decoder, frame);
        stream.Position = 0;

        var bitmap = new BitmapImage();
        bitmap.BeginInit();
        bitmap.StreamSource = stream;
        bitmap.CacheOption = BitmapCacheOption.OnLoad;
        if (wide)
            bitmap.DecodePixelWidth = size;
        else
            bitmap.DecodePixelHeight = size;
        bitmap.EndInit();
        bitmap.Freeze();

        if (orientation.IsIdentity)
            return bitmap;
        var upright = new TransformedBitmap(bitmap, new MatrixTransform(orientation));
        upright.Freeze();
        return upright;
    }

    private static BitmapFrame FirstFrame(BitmapDecoder decoder) =>
        decoder.Frames.Count > 0 ? decoder.Frames[0] : throw new FileFormatException("В файле нет изображения.");

    private static Matrix OrientationOf(BitmapDecoder decoder, BitmapFrame frame)
    {
        var query = decoder switch
        {
            JpegBitmapDecoder => "/app1/ifd/{ushort=274}",
            TiffBitmapDecoder => "/ifd/{ushort=274}",
            _ => null
        };
        if (query is null || frame.Metadata is not BitmapMetadata metadata)
            return Matrix.Identity;

        return metadata.GetQuery(query) switch
        {
            ushort value => value switch
            {
                2 => new Matrix(-1, 0, 0, 1, 0, 0),
                3 => new Matrix(-1, 0, 0, -1, 0, 0),
                4 => new Matrix(1, 0, 0, -1, 0, 0),
                5 => new Matrix(0, 1, 1, 0, 0, 0),
                6 => new Matrix(0, 1, -1, 0, 0, 0),
                7 => new Matrix(0, -1, -1, 0, 0, 0),
                8 => new Matrix(0, -1, 1, 0, 0, 0),
                _ => Matrix.Identity
            },
            _ => Matrix.Identity
        };
    }
}
