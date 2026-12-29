using PhotoSelect.Core;
using Xunit;

namespace PhotoSelect.Tests;

public class PhotoDifferenceTests
{
    [Fact]
    public void HighlightsLargerChangesAndIgnoresSmallDifferences()
    {
        byte[] reference = [90, 90, 90, 255, 90, 90, 90, 255];
        byte[] candidate = [90, 94, 90, 255, 90, 90, 170, 255];

        PhotoDifference.Highlight(reference, candidate, CancellationToken.None);

        Assert.Equal(new byte[] { 60, 60, 60, 255 }, reference[..4]);
        Assert.True(reference[6] > reference[5] && reference[5] > reference[4]);
        Assert.Equal(new byte[] { 90, 94, 90, 255, 90, 90, 170, 255 }, candidate);
    }

    [Fact]
    public void HighlightsContentOutsideTheOtherFramesBounds()
    {
        byte[] reference = [0, 0, 0, 0, 0, 0, 0, 0];
        byte[] candidate = [0, 0, 0, 0, 0, 0, 0, 255];

        PhotoDifference.Highlight(reference, candidate, CancellationToken.None);

        Assert.Equal(new byte[] { 0, 0, 0, 255 }, reference[..4]);
        Assert.True(reference[7] == 255 && reference[6] > 200);
    }
}
