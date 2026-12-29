using System.IO;
using System.Runtime.InteropServices;
using PhotoSelect.Core;

namespace PhotoSelect.App;

internal static class RecycleBin
{
    private const uint RecycleOnDelete = 0x00080000;
    private const uint WantPermanentDeleteWarning = 0x00004000;
    private const uint AddUndoRecord = 0x20000000;
    private static readonly Guid ShellItemId = new("43826D1E-E718-42EE-BC55-A1E261C37BFE");

    public static bool Move(PhotoFile photo, nint owner)
    {
        var root = Path.GetPathRoot(photo.Path);
        if (root is null || new DriveInfo(root).DriveType != DriveType.Fixed)
            throw new IOException("Перенос доступен только на локальных стационарных дисках.");

        for (var directory = new FileInfo(photo.Path).Directory; directory is not null; directory = directory.Parent)
            if ((File.GetAttributes(directory.FullName) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Перенос из папок-ссылок не поддерживается.");

        if (!PhotoFolder.IsUnchanged(photo))
            throw new IOException("Снимок изменился или исчез после открытия папки.");

        var operation = (IFileOperation)new FileOperation();
        try
        {
            // Never suppress confirmation: the Shell must warn if recycling is unavailable.
            operation.SetOperationFlags(RecycleOnDelete | WantPermanentDeleteWarning | AddUndoRecord);
            operation.SetOwnerWindow(owner);
            Marshal.ThrowExceptionForHR(SHCreateItemFromParsingName(photo.Path, 0, ShellItemId, out var item));
            try
            {
                operation.DeleteItem(item, 0);
                operation.PerformOperations();
                operation.GetAnyOperationsAborted(out var aborted);
                if (aborted)
                    return false;
                try
                {
                    _ = File.GetAttributes(photo.Path);
                    throw new IOException("Windows не переместила снимок.");
                }
                catch (FileNotFoundException)
                {
                    return true;
                }
            }
            finally
            {
                Marshal.Release(item);
            }
        }
        finally
        {
            Marshal.ReleaseComObject(operation);
        }
    }

    [DllImport("shell32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern int SHCreateItemFromParsingName(string path, nint bindContext, in Guid iid, out nint item);

    [ComImport, Guid("3AD05575-8857-4850-9277-11B85BDB8E09")]
    private class FileOperation;

    [ComImport, Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileOperation
    {
        // Unused methods reserve their slots in the native interface.
        void Advise();
        void Unadvise();
        void SetOperationFlags(uint flags);
        void SetProgressMessage();
        void SetProgressDialog();
        void SetProperties();
        void SetOwnerWindow(nint owner);
        void ApplyPropertiesToItem();
        void ApplyPropertiesToItems();
        void RenameItem();
        void RenameItems();
        void MoveItem();
        void MoveItems();
        void CopyItem();
        void CopyItems();
        void DeleteItem(nint item, nint progressSink);
        void DeleteItems();
        void NewItem();
        void PerformOperations();
        void GetAnyOperationsAborted([MarshalAs(UnmanagedType.Bool)] out bool aborted);
    }
}
