using System.Windows;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public partial class CleanupWindow : Window
{
    private readonly (PhotoFile File, PhotoMark Mark)[] photos;
    internal PhotoFile[] Pending { get; private set; } = [];

    internal CleanupWindow((PhotoFile File, PhotoMark Mark)[] photos, bool explicitSelection = false)
    {
        this.photos = photos;
        InitializeComponent();
        if (!explicitSelection)
        {
            Rule.SelectedIndex = 0;
            return;
        }

        Title = "Перемещение выбранных снимков";
        RuleSelection.Visibility = Visibility.Collapsed;
        var kept = photos.Count(photo => photo.Mark.Keep);
        Explanation.Text = kept == 0 ? "Проверьте выбранные снимки перед перемещением." :
            $"В выделении есть кадры с отметкой «Оставить»: {kept}. Эта команда перенесёт в Корзину и их.";
        ShowCandidates(this.photos);
    }

    private void UpdateCandidates(object sender, RoutedEventArgs e)
    {
        var rating = Rule.SelectedIndex;
        Unreviewed.IsEnabled = rating == 0;
        ShowCandidates(photos.Where(photo => CleanupRule.Matches(photo.Mark, rating, Unreviewed.IsChecked == true)).ToArray());
    }

    private void ShowCandidates((PhotoFile File, PhotoMark Mark)[] candidates)
    {
        Pending = candidates.Select(photo => photo.File).ToArray();
        Candidates.ItemsSource = candidates.Select(photo =>
            $"{(photo.Mark.Keep ? "✓ " : "")}{photo.File.DisplayName} · {FileSize.Display(photo.File.Stamp.Length)}").ToArray();
        Summary.Text = $"Снимков: {Pending.Length} · {FileSize.Display(Pending.Sum(photo => photo.Stamp.Length))}";
        ConfirmButton.IsEnabled = Pending.Length > 0;
    }

    private void Confirm(object sender, RoutedEventArgs e) => DialogResult = true;
}
