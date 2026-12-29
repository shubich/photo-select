namespace PhotoSelect.Core;

public readonly record struct PhotoStamp(long Length, long WrittenUtcTicks, long CreatedUtcTicks);

public sealed record PhotoFile(string Path, PhotoStamp Stamp, string? RelativePath = null)
{
    public string Name => System.IO.Path.GetFileName(Path);
    public string DisplayName => RelativePath ?? Name;
}

public static class PhotoFolder
{
    private static readonly HashSet<string> Extensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".jpg", ".jpeg", ".png", ".bmp", ".gif", ".tif", ".tiff", ".heic", ".heif"
    };

    public static PhotoFile[] Read(string folder, bool includeSubfolders = false)
    {
        var directory = new DirectoryInfo(Path.TrimEndingDirectorySeparator(Path.GetFullPath(folder)));
        return directory.EnumerateFiles("*", new EnumerationOptions
            {
                RecurseSubdirectories = includeSubfolders,
                AttributesToSkip = FileAttributes.Hidden | FileAttributes.ReparsePoint,
                IgnoreInaccessible = false
            })
            .Where(IsPhoto)
            .Select(file => new PhotoFile(file.FullName, Stamp(file),
                file.DirectoryName == directory.FullName ? null : Path.GetRelativePath(directory.FullName, file.FullName)))
            .OrderBy(photo => photo.DisplayName, StringComparer.OrdinalIgnoreCase)
            .ThenBy(photo => photo.DisplayName, StringComparer.Ordinal)
            .ToArray();
    }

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
