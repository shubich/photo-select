using System.Security.Cryptography;

namespace PhotoSelect.Core;

public sealed record DuplicateSearchResult(PhotoFile[][] Groups, string[] Errors);

public static class ExactDuplicates
{
    public static async Task<DuplicateSearchResult> FindAsync(
        IEnumerable<(PhotoFile File, PhotoMark Mark)> photos, CancellationToken cancellation = default)
    {
        var groups = new List<PhotoFile[]>();
        var errors = new List<string>();
        foreach (var sizeGroup in photos.GroupBy(photo => photo.File.Stamp.Length).Where(group => group.Count() > 1))
        {
            var matches = new Dictionary<string, List<(PhotoFile File, PhotoMark Mark)>>(StringComparer.Ordinal);
            foreach (var photo in sizeGroup)
            {
                cancellation.ThrowIfCancellationRequested();
                try
                {
                    if (!PhotoFolder.IsUnchanged(photo.File))
                        throw new IOException("Снимок изменился или исчез после открытия папки.");
                    using var stream = new FileStream(photo.File.Path, FileMode.Open, FileAccess.Read, FileShare.Read,
                        bufferSize: 8192, FileOptions.Asynchronous | FileOptions.SequentialScan);
                    var hash = Convert.ToHexString(await SHA256.HashDataAsync(stream, cancellation).ConfigureAwait(false));
                    if (!PhotoFolder.IsUnchanged(photo.File))
                        throw new IOException("Снимок изменился во время поиска.");
                    if (!matches.TryGetValue(hash, out var matching))
                        matches.Add(hash, matching = []);
                    matching.Add(photo);
                }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                {
                    errors.Add($"{photo.File.Name}: {error.Message}");
                }
            }

            groups.AddRange(matches.Values.Where(group => group.Count > 1)
                .Select(group => group.OrderByDescending(photo => photo.Mark.Keep)
                    .ThenByDescending(photo => photo.Mark.Rating).Select(photo => photo.File).ToArray()));
        }
        cancellation.ThrowIfCancellationRequested();
        return new DuplicateSearchResult(groups.ToArray(), errors.ToArray());
    }
}
