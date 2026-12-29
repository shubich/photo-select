namespace PhotoSelect.Core;

public readonly record struct RedactionRegion(double Left, double Top, double Right, double Bottom);

public static class PhotoRedaction
{
    public static void Cover(Span<byte> pixels, int width, int height, IReadOnlyList<RedactionRegion> regions)
    {
        if (width <= 0 || height <= 0 || (long)width * height != pixels.Length / 4 || pixels.Length % 4 != 0)
            throw new ArgumentException("Expected a tightly packed BGRA buffer.");
        foreach (var region in regions)
        {
            if (!(region.Left >= 0 && region.Top >= 0 && region.Right <= 1 && region.Bottom <= 1 &&
                  region.Left < region.Right && region.Top < region.Bottom))
                throw new ArgumentException("Expected a nonempty region inside the image.", nameof(regions));

            var left = (int)Math.Floor(region.Left * width);
            var right = (int)Math.Ceiling(region.Right * width);
            var top = (int)Math.Floor(region.Top * height);
            var bottom = (int)Math.Ceiling(region.Bottom * height);
            for (var y = top; y < bottom; y++)
            {
                var row = pixels.Slice((y * width + left) * 4, (right - left) * 4);
                row.Clear();
                for (var alpha = 3; alpha < row.Length; alpha += 4)
                    row[alpha] = 255;
            }
        }
    }
}
