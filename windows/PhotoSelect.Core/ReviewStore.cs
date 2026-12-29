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
        entries.TryGetValue(photo.DisplayName, out var entry) && entry.Stamp == photo.Stamp ? entry.Mark : default;

    public void Save(PhotoFile photo, PhotoMark mark) => SaveMany([(photo, mark)]);

    public void SaveMany(IEnumerable<(PhotoFile File, PhotoMark Mark)> changes)
    {
        Dictionary<string, Entry>? updated = null;
        foreach (var (photo, mark) in changes)
        {
            if (mark.Rating is < 0 or > 5)
                throw new ArgumentOutOfRangeException(nameof(changes), "Рейтинг должен быть от 0 до 5.");
            var current = updated ?? entries;
            var previous = current.TryGetValue(photo.DisplayName, out var entry) && entry.Stamp == photo.Stamp
                ? entry.Mark : default;
            if (mark == previous)
                continue;
            updated ??= new Dictionary<string, Entry>(entries, StringComparer.Ordinal);
            if (mark == default)
                updated.Remove(photo.DisplayName);
            else
                updated[photo.DisplayName] = new Entry(photo.Stamp, mark);
        }
        if (updated is null)
            return;
        AtomicJson.Write(path, updated);
        entries = updated;
    }
}
