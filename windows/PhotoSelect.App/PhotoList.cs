using System.Collections;
using System.Windows.Controls;

namespace PhotoSelect.App;

public sealed class PhotoList : ListBox
{
    internal void ReplaceSelection(IEnumerable items) => SetSelectedItems(items);
}
