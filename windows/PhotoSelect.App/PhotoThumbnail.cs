using System.Windows;
using System.Windows.Controls;

namespace PhotoSelect.App;

public sealed class PhotoThumbnail : Image
{
    public static readonly DependencyProperty PhotoPathProperty = DependencyProperty.Register(
        nameof(PhotoPath), typeof(string), typeof(PhotoThumbnail),
        new PropertyMetadata(null, (element, _) => ((PhotoThumbnail)element).Refresh()));

    private static readonly SemaphoreSlim Decoders = new(2);
    private CancellationTokenSource? load;

    public PhotoThumbnail()
    {
        Loaded += (_, _) => Refresh();
        Unloaded += (_, _) => load?.Cancel();
    }

    public string? PhotoPath
    {
        get => (string?)GetValue(PhotoPathProperty);
        set => SetValue(PhotoPathProperty, value);
    }

    private async void Refresh()
    {
        load?.Cancel();
        Source = null;
        ToolTip = null;
        if (!IsLoaded || PhotoPath is not { } path)
            return;

        using var request = new CancellationTokenSource();
        load = request;
        try
        {
            await Decoders.WaitAsync(request.Token);
            try
            {
                var image = await Task.Run(() => PreviewImage.Read(path, maxEdge: 320), request.Token);
                if (!request.IsCancellationRequested)
                    Source = image;
            }
            finally
            {
                Decoders.Release();
            }
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested)
        {
        }
        catch (Exception error) when (PreviewImage.IsReadError(error))
        {
            if (!request.IsCancellationRequested)
                ToolTip = $"Не удалось показать миниатюру: {error.Message}";
        }
        finally
        {
            if (load == request)
                load = null;
        }
    }
}
