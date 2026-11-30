using System;
using System.Collections.Generic;
using System.Linq;
using AltaSoft.Simpra.Types;

namespace AltaSoft.Simpra;

internal static class InternalLanguageFunctions
{
    // ReSharper disable InconsistentNaming
#pragma warning disable IDE1006 // Naming Styles

    public static SimpraString substring(SimpraString input, SimpraNumber index) => SimpraString.Substring(input, index);
    public static SimpraString substring(SimpraString input, SimpraNumber index, SimpraNumber count) => SimpraString.Substring(input, index, count);
    public static SimpraNumber length(SimpraString input) => new(input.Value.Length);
    public static SimpraNumber length(SimpraString[] input) => new(input.Length);
    public static SimpraNumber length(SimpraNumber[] input) => new(input.Length);
    public static SimpraNumber length(SimpraBool[] input) => new(input.Length);
    public static SimpraNumber length(SimpraList<SimpraBool, bool> input) => new(input.Value.Count);
    public static SimpraNumber length(SimpraList<SimpraDate, DateTime> input) => new(input.Value.Count);
    public static SimpraNumber length(SimpraList<SimpraNumber, decimal> input) => new(input.Value.Count);
    public static SimpraNumber length(SimpraList<SimpraString, string> input) => new(input.Value.Count);

    public static SimpraNumber round(SimpraNumber input) => input.HasValue ? new SimpraNumber(Math.Round(input.Value, 0)) : input;
    public static SimpraNumber round(SimpraNumber input, SimpraNumber decimals)
    {
        if (!input.HasValue)
            return input;

        // Math.Round(decimal, int) accepts 0..28 digits and throws ArgumentOutOfRangeException otherwise (finding F18).
        var digits = (int)decimals.Value;
        if (digits is < 0 or > 28)
            throw new SimpraException($"round: the number of decimal places must be between 0 and 28, not {digits}");

        return new SimpraNumber(Math.Round(input.Value, digits));
    }

    public static SimpraNumber abs(SimpraNumber input) => input.HasValue ? new SimpraNumber(Math.Abs(input.Value)) : input;
    public static SimpraNumber sum(SimpraList<SimpraNumber, decimal> input) => input.HasValue ? input.Value.Sum(x => x.Value) : (SimpraNumber)SimpraNumber.NoValue;

    public static SimpraString @string(SimpraNumber input) => new(input.ToString());
    public static SimpraString @string(SimpraBool input) => new(input.ToString());
    public static SimpraString @string(SimpraDate input) => new(input.ToString());

    /// <summary>
    /// Parses a number (invariant culture). A missing string gives a missing number. A string that is not a number throws
    /// a <see cref="SimpraException"/> (finding F19: it threw FormatException; a missing value would compare as 0); a
    /// number outside the <see cref="decimal"/> range still throws OverflowException.
    /// </summary>
    public static SimpraNumber number(SimpraString input)
    {
        if (!input.HasValue)
            return (SimpraNumber)SimpraNumber.NoValue;

        try
        {
            return new SimpraNumber(input.Value);
        }
        catch (FormatException e)
        {
            throw new SimpraException($"number: '{input.Value}' is not a number", e);
        }
    }
    public static SimpraNumber number(SimpraBool input) => input.HasValue ? new SimpraNumber(input.Value) : (SimpraNumber)SimpraNumber.NoValue;

    /// <summary>
    /// Parses a date (invariant culture). A missing string gives a missing date. A string that is not a date throws a
    /// <see cref="SimpraException"/> (finding F19: it threw FormatException).
    /// </summary>
    public static SimpraDate date(SimpraString input)
    {
        if (!input.HasValue)
            return (SimpraDate)SimpraDate.NoValue;

        try
        {
            return new SimpraDate(input.Value);
        }
        catch (FormatException e)
        {
            throw new SimpraException($"date: '{input.Value}' is not a date", e);
        }
    }

#pragma warning restore IDE1006 // Naming Styles
    // ReSharper enable InconsistentNaming

    /// <summary>
    /// Built-in functions that are available in the Simpra language.
    /// With 1 string parameter.
    /// </summary>
    private static readonly HashSet<string> s_builtInFunctions = [
        nameof(length),
        nameof(round),
        nameof(abs),
        nameof(sum),
        nameof(@string),
        nameof(@number),
        nameof(@date),
        nameof(substring)
    ];

    internal static bool IsSimpraBuiltInFunction(this string name) => s_builtInFunctions.Contains(name);
}
