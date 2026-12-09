using System.Threading;

namespace AltaSoft.Simpra;

/// <summary>
/// The size limit for strings and lists a script builds (<see cref="SimpraCompilerOptions.MaxValueSize"/>). The
/// operators that grow a value are static, so the limit is ambient: each compiled program sets it when it starts and
/// restores the caller's value when it ends, like <see cref="StringComparisonContext"/>.
/// </summary>
internal static class ValueSizeLimit
{
    private static readonly AsyncLocal<int> s_max = new();

    /// <summary>
    /// Gets or sets the limit of the running program; outside a program, the default.
    /// </summary>
    public static int Max
    {
        get => s_max.Value == 0 ? SimpraCompilerOptions.DefaultMaxValueSize : s_max.Value;
        set => s_max.Value = value;
    }

    /// <summary>
    /// Throws a <see cref="SimpraException"/> if a value of <paramref name="size"/> characters or elements would exceed
    /// the limit. Called <b>before</b> the value is built, so an oversized value is never allocated (finding F3:
    /// <c>'x' * 2000000000</c> needed 4 GB).
    /// </summary>
    /// <param name="size">The size of the value about to be built.</param>
    /// <param name="what">"string" or "list", for the message.</param>
    public static void Check(long size, string what)
    {
        var max = Max;
        if (size > max)
            throw new SimpraException($"The {what} would have {size} {(what == "string" ? "characters" : "elements")}, more than the limit of {max} (SimpraCompilerOptions.MaxValueSize)");
    }
}
