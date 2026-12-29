using System.Runtime.InteropServices;

namespace PhotoSelect.App;

internal static class Explorer
{
    public static void SelectFile(string path)
    {
        Marshal.ThrowExceptionForHR(SHParseDisplayName(path, 0, out var item, 0, out _));
        try
        {
            Marshal.ThrowExceptionForHR(SHOpenFolderAndSelectItems(item, 0, 0, 0));
        }
        finally
        {
            Marshal.FreeCoTaskMem(item);
        }
    }

    [DllImport("shell32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern int SHParseDisplayName(string path, nint bindContext, out nint item,
        uint attributeMask, out uint attributes);

    [DllImport("shell32.dll", ExactSpelling = true)]
    private static extern int SHOpenFolderAndSelectItems(nint folderOrItem, uint count, nint items, uint flags);
}
