using PhotoSelect.Core;
using Xunit;

namespace PhotoSelect.Tests;

public sealed class PhotoReviewTests : IDisposable
{
    private readonly DirectoryInfo fixture = Directory.CreateTempSubdirectory("PhotoSelect-");

    [Fact]
    public void ListingUsesOnlySupportedFilesInTheSelectedFolder()
    {
        var folder = fixture.CreateSubdirectory("photos");
        Write(folder, "z.TIFF");
        Write(folder, "A.jpg");
        Write(folder, "notes.txt");
        Write(folder.CreateSubdirectory("nested"), "hidden.png");

        Assert.Equal(new[] { "A.jpg", "z.TIFF" }, PhotoFolder.Read(folder.FullName).Select(photo => photo.Name));
    }

    [Fact]
    public void RecursiveReviewKeepsSameNamedPhotosDistinctWithoutLosingTopLevelMarks()
    {
        var folder = fixture.CreateSubdirectory("photos");
        Write(folder, "frame.jpg");
        Write(folder.CreateSubdirectory("series"), "frame.jpg");
        var store = new ReviewStore(Path.Combine(fixture.FullName, "reviews"));
        var topLevel = Assert.Single(PhotoFolder.Read(folder.FullName));
        var review = store.Open(folder.FullName);
        review.Save(topLevel, new PhotoMark(true, 5));

        var files = PhotoFolder.Read(folder.FullName, includeSubfolders: true);

        Assert.Equal(new[] { "frame.jpg", Path.Combine("series", "frame.jpg") }, files.Select(file => file.DisplayName));
        Assert.Equal(new PhotoMark(true, 5), review.Get(files[0]));
        Assert.Equal(default, review.Get(files[1]));
        review.Save(files[1], new PhotoMark(false, 1));
        Assert.Equal(new PhotoMark(true, 5), store.Open(folder.FullName).Get(topLevel));
    }

    [Fact]
    public void MarksPersistPerFolderWithoutChangingPhotosAndCanBeCleared()
    {
        var folder = fixture.CreateSubdirectory("first");
        var otherFolder = fixture.CreateSubdirectory("second");
        Write(folder, "frame.jpg");
        Write(otherFolder, "frame.jpg");
        var photo = Assert.Single(PhotoFolder.Read(folder.FullName));
        var store = new ReviewStore(Path.Combine(fixture.FullName, "reviews"));
        var mark = new PhotoMark(Keep: true, Rating: 4, Reviewed: true);

        store.Open(folder.FullName).Save(photo, mark);

        Assert.Equal(mark, store.Open(folder.FullName).Get(photo));
        Assert.Equal(default(PhotoMark), store.Open(otherFolder.FullName).Get(
            Assert.Single(PhotoFolder.Read(otherFolder.FullName))));
        Assert.Equal(photo, Assert.Single(PhotoFolder.Read(folder.FullName)));
        Assert.Equal("fixture", File.ReadAllText(photo.Path));

        store.Open(folder.FullName).Save(photo, default);
        Assert.Equal(default(PhotoMark), store.Open(folder.FullName).Get(photo));
    }

    [Fact]
    public void ExistingRatingsLoadAsUnreviewedUntilThePreviewWasShown()
    {
        var folder = fixture.CreateSubdirectory("photos");
        var data = fixture.CreateSubdirectory("reviews");
        Write(folder, "frame.jpg");
        var photo = Assert.Single(PhotoFolder.Read(folder.FullName));
        var store = new ReviewStore(data.FullName);
        var mark = new PhotoMark(Keep: true, Rating: 3);
        store.Open(folder.FullName).Save(photo, mark);
        var path = Assert.Single(data.GetFiles()).FullName;
        File.WriteAllText(path, File.ReadAllText(path).Replace(",\"Reviewed\":false", ""));

        Assert.Equal(mark, store.Open(folder.FullName).Get(photo));
    }

    [Fact]
    public void BatchMarksPersistTogetherAndInvalidBatchesDoNotApplyPartially()
    {
        var folder = fixture.CreateSubdirectory("photos");
        Write(folder, "a.jpg");
        Write(folder, "b.jpg");
        var files = PhotoFolder.Read(folder.FullName);
        var store = new ReviewStore(Path.Combine(fixture.FullName, "reviews"));
        var review = store.Open(folder.FullName);
        var keep = new PhotoMark(true, 3);
        var rating = new PhotoMark(false, 2, true);

        review.SaveMany([(files[0], keep), (files[1], rating)]);
        Assert.Throws<ArgumentOutOfRangeException>(() =>
            review.SaveMany([(files[0], default), (files[1], rating with { Rating = 6 })]));

        Assert.Equal(keep, review.Get(files[0]));
        var saved = store.Open(folder.FullName);
        Assert.Equal(keep, saved.Get(files[0]));
        Assert.Equal(rating, saved.Get(files[1]));
    }

    [Fact]
    public void AReplacedPhotoDoesNotInheritTheOldMarks()
    {
        var folder = fixture.CreateSubdirectory("photos");
        Write(folder, "frame.jpg");
        var original = Assert.Single(PhotoFolder.Read(folder.FullName));
        Assert.True(PhotoFolder.IsUnchanged(original));
        var store = new ReviewStore(Path.Combine(fixture.FullName, "reviews"));
        store.Open(folder.FullName).Save(original, new PhotoMark(Keep: true, Rating: 5));

        File.WriteAllText(original.Path, "different content");
        var updated = Assert.Single(PhotoFolder.Read(folder.FullName));

        Assert.False(PhotoFolder.IsUnchanged(original));
        Assert.True(PhotoFolder.IsUnchanged(updated));
        Assert.Equal(default(PhotoMark), store.Open(folder.FullName).Get(updated));
        store.Open(folder.FullName).Save(updated, new PhotoMark(Keep: false, Rating: 2));
        Assert.Equal(new PhotoMark(Keep: false, Rating: 2), store.Open(folder.FullName).Get(updated));
    }

    [Theory]
    [InlineData(true, 1, true, 0, true, false)]
    [InlineData(true, 1, true, 2, true, false)]
    [InlineData(false, 0, false, 0, false, false)]
    [InlineData(false, 0, false, 0, true, true)]
    [InlineData(false, 0, true, 0, false, true)]
    [InlineData(false, 0, true, 2, true, false)]
    [InlineData(false, 2, false, 2, false, true)]
    [InlineData(false, 3, true, 2, true, false)]
    public void CleanupProtectsKeptPhotosAndUsesTheSelectedRule(
        bool keep, int rating, bool reviewed, int maximum, bool includeUnreviewed, bool expected)
    {
        Assert.Equal(expected, CleanupRule.Matches(new PhotoMark(keep, rating, reviewed), maximum, includeUnreviewed));
    }

    [Fact]
    public void ExportKeepsOriginalBytesAndNeverOverwritesExistingCopies()
    {
        var folder = fixture.CreateSubdirectory("photos");
        var output = fixture.CreateSubdirectory("export");
        var bytes = new byte[] { 0, 128, 255 };
        File.WriteAllBytes(Path.Combine(folder.FullName, "frame.jpg"), bytes);
        Write(output, "frame.jpg");
        Write(output, "frame_2.jpg");
        var photo = Assert.Single(PhotoFolder.Read(folder.FullName));

        var copy = OriginalExport.Copy(photo, output.FullName);

        Assert.Equal("frame_3.jpg", Path.GetFileName(copy));
        Assert.Equal(bytes, File.ReadAllBytes(copy));
        Assert.Equal("fixture", File.ReadAllText(Path.Combine(output.FullName, "frame.jpg")));
        Assert.True(PhotoFolder.IsUnchanged(photo));
        Assert.Equal(3, output.GetFiles().Length);
    }

    [Fact]
    public void ExportSkipsChangedFilesWithoutLeavingACopy()
    {
        var folder = fixture.CreateSubdirectory("photos");
        var output = fixture.CreateSubdirectory("export");
        Write(folder, "frame.jpg");
        var photo = Assert.Single(PhotoFolder.Read(folder.FullName));
        File.WriteAllText(photo.Path, "modified source");

        Assert.Throws<IOException>(() => OriginalExport.Copy(photo, output.FullName));
        Assert.Empty(output.GetFiles());
    }

    [Fact]
    public void CompressedExportPublishesOnlyNonemptySmallerCopies()
    {
        var folder = fixture.CreateSubdirectory("photos");
        var output = fixture.CreateSubdirectory("export");
        Write(folder, "frame.jpg");
        var photo = Assert.Single(PhotoFolder.Read(folder.FullName));

        Assert.Null(OriginalExport.CopyIfSmaller(photo, output.FullName, stream => stream.Write(new byte[7])));
        Assert.Throws<IOException>(() => OriginalExport.CopyIfSmaller(photo, output.FullName, _ => { }));
        Assert.Empty(output.GetFiles());
        var result = OriginalExport.CopyIfSmaller(photo, output.FullName, stream => stream.WriteByte(42));

        Assert.NotNull(result);
        Assert.Equal(new byte[] { 42 }, File.ReadAllBytes(result));
        Assert.Equal("fixture", File.ReadAllText(photo.Path));
    }

    [Fact]
    public void ConversionUsesJpegExtensionWithoutOverwritingEvenWhenOutputIsLarger()
    {
        var folder = fixture.CreateSubdirectory("photos");
        var output = fixture.CreateSubdirectory("export");
        Write(folder, "frame.HEIC");
        Write(output, "frame.jpg");
        var photo = Assert.Single(PhotoFolder.Read(folder.FullName));
        var encoded = new byte[20];

        Assert.Throws<IOException>(() => OriginalExport.ConvertToJpeg(photo, output.FullName, _ => { }));
        Assert.Single(output.GetFiles());
        var copy = OriginalExport.ConvertToJpeg(photo, output.FullName, stream => stream.Write(encoded));

        Assert.Equal("frame_2.jpg", Path.GetFileName(copy));
        Assert.Equal(encoded, File.ReadAllBytes(copy));
        Assert.Equal("fixture", File.ReadAllText(photo.Path));
        Assert.Equal("fixture", File.ReadAllText(Path.Combine(output.FullName, "frame.jpg")));
    }

    [Fact]
    public async Task DuplicateSearchMatchesContentsAndPrefersKeptPhotos()
    {
        var folder = fixture.CreateSubdirectory("photos");
        Write(folder, "a.jpg");
        Write(folder, "b.png");
        Write(folder, "c.jpg");
        Write(folder, "d.jpg");
        File.WriteAllText(Path.Combine(folder.FullName, "d.jpg"), "unequal");
        var files = PhotoFolder.Read(folder.FullName);
        File.WriteAllText(Path.Combine(folder.FullName, "c.jpg"), "now changed");

        var result = await ExactDuplicates.FindAsync(files.Select(photo =>
            (photo, new PhotoMark(photo.Name == "b.png", photo.Name == "a.jpg" ? 5 : 0))));

        Assert.Equal(new[] { "b.png", "a.jpg" }, Assert.Single(result.Groups).Select(photo => photo.Name));
        Assert.StartsWith("c.jpg:", Assert.Single(result.Errors));
    }

    [Fact]
    public async Task DuplicateSearchHonorsCancellation()
    {
        await Assert.ThrowsAnyAsync<OperationCanceledException>(
            () => ExactDuplicates.FindAsync([], new CancellationToken(canceled: true)));
    }

    [Fact]
    public void SessionRestoresOnlyTheLatestSavedFolderAndFrame()
    {
        var directory = Path.Combine(fixture.FullName, "session-data");
        var store = new SessionStore(directory);
        Assert.Null(store.Read());
        store.Save(new ReviewSession(fixture.FullName, null, null, false));
        var last = new ReviewSession(fixture.CreateSubdirectory("другая папка").FullName,
            Path.Combine("серия", "снимок.jpg"), new PhotoStamp(3, 4, 5), true, IncludeSubfolders: true);

        store.Save(last);

        Assert.Equal(last, new SessionStore(directory).Read());
    }

    [Fact]
    public void SessionRejectsRelativeFolderPaths()
    {
        var store = new SessionStore(fixture.FullName);
        store.Save(new ReviewSession("relative", null, null, false));

        Assert.Throws<InvalidDataException>(() => store.Read());
    }

    [Fact]
    public void SessionRejectsFramePathsOutsideTheFolder()
    {
        var store = new SessionStore(fixture.FullName);
        store.Save(new ReviewSession(fixture.FullName, Path.Combine("..", "frame.jpg"), default(PhotoStamp), true));

        Assert.Throws<InvalidDataException>(() => store.Read());
    }

    public void Dispose() => fixture.Delete(recursive: true);

    private static void Write(DirectoryInfo folder, string name) =>
        File.WriteAllText(Path.Combine(folder.FullName, name), "fixture");
}
