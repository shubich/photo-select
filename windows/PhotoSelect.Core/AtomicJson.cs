using System.Text.Json;

namespace PhotoSelect.Core;

internal static class AtomicJson
{
    public static void Write<T>(string path, T value)
    {
        var directory = Path.GetDirectoryName(path)!;
        Directory.CreateDirectory(directory);
        var pending = Path.Combine(directory, Path.GetRandomFileName());
        var stream = new FileStream(pending, FileMode.CreateNew, FileAccess.Write);
        var committed = false;
        try
        {
            using (stream)
                JsonSerializer.Serialize(stream, value);
            File.Move(pending, path, overwrite: true);
            committed = true;
        }
        finally
        {
            if (!committed)
                File.Delete(pending);
        }
    }
}
