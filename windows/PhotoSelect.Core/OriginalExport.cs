namespace PhotoSelect.Core;

public static class OriginalExport
{
    public static string Copy(PhotoFile photo, string destination)
    {
        if (!PhotoFolder.IsUnchanged(photo))
            throw new IOException("Снимок изменился или исчез после открытия папки.");

        var temporary = Path.Combine(destination, Path.GetRandomFileName());
        var pending = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        var committed = false;
        try
        {
            using (pending)
            using (var source = File.OpenRead(photo.Path))
                source.CopyTo(pending);

            if (!PhotoFolder.IsUnchanged(photo))
                throw new IOException("Снимок изменился во время копирования.");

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
