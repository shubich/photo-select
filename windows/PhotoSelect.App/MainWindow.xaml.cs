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
    private PhotoRow? rangeAnchor;
    private bool includeSubfolders;
    private (WindowStyle Style, ResizeMode Resize, WindowState State, bool Preview)? windowed;

    private int ActiveIndex => Array.IndexOf(rows, selectedRow);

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
            var recursive = session?.IncludeSubfolders ?? includeSubfolders;
            var (files, saved) = await Task.Run(() => (PhotoFolder.Read(path, recursive), store.Open(path)));
            includeSubfolders = recursive;
            Subfolders.IsChecked = recursive;
            folder = FolderPath.Text = path;
            review = saved;
            SetPreview(false);
            var lastFrame = session is null ? null :
                files.FirstOrDefault(file => file.DisplayName == session.PhotoName && file.Stamp == session.Stamp);
            ShowRows(files.Select(file => new PhotoRow(file, saved.Get(file))).ToArray(), lastFrame?.Path);
            if (lastFrame is not null && session?.Preview == true)
                SetPreview(true);
            ShowFolderStatus(files.Length);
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

    private void ShowFolderStatus(int count) =>
        Status.Text = $"Снимков: {count} · Enter — превью · Esc — сетка · пробел — оставить · 1–5 — оценка";

    private async void ChangeSubfolders(object sender, RoutedEventArgs e)
    {
        if (!Browser.IsEnabled || folder is not { } path || review is not { } saved)
            return;
        var recursive = Subfolders.IsChecked == true;
        SetBusy(true);
        Status.Text = "Читаем папку…";
        try
        {
            var files = await Task.Run(() => PhotoFolder.Read(path, recursive));
            includeSubfolders = recursive;
            ShowRows(files.Select(file => new PhotoRow(file, saved.Get(file))).ToArray(), selectedRow?.File.Path);
            ShowFolderStatus(files.Length);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Subfolders.IsChecked = includeSubfolders;
            Status.Text = $"Не удалось обновить список снимков: {error.Message}";
        }
        finally
        {
            SetBusy(false);
        }
    }

    private void SetBusy(bool busy)
    {
        OpenFolderButton.IsEnabled = Browser.IsEnabled = !busy;
        Filters.IsEnabled = !busy && folder is not null;
        CleanupButton.IsEnabled = ExportMenu.IsEnabled = !busy && allRows.Length > 0;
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
            ApplyFilters(selectedRow?.File.Path, keepSelection: true);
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

    private void ApplyFilters(string? selectPath, bool keepSelection = false)
    {
        var selected = keepSelection ? Photos.SelectedItems.Cast<PhotoRow>().ToHashSet() : [];
        rows = allRows.Where(MatchesFilters).ToArray();
        Photos.ItemsSource = rows;
        RebuildGrid();
        var surviving = rows.Where(selected.Contains).ToArray();
        var preferred = rows.FirstOrDefault(row => row.File.Path == selectPath);
        if (surviving.Length > 0)
        {
            Photos.ReplaceSelection(surviving);
            SetActive(preferred is not null && selected.Contains(preferred) ? preferred : surviving[0]);
        }
        else if ((preferred ?? rows.FirstOrDefault()) is { } first)
            SelectRow(first, ModifierKeys.None);
        rangeAnchor = selectedRow;
        UpdateFilterCount();
        GridMessage.Text = allRows.Length == 0
            ? "В папке нет снимков поддерживаемых форматов."
            : "Нет снимков, подходящих под фильтры.";
        GridMessage.Visibility = rows.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (rows.Length == 0 && windowed is not null)
            ExitFullScreen();
        if (rows.Length == 0 && PreviewPane.IsVisible)
            SetPreview(false, focusList: false);
    }

    private void SelectPhoto(object sender, SelectionChangedEventArgs e)
    {
        foreach (PhotoRow removed in e.RemovedItems)
            removed.IsSelected = false;
        foreach (PhotoRow added in e.AddedItems)
            added.IsSelected = true;
        var row = e.AddedItems.Cast<PhotoRow>().LastOrDefault()
            ?? (selectedRow is { IsSelected: true } ? selectedRow : Photos.SelectedItem as PhotoRow);
        if (!Keyboard.Modifiers.HasFlag(ModifierKeys.Shift))
            rangeAnchor = row;
        SetActive(row);
    }

    private void SetActive(PhotoRow? row)
    {
        var changed = selectedRow != row;
        selectedRow = row;
        ReviewControls.IsEnabled = ToggleViewButton.IsEnabled = FullScreenButton.IsEnabled = row is not null;
        CompareButton.IsEnabled = row is not null && rows.Length >= 2;
        ExportCurrent.IsEnabled = CompressCurrent.IsEnabled = ConvertCurrent.IsEnabled = row is not null;
        SlideshowCurrent.IsEnabled = row is not null;
        SlideshowSelected.IsEnabled = row is not null;
        PhotoTitle.Text = row?.File.DisplayName ?? "";
        if (row is not null)
        {
            UpdateControls(row);
            ScrollGridToSelection();
        }
        UpdateFilterCount();
        if (changed)
            RefreshPreview();
    }

    private void UpdateFilterCount() =>
        FilterCount.Text = $"{rows.Length} из {allRows.Length}" +
            (Photos.SelectedItems.Count > 1 ? $" · Выбрано: {Photos.SelectedItems.Count}" : "");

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
        var index = ActiveIndex;
        if (PhotoGrid.Visibility == Visibility.Visible && index >= 0 && index / gridColumns < gridRows.Length)
            PhotoGrid.ScrollIntoView(gridRows[index / gridColumns]);
    }

    private void SelectTile(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { DataContext: PhotoRow row })
            SelectRow(row, Keyboard.Modifiers);
    }

    private void OpenTile(object sender, MouseButtonEventArgs e)
    {
        if (e.ChangedButton != MouseButton.Left || Keyboard.Modifiers != ModifierKeys.None ||
            sender is not FrameworkElement { DataContext: PhotoRow row })
            return;
        SelectRow(row, ModifierKeys.None);
        SetPreview(true);
        e.Handled = true;
    }

    private void SelectForMenu(object sender, MouseButtonEventArgs e)
    {
        if (sender is FrameworkElement { DataContext: PhotoRow { IsSelected: false } row })
            SelectRow(row, ModifierKeys.None);
    }

    private void OpenReviewMenu(object sender, ContextMenuEventArgs e) => e.Handled = selectedRow is null;

    private void SelectRow(PhotoRow row, ModifierKeys modifiers)
    {
        var anchor = Array.IndexOf(rows, rangeAnchor);
        var index = Array.IndexOf(rows, row);
        if (index < 0)
            return;
        if (modifiers.HasFlag(ModifierKeys.Shift) && anchor >= 0)
        {
            var range = rows[Math.Min(anchor, index)..(Math.Max(anchor, index) + 1)];
            Photos.ReplaceSelection(modifiers.HasFlag(ModifierKeys.Control)
                ? Photos.SelectedItems.Cast<PhotoRow>().Union(range).ToArray() : range);
            SetActive(row);
        }
        else if (modifiers.HasFlag(ModifierKeys.Control))
        {
            if (row.IsSelected)
                Photos.SelectedItems.Remove(row);
            else
                Photos.SelectedItems.Add(row);
            rangeAnchor = row;
        }
        else
        {
            Photos.ReplaceSelection(new[] { row });
            rangeAnchor = row;
            SetActive(row);
        }
        if (selectedRow is not null)
            Photos.ScrollIntoView(selectedRow);
    }

    private PhotoRow[] SelectedRows() => rows.Where(row => row.IsSelected).ToArray();

    private PhotoRow[] ReviewRows() => windowed is not null && selectedRow is { } active ? [active] : SelectedRows();

    private void ToggleView(object sender, RoutedEventArgs e) =>
        SetPreview(PreviewPane.Visibility != Visibility.Visible);

    private void ToggleFullScreen(object sender, RoutedEventArgs e) => ToggleFullScreen();

    private void ToggleFullScreen()
    {
        if (windowed is not null)
        {
            ExitFullScreen();
            return;
        }
        if (selectedRow is null)
            return;

        windowed = (WindowStyle, ResizeMode, WindowState, PreviewPane.IsVisible);
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        WindowState = WindowState.Maximized;
        FolderToolbar.Visibility = Filters.Visibility = Photos.Visibility = ToggleViewButton.Visibility = Visibility.Collapsed;
        ListColumn.Width = new GridLength(0);
        Viewer.Margin = WindowContent.Margin = new Thickness(0);
        FullScreenButton.Content = "Выйти из полного экрана";
        if (!PreviewPane.IsVisible)
            SetPreview(true, focusList: false);
        UpdateControls(selectedRow);
        Preview.Focus();
    }

    private void ExitFullScreen()
    {
        if (windowed is not { } previous)
            return;
        windowed = null;
        if (WindowState != previous.State)
            WindowState = previous.State;
        WindowStyle = previous.Style;
        ResizeMode = previous.Resize;
        FolderToolbar.Visibility = Filters.Visibility = Photos.Visibility = ToggleViewButton.Visibility =
            ViewerToolbar.Visibility = ReviewControls.Visibility = Visibility.Visible;
        ListColumn.Width = new GridLength(245);
        Viewer.Margin = new Thickness(12, 0, 0, 0);
        WindowContent.Margin = new Thickness(16);
        FullScreenButton.Content = "На весь экран";
        if (PreviewPane.IsVisible != (previous.Preview && selectedRow is not null))
            SetPreview(previous.Preview && selectedRow is not null);
        if (selectedRow is { } row)
            UpdateControls(row);
        Photos.Focus();
    }

    private void Compare(object sender, RoutedEventArgs e)
    {
        if (selectedRow is null || rows.Length < 2)
            return;
        var selected = SelectedRows();
        var frames = selected.Length >= 2 ? selected : rows;
        var photos = new PhotoComparison(frames.Select(row => row.File).ToArray(), Array.IndexOf(frames, selectedRow));
        new ComparisonWindow(photos) { Owner = this }.ShowDialog();
    }

    private void Slideshow(object sender, RoutedEventArgs e)
    {
        var scope = (sender as MenuItem)?.Tag;
        var photos = scope switch { "current" => rows, "selected" => SelectedRows(), _ => allRows };
        var frames = photos.Select(row => row.File).ToArray();
        if (frames.Length > 0)
            new SlideshowWindow(frames, scope is "current" ? Math.Max(0, ActiveIndex) : 0) { Owner = this }.ShowDialog();
    }

    private async void Cleanup(object sender, RoutedEventArgs e) => await ConfirmRecycle(allRows, explicitSelection: false);

    private async void RecycleSelected(object sender, RoutedEventArgs e) =>
        await ConfirmRecycle(ReviewRows(), explicitSelection: true);

    private async Task ConfirmRecycle(PhotoRow[] candidates, bool explicitSelection)
    {
        if (folder is not { } path || review is not { } saved || candidates.Length == 0 || !Browser.IsEnabled)
            return;
        var dialog = new CleanupWindow(candidates.Select(row => (row.File, row.Mark)).ToArray(), explicitSelection)
            { Owner = this };
        if (dialog.ShowDialog() != true)
            return;

        var selection = ActiveIndex;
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
                    errors.Add($"{photo.DisplayName}: {error.Message}");
                }
            }

            var nextPath = rows.Skip(Math.Max(0, selection)).Concat(rows.Take(Math.Max(0, selection)).Reverse())
                .FirstOrDefault(row => !moved.Contains(row.File.Path))?.File.Path;
            try
            {
                var recursive = includeSubfolders;
                var files = await Task.Run(() => PhotoFolder.Read(path, recursive));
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

    private PhotoFile? SingleFileForAction()
    {
        var selection = ReviewRows();
        if (selection.Length == 1)
            return selection[0].File;
        Status.Text = "Для этой команды выберите один снимок.";
        return null;
    }

    private async void ShowFileInfo(object sender, RoutedEventArgs e)
    {
        if (SingleFileForAction() is not { } photo)
            return;
        SetBusy(true);
        try
        {
            var (width, height) = await Task.Run(() =>
            {
                if (!PhotoFolder.IsUnchanged(photo))
                    throw new IOException("Снимок изменился или исчез после открытия папки.");
                return PreviewImage.ReadDimensions(photo.Path);
            });
            var written = new DateTime(photo.Stamp.WrittenUtcTicks, DateTimeKind.Utc).ToLocalTime();
            MessageBox.Show(this,
                $"{photo.Path}\n\nРазрешение: {width} × {height}\n" +
                $"Размер: {FileSize.Display(photo.Stamp.Length)}\nИзменён: {written:g}",
                "Сведения о файле", MessageBoxButton.OK, MessageBoxImage.Information);
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
        {
            ShowFileErrors([$"{photo.DisplayName}: {error.Message}"], "Не удалось прочитать сведения о файле");
        }
        finally
        {
            SetBusy(false);
        }
    }

    private void ShowInExplorer(object sender, RoutedEventArgs e)
    {
        if (SingleFileForAction() is not { } photo)
            return;
        try
        {
            Explorer.SelectFile(photo.Path);
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
        {
            ShowFileErrors([$"{photo.DisplayName}: {error.Message}"], "Не удалось показать снимок в Проводнике");
        }
    }

    private async void HideDetails(object sender, RoutedEventArgs e)
    {
        if (folder is not { } source || SingleFileForAction() is not { } photo)
            return;
        SetBusy(true);
        try
        {
            var preview = await Task.Run(() =>
            {
                if (!PhotoFolder.IsUnchanged(photo))
                    throw new IOException("Снимок изменился или исчез после открытия папки.");
                return PreviewImage.Read(photo.Path, maxEdge: 3200);
            });
            new RedactionWindow(photo, source, preview) { Owner = this }.ShowDialog();
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
        {
            ShowFileErrors([$"{photo.DisplayName}: {error.Message}"], "Не удалось открыть редактор");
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
        var compress = int.TryParse(item.Tag as string, NumberStyles.None, CultureInfo.InvariantCulture, out var quality);
        var convert = item.Tag as string == "jpeg";
        PhotoFile[] photos = item.Tag switch
        {
            "current" or "jpeg" => ReviewRows().Select(row => row.File).ToArray(),
            "kept" => allRows.Where(row => row.Mark.Keep).Select(row => row.File).ToArray(),
            _ when compress => ReviewRows().Select(row => row.File).ToArray(),
            _ => allRows.Select(row => row.File).ToArray()
        };
        if (photos.Length == 0)
        {
            Status.Text = "Нет снимков для экспорта.";
            return;
        }

        var selectedCount = photos.Length;
        if (compress)
            photos = photos.Where(JpegCompression.Supports).ToArray();
        else if (convert)
            photos = photos.Where(photo => !JpegCompression.Supports(photo)).ToArray();
        var skippedFormats = selectedCount - photos.Length;
        if (photos.Length == 0)
        {
            Status.Text = compress ? "В выделении нет JPEG для сжатия." : "В выделении уже только JPEG.";
            return;
        }
        var dialog = new OpenFolderDialog
        {
            Title = compress ? $"Куда сохранить сжатые JPEG? Снимков: {photos.Length}" :
                convert ? $"Куда сохранить конвертированные JPEG? Снимков: {photos.Length}" :
                $"Куда сохранить копии? Снимков: {photos.Length}"
        };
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
        Status.Text = compress ? $"Сжимаем JPEG: {photos.Length}…" :
            convert ? $"Конвертируем в JPEG: {photos.Length}…" : $"Копируем снимки: {photos.Length}…";
        try
        {
            var (errors, notSmaller, pairs) = await Task.Run(() =>
            {
                var failures = new List<string>();
                var previews = new List<PhotoPair>();
                var skipped = 0;
                foreach (var photo in photos)
                    try
                    {
                        if (convert)
                            JpegCompression.Convert(photo, target);
                        else if (!compress)
                            OriginalExport.Copy(photo, target);
                        else if (JpegCompression.Copy(photo, target, quality) is { } copyPath)
                            previews.Add(new PhotoPair(photo, PhotoFile.FromFile(new FileInfo(copyPath))));
                        else
                            skipped++;
                    }
                    catch (Exception error) when (PreviewImage.IsReadError(error))
                    {
                        failures.Add($"{photo.DisplayName}: {error.Message}");
                    }
                return (failures, skipped, previews);
            });
            Status.Text = $"Копий: {photos.Length - errors.Count - notSmaller} из {photos.Length}";
            if (notSmaller > 0)
                Status.Text += $" · Не стали меньше: {notSmaller}";
            if (skippedFormats > 0)
                Status.Text += $" · Пропущено {(compress ? "не-JPEG" : "JPEG")}: {skippedFormats}";
            if (errors.Count > 0)
                ShowFileErrors(errors, "Не удалось завершить экспорт");
            if (pairs.Count > 0)
                new ComparisonWindow(new PhotoComparison(pairs)) { Owner = this }.ShowDialog();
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
                var image = await Task.Run(() => PreviewImage.Read(row.File.Path, maxEdge: 3072), request.Token);
                request.Token.ThrowIfCancellationRequested();
                Preview.Source = image;
                PreviewMessage.Text = "";
                _ = Dispatcher.InvokeAsync(() =>
                {
                    if (Preview.IsVisible && Preview.Source == image && selectedRow == row && !row.Mark.Reviewed)
                        SaveMarks([(row, row.Mark with { Reviewed = true })], automatic: true);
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
            sessions.Save(new ReviewSession(path, selectedRow?.File.DisplayName, selectedRow?.File.Stamp,
                windowed?.Preview ?? PreviewPane.IsVisible, includeSubfolders));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show(this, $"Не удалось сохранить последнюю сессию: {error.Message}",
                "Фотоотбор", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private void HandleKey(object sender, KeyEventArgs e)
    {
        if (!Browser.IsEnabled || Keyboard.FocusedElement is TextBox || Filters.IsKeyboardFocusWithin)
            return;

        var modifiers = Keyboard.Modifiers;
        if (windowed is null && modifiers == ModifierKeys.Control && e.Key == Key.A && rows.Length > 0)
        {
            var active = selectedRow ?? rows[0];
            Photos.SelectAll();
            SetActive(active);
            e.Handled = true;
            return;
        }
        if (selectedRow is null || modifiers is not (ModifierKeys.None or ModifierKeys.Shift))
            return;
        if (modifiers == ModifierKeys.Shift)
        {
            if (windowed is not null)
                return;
            var delta = e.Key switch
            {
                Key.Left => -1,
                Key.Right => 1,
                Key.Up => PhotoGrid.IsVisible && !Photos.IsKeyboardFocusWithin ? -gridColumns : -1,
                Key.Down => PhotoGrid.IsVisible && !Photos.IsKeyboardFocusWithin ? gridColumns : 1,
                _ => 0
            };
            if (delta != 0)
            {
                Step(delta, modifiers);
                e.Handled = true;
            }
            return;
        }
        switch (e.Key)
        {
            case Key.Left: Step(-1); break;
            case Key.Right: Step(1); break;
            case Key.Up: Step(PhotoGrid.IsVisible && !Photos.IsKeyboardFocusWithin ? -gridColumns : -1); break;
            case Key.Down: Step(PhotoGrid.IsVisible && !Photos.IsKeyboardFocusWithin ? gridColumns : 1); break;
            case Key.Enter when Keyboard.FocusedElement is not Button { DataContext: not PhotoRow }:
                if (!e.IsRepeat && !PreviewPane.IsVisible) SetPreview(true);
                break;
            case Key.F11:
                if (!e.IsRepeat) ToggleFullScreen();
                break;
            case Key.H when windowed is not null:
                if (!e.IsRepeat)
                {
                    ViewerToolbar.Visibility = ReviewControls.Visibility =
                        ViewerToolbar.IsVisible ? Visibility.Collapsed : Visibility.Visible;
                    Preview.Focus();
                }
                break;
            case Key.Escape when windowed is not null:
                ExitFullScreen();
                break;
            case Key.Escape when PreviewPane.IsVisible:
                SetPreview(false);
                break;
            case Key.Delete:
                if (!e.IsRepeat) RecycleSelected(sender, e);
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

    private void Step(int delta, ModifierKeys modifiers = ModifierKeys.None)
    {
        var target = ActiveIndex + delta;
        if (target < 0 || target >= rows.Length)
            return;
        SelectRow(rows[target], modifiers);
    }

    private void ToggleKeep(object sender, RoutedEventArgs e) => ToggleKeep();
    private void ToggleKeep()
    {
        var rows = ReviewRows();
        var keep = rows.Any(row => !row.Mark.Keep);
        SaveMarks(rows.Select(row => (row, row.Mark with { Keep = keep })).ToArray());
    }

    private void SetRating(object sender, RoutedEventArgs e)
    {
        var value = sender switch { Button button => button.Tag, MenuItem item => item.Tag, _ => null };
        if (value is string tag &&
            int.TryParse(tag, CultureInfo.InvariantCulture, out var rating))
            ChangeMark(mark => mark with { Rating = rating });
    }

    private void ChangeMark(Func<PhotoMark, PhotoMark> change)
    {
        SaveMarks(ReviewRows().Select(row => (row, change(row.Mark))).ToArray());
    }

    private void SaveMarks((PhotoRow Row, PhotoMark Mark)[] changes, bool automatic = false)
    {
        if (review is null || changes.Length == 0)
            return;
        try
        {
            review.SaveMany(changes.Select(change => (change.Row.File, change.Mark)));
            foreach (var (row, mark) in changes)
                row.Mark = mark;
            if (selectedRow is { } active)
                UpdateControls(active);
            if (!automatic && changes.Any(change => !MatchesFilters(change.Row)))
            {
                var index = ActiveIndex;
                var nextPath = selectedRow is { } current && MatchesFilters(current) ? current.File.Path :
                    rows.Skip(index + 1).FirstOrDefault(MatchesFilters)?.File.Path
                    ?? rows.Take(index).LastOrDefault(MatchesFilters)?.File.Path;
                ApplyFilters(nextPath, keepSelection: true);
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
        var selection = windowed is null ? Photos.SelectedItems.Cast<PhotoRow>() : new[] { row };
        KeepButton.Content = selection.All(photo => photo.Mark.Keep) ? "Снять «Оставить»" : "Оставить";
        RatingText.Text = selection.Any(photo => photo.Mark.Rating != row.Mark.Rating) ? "Разные оценки" :
            row.Mark.Rating == 0 ? "Без оценки" : $"Оценка: {row.Mark.Rating} ★";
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
