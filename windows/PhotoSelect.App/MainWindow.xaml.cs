using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Microsoft.Win32;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public partial class MainWindow : Window
{
    private readonly ReviewStore store = new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PhotoSelect", "Reviews"));
    private readonly SemaphoreSlim decoder = new(1);
    private FolderReview? review;
    private string? folder;
    private CancellationTokenSource? previewLoad;

    public MainWindow() => InitializeComponent();

    private async void OpenFolder(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFolderDialog { Title = "Выберите папку с фотографиями" };
        if (folder is not null)
            dialog.InitialDirectory = folder;
        if (dialog.ShowDialog(this) != true)
            return;

        OpenFolderButton.IsEnabled = Browser.IsEnabled = false;
        Status.Text = "Читаем папку…";
        try
        {
            var path = dialog.FolderName;
            var (files, saved) = await Task.Run(() => (PhotoFolder.Read(path), store.Open(path)));
            folder = FolderPath.Text = path;
            review = saved;
            Photos.ItemsSource = files.Select(file => new PhotoRow(file, saved.Get(file))).ToArray();
            Photos.SelectedIndex = files.Length == 0 ? -1 : 0;
            if (files.Length == 0)
                PreviewMessage.Text = "В папке нет снимков поддерживаемых форматов.";
            Status.Text = $"Снимков: {files.Length} · ←/→ листать · пробел — оставить · 1–5 — оценка · 0 — снять";
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or InvalidDataException)
        {
            Status.Text = $"Не удалось открыть папку или прочитать её отметки: {error.Message}";
        }
        finally
        {
            OpenFolderButton.IsEnabled = Browser.IsEnabled = true;
        }
    }

    private async void SelectPhoto(object sender, SelectionChangedEventArgs e)
    {
        previewLoad?.Cancel();
        Preview.Source = null;
        var row = Photos.SelectedItem as PhotoRow;
        ReviewControls.IsEnabled = row is not null;
        PhotoTitle.Text = row?.File.Name ?? "";
        PreviewMessage.Text = row is null ? "" : "Открываем снимок…";
        if (row is null)
            return;

        UpdateControls(row);
        using var request = new CancellationTokenSource();
        previewLoad = request;
        try
        {
            await decoder.WaitAsync(request.Token);
            try
            {
                var image = await Task.Run(() => PreviewImage.Read(row.File.Path), request.Token);
                request.Token.ThrowIfCancellationRequested();
                Preview.Source = image;
                PreviewMessage.Text = "";
            }
            finally
            {
                decoder.Release();
            }
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested)
        {
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or
                                      FormatException or NotSupportedException or System.Runtime.InteropServices.COMException)
        {
            if (!request.IsCancellationRequested)
                PreviewMessage.Text = $"Не удалось показать «{row.File.Name}».\n{error.Message}";
        }
        finally
        {
            if (previewLoad == request)
                previewLoad = null;
        }
    }

    protected override void OnClosed(EventArgs e)
    {
        previewLoad?.Cancel();
        base.OnClosed(e);
    }

    private void HandleKey(object sender, KeyEventArgs e)
    {
        if (!Browser.IsEnabled || Photos.SelectedItem is not PhotoRow || Keyboard.Modifiers != ModifierKeys.None)
            return;

        switch (e.Key)
        {
            case Key.Left: Step(-1); break;
            case Key.Right: Step(1); break;
            case Key.Space when Keyboard.FocusedElement is not Button:
                if (!e.IsRepeat) ToggleKeep();
                break;
            case >= Key.D0 and <= Key.D5:
                if (!e.IsRepeat) ChangeMark(mark => mark with { Rating = e.Key - Key.D0 });
                break;
            case >= Key.NumPad0 and <= Key.NumPad5:
                if (!e.IsRepeat) ChangeMark(mark => mark with { Rating = e.Key - Key.NumPad0 });
                break;
            default: return;
        }
        e.Handled = true;
    }

    private void Previous(object sender, RoutedEventArgs e) => Step(-1);
    private void Next(object sender, RoutedEventArgs e) => Step(1);

    private void Step(int delta)
    {
        var target = Photos.SelectedIndex + delta;
        if (target < 0 || target >= Photos.Items.Count)
            return;
        Photos.SelectedIndex = target;
        Photos.ScrollIntoView(Photos.SelectedItem);
    }

    private void ToggleKeep(object sender, RoutedEventArgs e) => ToggleKeep();
    private void ToggleKeep() => ChangeMark(mark => mark with { Keep = !mark.Keep });

    private void SetRating(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string tag } &&
            int.TryParse(tag, CultureInfo.InvariantCulture, out var rating))
            ChangeMark(mark => mark with { Rating = rating });
    }

    private void ChangeMark(Func<PhotoMark, PhotoMark> change)
    {
        if (review is null || Photos.SelectedItem is not PhotoRow row)
            return;
        var mark = change(row.Mark);
        try
        {
            review.Save(row.File, mark);
            row.Mark = mark;
            UpdateControls(row);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show(this, $"Не удалось сохранить отметку: {error.Message}", "Фотоотбор",
                MessageBoxButton.OK, MessageBoxImage.Error);
        }
    }

    private void UpdateControls(PhotoRow row)
    {
        KeepButton.Content = row.Mark.Keep ? "Снять «Оставить»" : "Оставить";
        RatingText.Text = row.Mark.Rating == 0 ? "Без оценки" : $"Оценка: {row.Mark.Rating} ★";
    }

    private sealed class PhotoRow(PhotoFile file, PhotoMark mark) : INotifyPropertyChanged
    {
        private PhotoMark current = mark;
        public PhotoFile File { get; } = file;
        public PhotoMark Mark
        {
            get => current;
            set
            {
                current = value;
                PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Badge)));
            }
        }
        public string Badge => (Mark.Keep ? "✓ " : "") + (Mark.Rating == 0 ? "" : $"{Mark.Rating} ★");
        public event PropertyChangedEventHandler? PropertyChanged;
    }
}
