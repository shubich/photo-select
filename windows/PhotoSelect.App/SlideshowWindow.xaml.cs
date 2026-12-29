using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using PhotoSelect.Core;

namespace PhotoSelect.App;

public partial class SlideshowWindow : Window
{
    private readonly PhotoFile[] frames;
    private readonly DispatcherTimer clock = new() { Interval = TimeSpan.FromSeconds(3) };
    private readonly SemaphoreSlim decoder = new(1);
    private CancellationTokenSource? loading;
    private int index;
    private bool playing = true;

    internal SlideshowWindow(PhotoFile[] frames, int start)
    {
        this.frames = frames;
        index = start;
        InitializeComponent();
        clock.Tick += (_, _) => Step(1);
    }

    private void Start(object sender, RoutedEventArgs e)
    {
        Loaded -= Start;
        ShowFrame();
    }

    private void ChangeInterval(object sender, RoutedEventArgs e)
    {
        if (sender is ComboBox interval)
            clock.Interval = TimeSpan.FromSeconds(interval.SelectedIndex switch { 0 => 2, 2 => 5, 3 => 10, _ => 3 });
        UpdatePlayback();
    }

    private void UpdatePlayback()
    {
        clock.Stop();
        if (!IsLoaded)
            return;
        var canAdvance = index < frames.Length - 1;
        PreviousButton.IsEnabled = index > 0;
        NextButton.IsEnabled = PauseButton.IsEnabled = canAdvance;
        PauseButton.Content = !canAdvance ? "Завершено" : playing ? "Пауза" : "Продолжить";
        if (playing && canAdvance && loading is null)
            clock.Start();
    }

    private async void ShowFrame()
    {
        loading?.Cancel();
        using var request = new CancellationTokenSource();
        loading = request;
        if (index == frames.Length - 1)
            playing = false;
        UpdatePlayback();

        var frame = frames[index];
        Caption.Text = $"{index + 1} / {frames.Length} · {frame.DisplayName}";
        Photo.Source = null;
        LoadingMessage.Text = "Открываем снимок…";
        try
        {
            await decoder.WaitAsync(request.Token);
            try
            {
                var preview = await Task.Run(() => PreviewImage.Read(frame.Path, maxEdge: 3840), request.Token);
                request.Token.ThrowIfCancellationRequested();
                Photo.Source = preview;
                LoadingMessage.Text = "";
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
                LoadingMessage.Text = $"Не удалось показать «{frame.Name}».\n{error.Message}";
        }
        finally
        {
            if (loading == request)
            {
                loading = null;
                if (!request.IsCancellationRequested)
                    UpdatePlayback();
            }
        }
    }

    private void Step(int delta)
    {
        var next = index + delta;
        if (next < 0 || next >= frames.Length)
            return;
        index = next;
        ShowFrame();
    }

    private void TogglePlayback()
    {
        if (index < frames.Length - 1)
        {
            playing = !playing;
            UpdatePlayback();
        }
    }

    private void HandleKey(object sender, KeyEventArgs e)
    {
        if (Interval.IsDropDownOpen || Keyboard.Modifiers != ModifierKeys.None)
            return;
        switch (e.Key)
        {
            case Key.Left: Step(-1); break;
            case Key.Right: Step(1); break;
            case Key.Space when !e.IsRepeat: TogglePlayback(); break;
            case Key.Space: break;
            case Key.Escape: Close(); break;
            default: return;
        }
        e.Handled = true;
    }

    private void Previous(object sender, RoutedEventArgs e) => Step(-1);
    private void Next(object sender, RoutedEventArgs e) => Step(1);
    private void Pause(object sender, RoutedEventArgs e) => TogglePlayback();
    private void Exit(object sender, RoutedEventArgs e) => Close();

    protected override void OnClosed(EventArgs e)
    {
        clock.Stop();
        loading?.Cancel();
        base.OnClosed(e);
    }
}
