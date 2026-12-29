namespace PhotoSelect.Core;

public sealed record PhotoPair(PhotoFile Original, PhotoFile Copy);

public sealed class PhotoComparison
{
    private readonly IReadOnlyList<PhotoFile> photos;
    private readonly IReadOnlyList<PhotoPair> pairs;
    private int reference;
    private int candidate;

    public PhotoComparison(IReadOnlyList<PhotoFile> photos, int reference, int? candidate = null)
    {
        if (photos.Count < 2)
            throw new ArgumentException("Для сравнения нужны два снимка.", nameof(photos));
        if (reference < 0 || reference >= photos.Count)
            throw new ArgumentOutOfRangeException(nameof(reference));
        if (candidate is int right && (right < 0 || right >= photos.Count || right == reference))
            throw new ArgumentOutOfRangeException(nameof(candidate));

        this.photos = photos;
        pairs = [];
        this.reference = reference;
        this.candidate = candidate ?? (reference == photos.Count - 1 ? reference - 1 : reference + 1);
    }

    public PhotoComparison(IReadOnlyList<PhotoPair> pairs)
    {
        if (pairs.Count == 0)
            throw new ArgumentException("Нужна хотя бы одна пара снимков.", nameof(pairs));
        photos = [];
        this.pairs = pairs;
    }

    public bool IsPaired => pairs.Count > 0;
    public PhotoFile Reference => IsPaired ? pairs[candidate].Original : photos[reference];
    public PhotoFile Candidate => IsPaired ? pairs[candidate].Copy : photos[candidate];
    public bool CanStep(int direction)
    {
        var next = Target(direction);
        return next >= 0 && next < (IsPaired ? pairs.Count : photos.Count);
    }

    public bool Step(int direction)
    {
        if (!CanStep(direction))
            return false;
        candidate = Target(direction);
        return true;
    }

    public void Swap()
    {
        if (!IsPaired)
            (reference, candidate) = (candidate, reference);
    }

    private int Target(int direction)
    {
        if (direction is not (-1 or 1))
            throw new ArgumentOutOfRangeException(nameof(direction));
        var next = candidate + direction;
        return !IsPaired && next == reference ? next + direction : next;
    }
}

public readonly record struct ImageSize(double Width, double Height);
public readonly record struct ImagePoint(double X, double Y);
public readonly record struct ImageFrame(double X, double Y, double Width, double Height);

public sealed class ComparisonCamera
{
    private ImagePoint center = new(0.5, 0.5);
    public double Zoom { get; private set; } = 1;

    public ImageFrame Frame(ImageSize viewport, ImageSize image)
    {
        var scale = Math.Min(viewport.Width / image.Width, viewport.Height / image.Height) * Zoom;
        var (width, height) = (image.Width * scale, image.Height * scale);
        return new ImageFrame(
            viewport.Width / 2 - width * Constrain(center.X, viewport.Width, width),
            viewport.Height / 2 - height * Constrain(center.Y, viewport.Height, height),
            width, height);
    }

    public void Reset()
    {
        Zoom = 1;
        center = new(0.5, 0.5);
    }

    public void Magnify(double factor, ImagePoint anchor, ImageSize viewport, ImageSize image)
    {
        var old = Frame(viewport, image);
        var next = Math.Clamp(Zoom * factor, 1, 5);
        if (next == 1)
        {
            Reset();
            return;
        }
        var ratio = next / Zoom;
        if (ratio == 1)
            return;
        Zoom = next;
        center = new ImagePoint(
            Constrain((anchor.X - old.X) / old.Width + (viewport.Width / 2 - anchor.X) / (old.Width * ratio),
                      viewport.Width, old.Width * ratio),
            Constrain((anchor.Y - old.Y) / old.Height + (viewport.Height / 2 - anchor.Y) / (old.Height * ratio),
                      viewport.Height, old.Height * ratio));
    }

    public void Pan(ImagePoint delta, ImageSize viewport, ImageSize image)
    {
        var frame = Frame(viewport, image);
        center = new ImagePoint(
            frame.Width > viewport.Width
                ? Constrain((viewport.Width / 2 - frame.X - delta.X) / frame.Width, viewport.Width, frame.Width)
                : center.X,
            frame.Height > viewport.Height
                ? Constrain((viewport.Height / 2 - frame.Y - delta.Y) / frame.Height, viewport.Height, frame.Height)
                : center.Y);
    }

    private static double Constrain(double coordinate, double visible, double full)
    {
        var margin = Math.Min(0.5, visible / (2 * full));
        return Math.Clamp(coordinate, margin, 1 - margin);
    }
}
