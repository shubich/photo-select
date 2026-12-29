using PhotoSelect.Core;
using Xunit;

namespace PhotoSelect.Tests;

public sealed class PhotoRedactionTests
{
    [Fact]
    public void RedactionOverwritesAllIntersectedPixelsIncludingTheirAlpha()
    {
        var pixels = Enumerable.Repeat((byte)64, 4 * 3 * 4).ToArray();

        PhotoRedaction.Cover(pixels, 4, 3, [new(0.3, 0.4, 0.6, 1)]);

        byte[] black = [0, 0, 0, 255];
        byte[] original = [64, 64, 64, 64];
        Assert.Equal(new[] { original, original, original, original, original, black, black, original,
            original, black, black, original }, pixels.Chunk(4));
    }

    [Fact]
    public void RejectsAreasOutsideTheImage()
    {
        var pixels = new byte[16];

        Assert.Throws<ArgumentException>(() => PhotoRedaction.Cover(pixels, 2, 2, [new(0, 0, 1.1, 1)]));
    }
}
