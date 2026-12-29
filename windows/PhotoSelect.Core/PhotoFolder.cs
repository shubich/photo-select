namespace PhotoSelect.Core;

public readonly record struct PhotoStamp(long Length, long WrittenUtcTicks, long CreatedUtcTicks);

public sealed record PhotoFile(string Path, PhotoStamp Stamp)
{
    public string Name => System.IO.Path.GetFileName(Path);
}

public static class PhotoFolder
{
    private static readonly HashSet<string> Extensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".jpg", ".jpeg", ".png", ".bmp", ".gif", ".tif", ".tiff"
    };

    public static PhotoFile[] Read(string folder) =>
        new DirectoryInfo(folder).EnumerateFiles()
            .Where(IsPhoto)
            .Select(file => new PhotoFile(file.FullName, Stamp(file)))
            .OrderBy(photo => photo.Name, StringComparer.OrdinalIgnoreCase)
            .ThenBy(photo => photo.Name, StringComparer.Ordinal)
            .ToArray();

    public static bool IsUnchanged(PhotoFile photo)
    {
        var file = new FileInfo(photo.Path);
        return file.Exists && IsPhoto(file) && Stamp(file) == photo.Stamp;
    }

    private static bool IsPhoto(FileInfo file) =>
        Extensions.Contains(file.Extension) &&
        (file.Attributes & (FileAttributes.Hidden | FileAttributes.ReparsePoint | FileAttributes.Directory)) == 0;

    private static PhotoStamp Stamp(FileInfo file) =>
        new(file.Length, file.LastWriteTimeUtc.Ticks, file.CreationTimeUtc.Ticks);
}
