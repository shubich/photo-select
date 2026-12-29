using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Win32;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public partial class MainWindow : Window
{
    private static readonly string DataDirectory = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PhotoSelect");
    private readonly ReviewStore store = new(Path.Combine(DataDirectory, "Reviews"));
    private readonly SessionStore sessions = new(DataDirectory);
    private readonly SemaphoreSlim decoder = new(1);
    private FolderReview? review;
    private string? folder;
    private CancellationTokenSource? previewLoad;
    private CancellationTokenSource? duplicateSearch;
    private PhotoRow[] allRows = [];
    private PhotoRow[] rows = [];
    private PhotoRow[][] gridRows = [];
    private int gridColumns = 1;
    private PhotoRow? selectedRow;

    public MainWindow() => InitializeComponent();

    private async void RestoreSession(object sender, RoutedEventArgs e)
    {
        Loaded -= RestoreSession;
        await LoadFolderAsync(null);
    }

    private async void OpenFolder(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFolderDialog { Title = "Выберите папку с фотографиями" };
        if (folder is not null)
            dialog.InitialDirectory = folder;
        if (dialog.ShowDialog(this) != true)
            return;

        await LoadFolderAsync(dialog.FolderName);
    }

    private async Task LoadFolderAsync(string? chosenPath)
    {
        SetBusy(true);
        Status.Text = chosenPath is null ? "Открываем последнюю сессию…" : "Читаем папку…";
        try
        {
            var session = chosenPath is null ? await Task.Run(sessions.Read) : null;
            if ((chosenPath ?? session?.Folder) is not { } path)
            {
                Status.Text = "";
                return;
            }
            var (files, saved) = await Task.Run(() => (PhotoFolder.Read(path), store.Open(path)));
            folder = FolderPath.Text = path;
            review = saved;
            SetPreview(false);
            var lastFrame = session is null ? null :
                files.FirstOrDefault(file => file.Name == session.PhotoName && file.Stamp == session.Stamp);
            ShowRows(files.Select(file => new PhotoRow(file, saved.Get(file))).ToArray(), lastFrame?.Path);
            if (lastFrame is not null && session?.Preview == true)
                SetPreview(true);
            Status.Text = $"Снимков: {files.Length} · Enter — превью · Esc — сетка · пробел — оставить · 1–5 — оценка";
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or InvalidDataException)
        {
            var action = chosenPath is null ? "восстановить последнюю сессию" : "открыть папку или прочитать её отметки";
            Status.Text = $"Не удалось {action}: {error.Message}";
        }
        finally
        {
            SetBusy(false);
            if (selectedRow is not null)
                Photos.Focus();
        }
    }

    private void SetBusy(bool busy)
    {
        OpenFolderButton.IsEnabled = Browser.IsEnabled = !busy;
        Filters.IsEnabled = CleanupButton.IsEnabled = ExportMenu.IsEnabled = !busy && allRows.Length > 0;
        FindButton.IsEnabled = !busy && allRows.Length >= 2;
    }

    private void ShowRows(PhotoRow[] photos, string? selectPath = null)
    {
        allRows = photos;
        SlideshowMenu.IsEnabled = allRows.Length > 0;
        ApplyFilters(selectPath);
    }

    private void FilterChanged(object sender, RoutedEventArgs e)
    {
        if (IsLoaded)
            ApplyFilters(selectedRow?.File.Path);
    }

    private bool MatchesFilters(PhotoRow row) =>
        row.File.Name.Contains(NameFilter.Text.Trim(), StringComparison.OrdinalIgnoreCase) &&
        (MarkFilter.SelectedIndex switch
        {
            1 => row.Mark.Keep,
            2 => !row.Mark.Keep,
            >= 3 and <= 8 => row.Mark.Rating == MarkFilter.SelectedIndex - 3,
            _ => true
        });

    private void ApplyFilters(string? selectPath)
    {
        rows = allRows.Where(MatchesFilters).ToArray();
        Photos.ItemsSource = rows;
        RebuildGrid();
        var index = Array.FindIndex(rows, row => row.File.Path == selectPath);
        Photos.SelectedIndex = index >= 0 ? index : rows.Length == 0 ? -1 : 0;
        FilterCount.Text = $"{rows.Length} из {allRows.Length}";
        GridMessage.Text = allRows.Length == 0
            ? "В папке нет снимков поддерживаемых форматов."
            : "Нет снимков, подходящих под фильтры.";
        GridMessage.Visibility = rows.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (rows.Length == 0 && PreviewPane.IsVisible)
            SetPreview(false, focusList: false);
    }

    private void SelectPhoto(object sender, SelectionChangedEventArgs e)
    {
        if (selectedRow is not null)
            selectedRow.IsSelected = false;
        var row = Photos.SelectedItem as PhotoRow;
        selectedRow = row;
        ReviewControls.IsEnabled = ToggleViewButton.IsEnabled = row is not null;
        CompareButton.IsEnabled = row is not null && rows.Length >= 2;
        ExportCurrent.IsEnabled = row is not null;
        SlideshowCurrent.IsEnabled = row is not null;
        PhotoTitle.Text = row?.File.Name ?? "";
        if (row is not null)
        {
            row.IsSelected = true;
            UpdateControls(row);
            ScrollGridToSelection();
        }
        RefreshPreview();
    }

    private void ResizeGrid(object sender, SizeChangedEventArgs e)
    {
        var columns = Math.Max(1, (int)((e.NewSize.Width - SystemParameters.VerticalScrollBarWidth - 6) / 148));
        if (columns == gridColumns)
            return;
        gridColumns = columns;
        RebuildGrid();
        ScrollGridToSelection();
    }

    private void RebuildGrid()
    {
        gridRows = rows.Chunk(gridColumns).ToArray();
        PhotoGrid.ItemsSource = gridRows;
    }

    private void ScrollGridToSelection()
    {
        var index = Photos.SelectedIndex;
        if (PhotoGrid.Visibility == Visibility.Visible && index >= 0 && index / gridColumns < gridRows.Length)
            PhotoGrid.ScrollIntoView(gridRows[index / gridColumns]);
    }

    private void SelectTile(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { DataContext: PhotoRow row })
            SelectRow(row);
    }

    private void OpenTile(object sender, MouseButtonEventArgs e)
    {
        if (e.ChangedButton != MouseButton.Left || sender is not FrameworkElement { DataContext: PhotoRow row })
            return;
        SelectRow(row);
        SetPreview(true);
        e.Handled = true;
    }

    private void SelectRow(PhotoRow row)
    {
        Photos.SelectedItem = row;
        Photos.ScrollIntoView(row);
    }

    private void ToggleView(object sender, RoutedEventArgs e) =>
        SetPreview(PreviewPane.Visibility != Visibility.Visible);

    private void Compare(object sender, RoutedEventArgs e)
    {
        if (Photos.SelectedIndex < 0 || rows.Length < 2)
            return;
        var photos = new PhotoComparison(rows.Select(row => row.File).ToArray(), Photos.SelectedIndex);
        new ComparisonWindow(photos) { Owner = this }.ShowDialog();
    }

    private void Slideshow(object sender, RoutedEventArgs e)
    {
        var current = sender is MenuItem { Tag: "current" };
        var frames = (current ? rows : allRows).Select(row => row.File).ToArray();
        if (frames.Length > 0)
            new SlideshowWindow(frames, current ? Math.Max(0, Photos.SelectedIndex) : 0) { Owner = this }.ShowDialog();
    }

    private async void Cleanup(object sender, RoutedEventArgs e)
    {
        if (folder is not { } path || review is not { } saved)
            return;
        var dialog = new CleanupWindow(allRows.Select(row => (row.File, row.Mark)).ToArray()) { Owner = this };
        if (dialog.ShowDialog() != true)
            return;

        var selection = Photos.SelectedIndex;
        var moved = new HashSet<string>(StringComparer.Ordinal);
        var errors = new List<string>();
        var canceled = false;
        SetBusy(true);
        previewLoad?.Cancel();
        try
        {
            var owner = new WindowInteropHelper(this).Handle;
            foreach (var photo in dialog.Pending)
            {
                try
                {
                    if (!RecycleBin.Move(photo, owner))
                    {
                        canceled = true;
                        break;
                    }
                    moved.Add(photo.Path);
                }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException or COMException)
                {
                    errors.Add($"{photo.Name}: {error.Message}");
                }
            }

            var nextPath = rows.Skip(Math.Max(0, selection)).Concat(rows.Take(Math.Max(0, selection)).Reverse())
                .FirstOrDefault(row => !moved.Contains(row.File.Path))?.File.Path;
            try
            {
                var files = await Task.Run(() => PhotoFolder.Read(path));
                ShowRows(files.Select(file => new PhotoRow(file, saved.Get(file))).ToArray(), nextPath);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                ShowRows(allRows.Where(row => !moved.Contains(row.File.Path)).ToArray(), nextPath);
                errors.Add($"Не удалось обновить папку: {error.Message}");
            }

            var size = FileSize.Display(dialog.Pending.Where(photo => moved.Contains(photo.Path)).Sum(photo => photo.Stamp.Length));
            Status.Text = $"Перемещено в Корзину: {moved.Count} · {size}" + (canceled ? " · Операция отменена" : "");
            if (errors.Count > 0)
            {
                Status.Text += $" · Ошибок: {errors.Count}";
                ShowFileErrors(errors, "Не удалось завершить очистку");
            }
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async void Export(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuItem item || folder is not { } source)
            return;
        PhotoFile[] photos = item.Tag switch
        {
            "current" => selectedRow is { } row ? [row.File] : [],
            "kept" => allRows.Where(row => row.Mark.Keep).Select(row => row.File).ToArray(),
            _ => allRows.Select(row => row.File).ToArray()
        };
        if (photos.Length == 0)
        {
            Status.Text = "Нет снимков для экспорта.";
            return;
        }

        var dialog = new OpenFolderDialog { Title = $"Куда сохранить копии? Снимков: {photos.Length}" };
        if (dialog.ShowDialog(this) != true)
            return;
        var target = dialog.FolderName;
        if (string.Equals(Path.TrimEndingDirectorySeparator(source), Path.TrimEndingDirectorySeparator(target),
                          StringComparison.OrdinalIgnoreCase))
        {
            Status.Text = "Для копий выберите другую папку.";
            return;
        }

        SetBusy(true);
        Status.Text = $"Копируем снимки: {photos.Length}…";
        try
        {
            var errors = await Task.Run(() =>
            {
                var failures = new List<string>();
                foreach (var photo in photos)
                    try
                    {
                        OriginalExport.Copy(photo, target);
                    }
                    catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                    {
                        failures.Add($"{photo.Name}: {error.Message}");
                    }
                return failures;
            });
            Status.Text = $"Скопировано: {photos.Length - errors.Count} из {photos.Length}";
            if (errors.Count > 0)
                ShowFileErrors(errors, "Не удалось завершить экспорт");
        }
        finally
        {
            SetBusy(false);
        }
    }

    private void ShowFileErrors(IReadOnlyList<string> errors, string title)
    {
        var details = string.Join("\n", errors.Take(10));
        if (errors.Count > 10)
            details += $"\n… ещё ошибок: {errors.Count - 10}";
        MessageBox.Show(this, details, title, MessageBoxButton.OK, MessageBoxImage.Warning);
    }

    private void OpenSearch(object sender, RoutedEventArgs e)
    {
        if (duplicateSearch is not null)
        {
            duplicateSearch.Cancel();
            FindButton.IsEnabled = false;
            return;
        }
        FindButton.ContextMenu.PlacementTarget = FindButton;
        FindButton.ContextMenu.IsOpen = true;
    }

    private async void FindMatches(object sender, RoutedEventArgs e)
    {
        if (duplicateSearch is not null || !FindButton.IsEnabled)
            return;

        var similar = sender is MenuItem { Tag: "similar" };
        var title = similar ? "Похожие кадры" : "Точные дубликаты";
        using var request = new CancellationTokenSource();
        duplicateSearch = request;
        SetBusy(true);
        FindButton.Content = "Отменить поиск";
        FindButton.IsEnabled = true;
        Status.Text = $"Поиск: {title.ToLower(CultureInfo.CurrentCulture)}…";
        try
        {
            var photos = allRows.Select(row => (row.File, row.Mark)).ToArray();
            var result = similar
                ? await Task.Run(() => VisualPhotoSearch.Find(photos, request.Token), request.Token)
                : await Task.Run(() => ExactDuplicates.FindAsync(photos, request.Token), request.Token);
            request.Token.ThrowIfCancellationRequested();
            FindButton.IsEnabled = false;
            Status.Text = result.Groups.Length == 0
                ? $"{title}: ничего не найдено."
                : $"{title}: групп — {result.Groups.Length}";
            if (result.Errors.Length > 0)
            {
                Status.Text += $" · Пропущено: {result.Errors.Length}";
                ShowFileErrors(result.Errors, "Некоторые файлы не удалось проверить");
            }
            if (result.Groups.Length > 0)
                new DuplicatesWindow(result.Groups, title, similar) { Owner = this }.ShowDialog();
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested)
        {
            Status.Text = "Поиск отменён.";
        }
        finally
        {
            duplicateSearch = null;
            FindButton.Content = "Поиск…";
            SetBusy(false);
        }
    }

    private void SetPreview(bool visible, bool focusList = true)
    {
        PreviewPane.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        PhotoGrid.Visibility = visible ? Visibility.Collapsed : Visibility.Visible;
        ToggleViewButton.Content = visible ? "К миниатюрам" : "Открыть превью";
        RefreshPreview();
        if (!visible)
            ScrollGridToSelection();
        if (focusList)
            Photos.Focus();
    }

    private async void RefreshPreview()
    {
        previewLoad?.Cancel();
        Preview.Source = null;
        var row = PreviewPane.Visibility == Visibility.Visible ? selectedRow : null;
        PreviewMessage.Text = row is null ? "" : "Открываем снимок…";
        if (row is null)
            return;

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
                _ = Dispatcher.InvokeAsync(() =>
                {
                    if (Preview.IsVisible && Preview.Source == image && selectedRow == row && !row.Mark.Reviewed)
                        SaveMark(row, row.Mark with { Reviewed = true }, automatic: true);
                }, DispatcherPriority.Background);
            }
            finally
            {
                decoder.Release();
            }
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested)
        {
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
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
        duplicateSearch?.Cancel();
        base.OnClosed(e);
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        base.OnClosing(e);
        if (e.Cancel || folder is not { } path)
            return;
        try
        {
            sessions.Save(new ReviewSession(path, selectedRow?.File.Name, selectedRow?.File.Stamp, PreviewPane.IsVisible));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show(this, $"Не удалось сохранить последнюю сессию: {error.Message}",
                "Фотоотбор", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private void HandleKey(object sender, KeyEventArgs e)
    {
        if (!Browser.IsEnabled || Photos.SelectedItem is not PhotoRow || Keyboard.Modifiers != ModifierKeys.None ||
            Keyboard.FocusedElement is TextBox || Filters.IsKeyboardFocusWithin)
            return;

        switch (e.Key)
        {
            case Key.Left: Step(-1); break;
            case Key.Right: Step(1); break;
            case Key.Up when PhotoGrid.IsVisible: Step(-gridColumns); break;
            case Key.Down when PhotoGrid.IsVisible: Step(gridColumns); break;
            case Key.Enter when Keyboard.FocusedElement is not Button { DataContext: not PhotoRow }:
                if (!e.IsRepeat && !PreviewPane.IsVisible) SetPreview(true);
                break;
            case Key.Escape when PreviewPane.IsVisible:
                SetPreview(false);
                break;
            case Key.Space when Keyboard.FocusedElement is not Button { DataContext: not PhotoRow }:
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
        SaveMark(row, change(row.Mark));
    }

    private void SaveMark(PhotoRow row, PhotoMark mark, bool automatic = false)
    {
        if (review is null)
            return;
        try
        {
            review.Save(row.File, mark);
            row.Mark = mark;
            UpdateControls(row);
            if (!automatic && !MatchesFilters(row))
            {
                var index = Photos.SelectedIndex;
                var nextPath = rows.Skip(index + 1).FirstOrDefault()?.File.Path
                    ?? rows.Take(index).LastOrDefault()?.File.Path;
                ApplyFilters(nextPath);
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            var message = $"Не удалось сохранить отметку: {error.Message}";
            if (automatic)
                Status.Text = message;
            else
                MessageBox.Show(this, message, "Фотоотбор", MessageBoxButton.OK, MessageBoxImage.Error);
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
        private bool selected;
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
        public bool IsSelected
        {
            get => selected;
            set
            {
                selected = value;
                PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(IsSelected)));
            }
        }
        public string Badge =>
            (Mark.Keep ? "✓ " : "") + (Mark.Rating == 0 ? "" : $"{Mark.Rating} ★ ") + (Mark.Reviewed ? "" : "•");
        public event PropertyChangedEventHandler? PropertyChanged;
    }
}
