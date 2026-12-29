using System.Text.Json;

namespace PhotoSelect.Core;

public sealed record ReviewSession(
    string Folder, string? PhotoName, PhotoStamp? Stamp, bool Preview, bool IncludeSubfolders = false);

public sealed class SessionStore(string directory)
{
    private readonly string path = Path.Combine(directory, "session.json");

    public ReviewSession? Read()
    {
        ReviewSession? session;
        try
        {
            using var stream = File.OpenRead(path);
            session = JsonSerializer.Deserialize<ReviewSession>(stream);
        }
        catch (FileNotFoundException)
        {
            return null;
        }
        catch (DirectoryNotFoundException)
        {
            return null;
        }
        if (session is null || string.IsNullOrEmpty(session.Folder) || !Path.IsPathFullyQualified(session.Folder) ||
            session.Folder.IndexOf('\0') >= 0 ||
            (session.PhotoName is { } name && (Path.IsPathRooted(name) || name.IndexOf('\0') >= 0 ||
                name.Split([Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar])
                    .Any(component => component is "" or "." or ".."))))
            throw new InvalidDataException("Некорректный файл последней сессии.");
        return session;
    }

    public void Save(ReviewSession session) => AtomicJson.Write(path, session);
}
