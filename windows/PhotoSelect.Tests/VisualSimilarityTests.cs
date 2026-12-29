using PhotoSelect.Core;
using Xunit;

namespace PhotoSelect.Tests;

public sealed class VisualSimilarityTests
{
    [Fact]
    public void GroupsResizedAndSlightlyBrighterFramesButNotDifferentLayoutsOrAspectRatios()
    {
        var first = new PhotoFile("first.jpg", default);
        var preferred = new PhotoFile("preferred.jpg", default);
        var different = new PhotoFile("different.jpg", default);
        var portrait = new PhotoFile("portrait.jpg", default);

        var groups = VisualSimilarity.Group([
            (first, new PhotoMark(false, 5), Signature((x, _) => x < 4 ? (byte)30 : (byte)180)),
            (preferred, new PhotoMark(true, 0), Signature((x, _) => x < 4 ? (byte)38 : (byte)188, 80, 60)),
            (different, default, Signature((_, y) => y < 4 ? (byte)30 : (byte)180)),
            (portrait, default, Signature((x, _) => x < 4 ? (byte)30 : (byte)180, 300, 400))
        ]);

        Assert.Equal(new[] { preferred, first }, Assert.Single(groups));
    }

    [Fact]
    public void DoesNotChainFramesThatAreDissimilarToTheRecommendedOne()
    {
        var anchor = new PhotoFile("anchor.jpg", default);
        var neighbor = new PhotoFile("neighbor.jpg", default);
        var distant = new PhotoFile("distant.jpg", default);

        var groups = VisualSimilarity.Group([
            (anchor, default, Signature((_, _) => 30)),
            (neighbor, default, Signature((_, _) => 45)),
            (distant, default, Signature((_, _) => 60))
        ]);

        Assert.Equal(new[] { anchor, neighbor }, Assert.Single(groups));
    }

    private static VisualSignature Signature(Func<int, int, byte> cell, int width = 400, int height = 300)
    {
        const int edge = VisualSignature.Edge;
        var pixels = new byte[edge * edge * 3];
        for (var y = 0; y < edge; y++)
            for (var x = 0; x < edge; x++)
                pixels.AsSpan((y * edge + x) * 3, 3).Fill(cell(x, y));
        return new VisualSignature(pixels, width, height);
    }
}
