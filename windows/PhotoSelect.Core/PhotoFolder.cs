namespace PhotoSelect.Core;

public readonly record struct PhotoStamp(long Length, long WrittenUtcTicks, long CreatedUtcTicks)
{
    internal static PhotoStamp FromFile(FileInfo file) =>
        new(file.Length, file.LastWriteTimeUtc.Ticks, file.CreationTimeUtc.Ticks);
}

public sealed record PhotoFile(string Path, PhotoStamp Stamp, string? RelativePath = null)
{
    public string Name => System.IO.Path.GetFileName(Path);
    public string DisplayName => RelativePath ?? Name;

    public static PhotoFile FromFile(FileInfo file, string? relativePath = null) =>
        new(file.FullName, PhotoStamp.FromFile(file), relativePath);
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
            .Select(file => PhotoFile.FromFile(file,
                file.DirectoryName == directory.FullName ? null : Path.GetRelativePath(directory.FullName, file.FullName)))
            .OrderBy(photo => photo.DisplayName, StringComparer.OrdinalIgnoreCase)
            .ThenBy(photo => photo.DisplayName, StringComparer.Ordinal)
            .ToArray();
    }

    public static bool IsUnchanged(PhotoFile photo)
    {
        var file = new FileInfo(photo.Path);
        return file.Exists && IsPhoto(file) && PhotoStamp.FromFile(file) == photo.Stamp;
    }

    private static bool IsPhoto(FileInfo file) =>
        Extensions.Contains(file.Extension) &&
        (file.Attributes & (FileAttributes.Hidden | FileAttributes.ReparsePoint | FileAttributes.Directory)) == 0;
}
