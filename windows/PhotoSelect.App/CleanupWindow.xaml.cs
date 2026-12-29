using System.Windows;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public partial class CleanupWindow : Window
{
    private readonly (PhotoFile File, PhotoMark Mark)[] photos;
    internal PhotoFile[] Pending { get; private set; } = [];

    internal CleanupWindow((PhotoFile, PhotoMark)[] photos)
    {
        this.photos = photos;
        InitializeComponent();
        Rule.SelectedIndex = 0;
    }

    private void UpdateCandidates(object sender, RoutedEventArgs e)
    {
        var rating = Rule.SelectedIndex;
        Unreviewed.IsEnabled = rating == 0;
        Pending = photos.Where(photo => CleanupRule.Matches(photo.Mark, rating, Unreviewed.IsChecked == true))
            .Select(photo => photo.File).ToArray();
        Candidates.ItemsSource = Pending.Select(photo => $"{photo.Name} · {FileSize.Display(photo.Stamp.Length)}").ToArray();
        Summary.Text = $"Снимков: {Pending.Length} · {FileSize.Display(Pending.Sum(photo => photo.Stamp.Length))}";
        ConfirmButton.IsEnabled = Pending.Length > 0;
    }

    private void Confirm(object sender, RoutedEventArgs e) => DialogResult = true;
}
