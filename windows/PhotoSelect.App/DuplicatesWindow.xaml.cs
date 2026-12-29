using System.Windows;
using System.Windows.Controls;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public partial class DuplicatesWindow : Window
{
    private readonly PhotoFile[][] groups;

    internal DuplicatesWindow(PhotoFile[][] groups, string title, bool similar)
    {
        this.groups = groups;
        InitializeComponent();
        Title = title;
        if (similar)
            Explanation.Text = "Проверьте кадры в сравнении: визуальное совпадение приблизительное. " + Explanation.Text;
        Groups.ItemsSource = groups.Select((group, index) => $"Группа {index + 1} · {group.Length}").ToArray();
        Groups.SelectedIndex = 0;
    }

    private void SelectGroup(object sender, SelectionChangedEventArgs e)
    {
        if (Groups.SelectedIndex < 0)
            return;
        Frames.ItemsSource = groups[Groups.SelectedIndex].Select((file, index) =>
            $"{(index == 0 ? "★ " : "")}{file.DisplayName} · {FileSize.Display(file.Stamp.Length)}").ToArray();
    }

    private void Compare(object sender, RoutedEventArgs e)
    {
        if (Groups.SelectedIndex >= 0)
        {
            var photos = new PhotoComparison(groups[Groups.SelectedIndex], 0, Math.Max(1, Frames.SelectedIndex));
            new ComparisonWindow(photos) { Owner = this }.ShowDialog();
        }
    }
}
