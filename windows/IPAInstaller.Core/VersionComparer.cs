namespace IPAInstaller.Core;

public static class VersionComparer
{
    /// Сравнивает версии по сегментам, разделённым точкой.
    /// Числовые сегменты сравниваются как числа, остальные — лексикографически;
    /// отсутствующие сегменты считаются нулём.
    public static int Compare(string? a, string? b)
    {
        var left = (a ?? "").Split('.', StringSplitOptions.None);
        var right = (b ?? "").Split('.', StringSplitOptions.None);
        var count = Math.Max(left.Length, right.Length);
        for (var index = 0; index < count; index++)
        {
            var l = index < left.Length ? left[index] : "0";
            var r = index < right.Length ? right[index] : "0";
            if (long.TryParse(l, out var ln) && long.TryParse(r, out var rn))
            {
                if (ln < rn) return -1;
                if (ln > rn) return 1;
            }
            else
            {
                var cmp = string.CompareOrdinal(l, r);
                if (cmp != 0) return cmp < 0 ? -1 : 1;
            }
        }
        return 0;
    }
}
