using System.IO;
using System.Windows.Media.Imaging;
using PhotoSelect.Core;

namespace PhotoSelect.App;

internal static class JpegCompression
{
    public static bool Supports(PhotoFile photo) =>
        Path.GetExtension(photo.Name).ToLowerInvariant() is ".jpg" or ".jpeg";

    public static string? Copy(PhotoFile photo, string destination, int quality) =>
        OriginalExport.CopyIfSmaller(photo, destination, output => Encode(photo, output, quality));

    public static string Convert(PhotoFile photo, string destination) =>
        OriginalExport.ConvertToJpeg(photo, destination, output => Encode(photo, output, 90));

    private static void Encode(PhotoFile photo, Stream output, int quality)
    {
        var image = PreviewImage.Read(photo.Path, maxEdge: int.MaxValue);
        var encoder = new JpegBitmapEncoder { QualityLevel = quality };
        encoder.Frames.Add(BitmapFrame.Create(image, null, null, null));
        encoder.Save(output);
    }
}
