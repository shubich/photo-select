using Microsoft.VisualBasic.FileIO;
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media.Imaging;
using Forms = System.Windows.Forms;

namespace PhotoSelect.Win7
{
    public sealed class MainWindow : Window
    {
        private static readonly HashSet<string> Extensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            ".jpg", ".jpeg", ".png", ".bmp", ".gif", ".tif", ".tiff"
        };

        private readonly List<PhotoItem> all = new List<PhotoItem>();
        private readonly ObservableCollection<PhotoItem> visible = new ObservableCollection<PhotoItem>();
        private readonly ListView Photos;
        private readonly TextBox FilterBox;
        private readonly CheckBox KeepOnly;
        private readonly TextBlock Counter;
        private readonly TextBlock Status;
        private readonly Image Preview;
        private string folder;
        private ReviewStore store;
        private bool changing;

        public MainWindow()
        {
            Title = "Фотоотбор для Windows 7";
            Width = 1100;
            Height = 720;
            MinWidth = 760;
            MinHeight = 460;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;

            // Use the installed WPF parser rather than compiling .NET 3.5 XAML with the newer build tools.
            DockPanel layout;
            using (var xaml = typeof(MainWindow).Assembly.GetManifestResourceStream("PhotoSelect.Win7.MainWindow.xaml"))
            {
                layout = (DockPanel)XamlReader.Load(xaml);
            }
            Content = layout;
            Photos = Find<ListView>(layout, "Photos");
            FilterBox = Find<TextBox>(layout, "FilterBox");
            KeepOnly = Find<CheckBox>(layout, "KeepOnly");
            Counter = Find<TextBlock>(layout, "Counter");
            Status = Find<TextBlock>(layout, "Status");
            Preview = Find<Image>(layout, "Preview");

            PreviewKeyDown += HandleKey;
            FilterBox.TextChanged += FilterChanged;
            KeepOnly.Checked += FilterChanged;
            KeepOnly.Unchecked += FilterChanged;
            Photos.SelectionChanged += SelectPhoto;
            Photos.ItemsSource = visible;

            Find<Button>(layout, "OpenFolderButton").Click += OpenFolder;
            Find<Button>(layout, "ToggleKeepButton").Click += ToggleKeep;
            Find<Button>(layout, "ClearRatingButton").Click += ClearRating;
            Find<Button>(layout, "ExportKeptButton").Click += ExportKept;
            Find<Button>(layout, "RecycleReviewedButton").Click += RecycleReviewedWithoutKeep;
            Find<Button>(layout, "RecycleLowRatedButton").Click += RecycleLowRated;
            foreach (var button in Find<WrapPanel>(layout, "Toolbar").Children.OfType<Button>().Where(b => b.Tag != null))
                button.Click += SetRating;

            Find<MenuItem>(layout, "ToggleKeepItem").Click += ToggleKeep;
            Find<MenuItem>(layout, "ClearRatingItem").Click += ClearRating;
            Find<MenuItem>(layout, "ExportSelectedItem").Click += ExportSelected;
            Find<MenuItem>(layout, "RecycleSelectedItem").Click += RecycleSelected;
            foreach (var item in Find<MenuItem>(layout, "RatingMenu").Items.OfType<MenuItem>().Where(i => i.Tag != null))
                item.Click += SetRating;
        }

        private static T Find<T>(FrameworkElement layout, string name) where T : FrameworkElement
        {
            return layout.FindName(name) as T ?? throw new InvalidOperationException("Missing XAML element: " + name);
        }

        private void OpenFolder(object sender, RoutedEventArgs e)
        {
            using (var dialog = new Forms.FolderBrowserDialog())
            {
                dialog.Description = "Выберите папку с фотографиями";
                dialog.ShowNewFolderButton = false;
                if (dialog.ShowDialog() != Forms.DialogResult.OK) return;
                LoadFolder(dialog.SelectedPath);
            }
        }

        private void LoadFolder(string path)
        {
            all.Clear();
            Preview.Source = null;
            folder = path;
            store = new ReviewStore(path);
            var directory = new DirectoryInfo(path);
            foreach (var file in directory.GetFiles().Where(IsPhoto).OrderBy(f => f.Name, StringComparer.OrdinalIgnoreCase))
            {
                var item = new PhotoItem(file);
                store.Apply(item);
                all.Add(item);
            }
            ApplyFilter();
            Status.Text = all.Count == 0
                ? "В папке нет поддерживаемых снимков. Подпапки в версии Windows 7 не читаются."
                : "Снимков: " + all.Count + ". Пробел — оставить, 1–5 — оценка, Delete — Корзина.";
        }

        private static bool IsPhoto(FileInfo file)
        {
            return Extensions.Contains(file.Extension) &&
                   (file.Attributes & (FileAttributes.Hidden | FileAttributes.ReparsePoint | FileAttributes.Directory)) == 0;
        }

        private void FilterChanged(object sender, RoutedEventArgs e)
        {
            ApplyFilter();
        }

        private void ApplyFilter()
        {
            var text = FilterBox.Text == null ? "" : FilterBox.Text.Trim();
            changing = true;
            visible.Clear();
            foreach (var item in all)
            {
                if (KeepOnly.IsChecked == true && !item.Keep) continue;
                if (text.Length > 0 && item.Name.IndexOf(text, StringComparison.OrdinalIgnoreCase) < 0) continue;
                visible.Add(item);
            }
            changing = false;
            Counter.Text = "Показано: " + visible.Count + " из " + all.Count;
            if (visible.Count > 0 && Photos.SelectedItem == null) Photos.SelectedIndex = 0;
        }

        private void SelectPhoto(object sender, SelectionChangedEventArgs e)
        {
            if (changing || Photos.SelectedItem == null) return;
            var item = (PhotoItem)Photos.SelectedItem;
            try
            {
                Preview.Source = ReadPreview(item.Path);
                item.Reviewed = true;
                SaveProgress();
                Status.Text = item.Name + " · " + item.SizeText;
            }
            catch (Exception error) when (IsImageError(error))
            {
                Preview.Source = null;
                Status.Text = "Не удалось открыть снимок: " + error.Message;
            }
        }

        private static BitmapImage ReadPreview(string path)
        {
            using (var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                var image = new BitmapImage();
                image.BeginInit();
                image.StreamSource = stream;
                image.CacheOption = BitmapCacheOption.OnLoad;
                image.DecodePixelWidth = 1800;
                image.EndInit();
                image.Freeze();
                return image;
            }
        }

        private void ToggleKeep(object sender, RoutedEventArgs e)
        {
            var selected = SelectedItems();
            if (selected.Count == 0) return;
            var next = selected.Any(i => !i.Keep);
            foreach (var item in selected) item.Keep = next;
            SaveProgress();
            ApplyFilter();
        }

        private void SetRating(object sender, RoutedEventArgs e)
        {
            var tag = (sender as FrameworkElement)?.Tag as string;
            int rating;
            if (!int.TryParse(tag, out rating)) return;
            foreach (var photo in SelectedItems()) photo.Rating = rating;
            SaveProgress();
        }

        private void ClearRating(object sender, RoutedEventArgs e)
        {
            foreach (var photo in SelectedItems()) photo.Rating = 0;
            SaveProgress();
        }

        private List<PhotoItem> SelectedItems()
        {
            return Photos.SelectedItems.Cast<PhotoItem>().ToList();
        }

        private void ExportSelected(object sender, RoutedEventArgs e)
        {
            Export(SelectedItems());
        }

        private void ExportKept(object sender, RoutedEventArgs e)
        {
            Export(all.Where(i => i.Keep).ToList());
        }

        private void Export(IList<PhotoItem> items)
        {
            if (items.Count == 0)
            {
                Status.Text = "Нет снимков для экспорта.";
                return;
            }
            using (var dialog = new Forms.FolderBrowserDialog())
            {
                dialog.Description = "Куда сохранить копии?";
                if (dialog.ShowDialog() != Forms.DialogResult.OK) return;
                var errors = new List<string>();
                foreach (var item in items)
                {
                    try
                    {
                        if (!item.IsUnchanged()) throw new IOException("Снимок изменился или исчез.");
                        File.Copy(item.Path, UniquePath(dialog.SelectedPath, item.Name), false);
                    }
                    catch (Exception error) when (IsImageError(error))
                    {
                        errors.Add(item.Name + ": " + error.Message);
                    }
                }
                Status.Text = "Скопировано: " + (items.Count - errors.Count) + " из " + items.Count;
                if (errors.Count > 0) MessageBox.Show(this, string.Join("\n", errors.Take(10).ToArray()),
                    "Ошибки экспорта", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }

        private static string UniquePath(string directory, string name)
        {
            var stem = Path.GetFileNameWithoutExtension(name);
            var extension = Path.GetExtension(name);
            for (var suffix = 1; ; suffix++)
            {
                var candidate = Path.Combine(directory, suffix == 1 ? name : stem + "_" + suffix + extension);
                if (!File.Exists(candidate) && !Directory.Exists(candidate)) return candidate;
            }
        }

        private void RecycleSelected(object sender, RoutedEventArgs e)
        {
            Recycle(SelectedItems());
        }

        private void RecycleLowRated(object sender, RoutedEventArgs e)
        {
            var candidates = all.Where(i => !i.Keep && i.Rating > 0 && i.Rating <= 2).ToList();
            Recycle(candidates);
        }

        private void RecycleReviewedWithoutKeep(object sender, RoutedEventArgs e)
        {
            var candidates = all.Where(i => i.Reviewed && !i.Keep).ToList();
            Recycle(candidates);
        }

        private void Recycle(IList<PhotoItem> items)
        {
            if (items.Count == 0)
            {
                Status.Text = "Нет снимков для переноса в Корзину.";
                return;
            }
            var message = "Переместить в Корзину снимков: " + items.Count + "?\n\n" +
                          string.Join("\n", items.Take(12).Select(i => (i.Keep ? "✓ " : "") + i.Name).ToArray());
            if (items.Count > 12) message += "\n… ещё: " + (items.Count - 12);
            if (MessageBox.Show(this, message, "Подтвердите перенос", MessageBoxButton.YesNo,
                MessageBoxImage.Warning) != MessageBoxResult.Yes) return;

            var moved = 0;
            var errors = new List<string>();
            foreach (var item in items)
            {
                try
                {
                    if (!item.IsUnchanged()) throw new IOException("Снимок изменился или исчез.");
                    FileSystem.DeleteFile(item.Path, UIOption.AllDialogs, RecycleOption.SendToRecycleBin,
                        UICancelOption.ThrowException);
                    moved++;
                    all.Remove(item);
                    visible.Remove(item);
                }
                catch (Exception error) when (IsImageError(error))
                {
                    errors.Add(item.Name + ": " + error.Message);
                }
            }
            SaveProgress();
            ApplyFilter();
            Status.Text = "Перемещено в Корзину: " + moved + " из " + items.Count;
            if (errors.Count > 0) MessageBox.Show(this, string.Join("\n", errors.Take(10).ToArray()),
                "Ошибки переноса", MessageBoxButton.OK, MessageBoxImage.Warning);
        }

        private void HandleKey(object sender, KeyEventArgs e)
        {
            if (e.Key == Key.Space)
            {
                ToggleKeep(sender, e);
                e.Handled = true;
            }
            else if (e.Key >= Key.D1 && e.Key <= Key.D5)
            {
                foreach (var item in SelectedItems()) item.Rating = (int)e.Key - (int)Key.D0;
                SaveProgress();
                e.Handled = true;
            }
            else if (e.Key == Key.D0)
            {
                ClearRating(sender, e);
                e.Handled = true;
            }
            else if (e.Key == Key.Delete)
            {
                RecycleSelected(sender, e);
                e.Handled = true;
            }
        }

        private void SaveProgress()
        {
            if (store != null) store.Save(all);
        }

        private static bool IsImageError(Exception error)
        {
            return error is IOException ||
                   error is UnauthorizedAccessException ||
                   error is ArgumentException ||
                   error is NotSupportedException ||
                   error is System.Runtime.InteropServices.COMException ||
                   error is OperationCanceledException;
        }
    }
}
