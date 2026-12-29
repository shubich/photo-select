namespace PhotoSelect.Core;

public static class OriginalExport
{
    public static string Copy(PhotoFile photo, string destination) =>
        Write(photo, destination, output =>
        {
            using var source = File.OpenRead(photo.Path);
            source.CopyTo(output);
        }, smallerOnly: false)!;

    public static string? CopyIfSmaller(PhotoFile photo, string destination, Action<Stream> encode) =>
        Write(photo, destination, encode, smallerOnly: true);

    private static string? Write(PhotoFile photo, string destination, Action<Stream> write, bool smallerOnly)
    {
        if (!PhotoFolder.IsUnchanged(photo))
            throw new IOException("Снимок изменился или исчез после открытия папки.");

        var temporary = Path.Combine(destination, Path.GetRandomFileName());
        var pending = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        var committed = false;
        try
        {
            long size;
            using (pending)
            {
                write(pending);
                size = pending.Length;
            }

            if (!PhotoFolder.IsUnchanged(photo))
                throw new IOException("Снимок изменился во время копирования.");
            if (size == 0 && (smallerOnly || photo.Stamp.Length > 0))
                throw new IOException("Не удалось создать непустую копию снимка.");
            if (smallerOnly && size >= photo.Stamp.Length)
                return null;

            var stem = Path.GetFileNameWithoutExtension(photo.Name);
            var extension = Path.GetExtension(photo.Name);
            for (var suffix = 1; ; suffix++)
            {
                var name = suffix == 1 ? photo.Name : $"{stem}_{suffix}{extension}";
                var target = Path.Combine(destination, name);
                try
                {
                    File.Move(temporary, target, overwrite: false);
                    committed = true;
                    return target;
                }
                catch (IOException) when (File.Exists(target) || Directory.Exists(target))
                {
                }
            }
        }
        finally
        {
            if (!committed)
                File.Delete(temporary);
        }
    }
}
