using System.Numerics;

namespace PhotoSelect.Core;

public sealed class VisualSignature
{
    public const int Edge = 8;
    private const int Channels = 3;
    private readonly byte[] pixels;
    private readonly double aspect;
    private readonly ulong horizontalEdges;
    private readonly ulong verticalEdges;

    public VisualSignature(ReadOnlySpan<byte> bgr, int width, int height)
    {
        if (bgr.Length != Edge * Edge * Channels)
            throw new ArgumentException("Expected a packed 8 × 8 BGR image.", nameof(bgr));
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(width);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(height);
        pixels = bgr.ToArray();
        aspect = (double)width / height;

        for (var y = 0; y < Edge; y++)
            for (var x = 0; x < Edge - 1; x++)
            {
                var offset = (y * Edge + x) * Channels;
                if (Luminance(offset + Channels) - Luminance(offset) > 8 * 256)
                    horizontalEdges |= 1UL << (y * (Edge - 1) + x);
                offset = (x * Edge + y) * Channels;
                if (Luminance(offset + Edge * Channels) - Luminance(offset) > 8 * 256)
                    verticalEdges |= 1UL << (y * (Edge - 1) + x);
            }
    }

    private int Luminance(int offset) => 29 * pixels[offset] + 150 * pixels[offset + 1] + 77 * pixels[offset + 2];

    internal int? DistanceTo(VisualSignature other)
    {
        if (Math.Max(aspect, other.aspect) > 1.15 * Math.Min(aspect, other.aspect) ||
            BitOperations.PopCount(horizontalEdges ^ other.horizontalEdges) +
            BitOperations.PopCount(verticalEdges ^ other.verticalEdges) > 24)
            return null;

        var difference = 0;
        for (var i = 0; i < pixels.Length; i++)
        {
            difference += Math.Abs(pixels[i] - other.pixels[i]);
            if (difference > 19 * pixels.Length)
                return null;
        }
        return difference;
    }
}

public static class VisualSimilarity
{
    public static PhotoFile[][] Group(
        IEnumerable<(PhotoFile File, PhotoMark Mark, VisualSignature Signature)> entries,
        CancellationToken cancellation = default)
    {
        var clusters = new List<(VisualSignature Anchor, List<PhotoFile> Photos)>();
        foreach (var entry in entries.OrderByDescending(entry => entry.Mark.Keep)
                     .ThenByDescending(entry => entry.Mark.Rating))
        {
            cancellation.ThrowIfCancellationRequested();
            var nearest = -1;
            var bestDistance = int.MaxValue;
            for (var i = 0; i < clusters.Count; i++)
            {
                if (i % 128 == 0)
                    cancellation.ThrowIfCancellationRequested();
                if (entry.Signature.DistanceTo(clusters[i].Anchor) is int distance && distance < bestDistance)
                {
                    nearest = i;
                    bestDistance = distance;
                }
            }

            // Compare only with the recommended frame, not with other group members.
            if (nearest < 0)
                clusters.Add((entry.Signature, [entry.File]));
            else
                clusters[nearest].Photos.Add(entry.File);
        }
        cancellation.ThrowIfCancellationRequested();
        return clusters.Where(cluster => cluster.Photos.Count > 1).Select(cluster => cluster.Photos.ToArray()).ToArray();
    }
}
