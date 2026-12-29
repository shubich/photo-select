namespace PhotoSelect.Core;

public static class PhotoDifference
{
    public static void Highlight(Span<byte> reference, ReadOnlySpan<byte> candidate, CancellationToken token)
    {
        if (reference.Length != candidate.Length || reference.Length % 4 != 0)
            throw new ArgumentException("Expected equally sized premultiplied BGRA buffers.");

        for (var i = 0; i < reference.Length; i += 4)
        {
            if ((i & 0x3fff) == 0)
                token.ThrowIfCancellationRequested();

            var delta = Math.Max(
                Math.Abs(reference[i] - candidate[i]),
                Math.Max(Math.Abs(reference[i + 1] - candidate[i + 1]),
                    Math.Abs(reference[i + 2] - candidate[i + 2])));
            delta = Math.Max(delta, Math.Abs(reference[i + 3] - candidate[i + 3]));

            var strength = Math.Clamp((delta - 4) * 4, 0, 224);
            reference[i] = Blend(reference[i], 32, strength);
            reference[i + 1] = Blend(reference[i + 1], 145, strength);
            reference[i + 2] = Blend(reference[i + 2], 255, strength);
            reference[i + 3] = 255;
        }
    }

    private static byte Blend(byte channel, int tint, int strength) =>
        (byte)((channel * 2 / 3 * (255 - strength) + tint * strength) / 255);
}
