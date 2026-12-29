namespace PhotoSelect.App;

internal static class FileSize
{
    public static string Display(long bytes)
    {
        if (bytes < 1_000)
            return $"{bytes:N0} байт";
        if (bytes < 1_000_000)
            return $"{bytes / 1_000d:0.##} КБ";
        if (bytes < 1_000_000_000)
            return $"{bytes / 1_000_000d:0.##} МБ";
        return $"{bytes / 1_000_000_000d:0.##} ГБ";
    }
}
