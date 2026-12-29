using PhotoSelect.Core;
using Xunit;

namespace PhotoSelect.Tests;

public sealed class PhotoComparisonTests
{
    [Fact]
    public void SteppingSkipsTheReferenceAndSwappingKeepsTheCurrentPair()
    {
        var photos = new[] { new PhotoFile("one", default), new PhotoFile("two", default), new PhotoFile("three", default) };
        var comparison = new PhotoComparison(photos, reference: 1);

        Assert.Equal(photos[2], comparison.Candidate);
        Assert.False(comparison.Step(1));
        Assert.True(comparison.Step(-1));
        Assert.Equal(photos[0], comparison.Candidate);
        comparison.Swap();
        Assert.Equal(photos[0], comparison.Reference);
        Assert.Equal(photos[1], comparison.Candidate);
        Assert.False(comparison.Step(-1));
    }

    [Fact]
    public void PairedComparisonKeepsEachOriginalWithItsOwnCopy()
    {
        var first = new PhotoPair(new PhotoFile("one", default), new PhotoFile("one-copy", default));
        var second = new PhotoPair(new PhotoFile("two", default), new PhotoFile("two-copy", default));
        var comparison = new PhotoComparison([first, second]);

        Assert.False(comparison.Step(-1));
        Assert.Equal((first.Original, first.Copy), (comparison.Reference, comparison.Candidate));
        Assert.True(comparison.Step(1));
        comparison.Swap();
        Assert.Equal((second.Original, second.Copy), (comparison.Reference, comparison.Candidate));
        Assert.False(comparison.Step(1));
        Assert.True(comparison.Step(-1));
        Assert.Equal((first.Original, first.Copy), (comparison.Reference, comparison.Candidate));
    }

    [Fact]
    public void CameraKeepsTheCursorAnchorAndSharesRelativePanningAcrossPanes()
    {
        var viewport = new ImageSize(400, 400);
        var photo = new ImageSize(800, 400);
        var camera = new ComparisonCamera();
        camera.Magnify(2, new ImagePoint(300, 200), viewport, photo);
        Assert.Equal(new ImageFrame(-300, 0, 800, 400), camera.Frame(viewport, photo));

        camera.Pan(new ImagePoint(50, 100), viewport, photo);
        Assert.Equal(new ImageFrame(-250, 0, 800, 400), camera.Frame(viewport, photo));
        Assert.Equal(new ImageFrame(-125, 0, 400, 200), camera.Frame(new ImageSize(200, 200), photo));

        camera.Pan(new ImagePoint(1000, 0), viewport, photo);
        Assert.Equal(0, camera.Frame(viewport, photo).X);
        camera.Reset();
        Assert.Equal(new ImageFrame(0, 100, 400, 200), camera.Frame(viewport, photo));
    }
}
