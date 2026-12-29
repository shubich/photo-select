using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace PhotoSelect.Core;

public readonly record struct PhotoMark(bool Keep, int Rating, bool Reviewed = false);

public sealed class ReviewStore(string directory)
{
    public FolderReview Open(string folder)
    {
        var fullPath = Path.TrimEndingDirectorySeparator(Path.GetFullPath(folder));
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(fullPath)));
        return new FolderReview(Path.Combine(directory, key + ".json"));
    }
}

public sealed class FolderReview
{
    private sealed record Entry(PhotoStamp Stamp, PhotoMark Mark);

    private readonly string path;
    private Dictionary<string, Entry> entries;

    internal FolderReview(string path)
    {
        this.path = path;
        try
        {
            using var stream = File.OpenRead(path);
            entries = JsonSerializer.Deserialize<Dictionary<string, Entry>>(stream)
                ?? throw new InvalidDataException("Пустой файл отметок.");
            if (entries.Values.Any(entry => entry is null || entry.Mark.Rating is < 0 or > 5))
                throw new InvalidDataException("Файл содержит некорректные отметки.");
        }
        catch (FileNotFoundException)
        {
            entries = new(StringComparer.Ordinal);
        }
        catch (DirectoryNotFoundException)
        {
            entries = new(StringComparer.Ordinal);
        }
    }

    public PhotoMark Get(PhotoFile photo) =>
        entries.TryGetValue(photo.Name, out var entry) && entry.Stamp == photo.Stamp ? entry.Mark : default;

    public void Save(PhotoFile photo, PhotoMark mark)
    {
        if (mark.Rating is < 0 or > 5)
            throw new ArgumentOutOfRangeException(nameof(mark));
        if (mark == Get(photo))
            return;

        var updated = new Dictionary<string, Entry>(entries, StringComparer.Ordinal);
        if (mark == default)
            updated.Remove(photo.Name);
        else
            updated[photo.Name] = new Entry(photo.Stamp, mark);

        var directory = Path.GetDirectoryName(path)!;
        Directory.CreateDirectory(directory);
        var pending = Path.Combine(directory, Path.GetRandomFileName());
        var stream = new FileStream(pending, FileMode.CreateNew, FileAccess.Write);
        try
        {
            using (stream)
                JsonSerializer.Serialize(stream, updated);
            File.Move(pending, path, overwrite: true);
        }
        finally
        {
            File.Delete(pending);
        }
        entries = updated;
    }
}
