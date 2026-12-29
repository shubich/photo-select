namespace PhotoSelect.Core;

public static class CleanupRule
{
    public static bool Matches(PhotoMark mark, int maximumRating, bool includeUnreviewed)
    {
        if (maximumRating is < 0 or > 5)
            throw new ArgumentOutOfRangeException(nameof(maximumRating));

        return !mark.Keep && (maximumRating == 0
            ? mark.Reviewed || includeUnreviewed
            : mark.Rating > 0 && mark.Rating <= maximumRating);
    }
}
