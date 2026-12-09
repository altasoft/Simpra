using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;
using AltaSoft.Simpra.Visitor;

namespace AltaSoft.Simpra.Types;

internal struct SimpraString : ISimpraType<string>
{
    public static ISimpraType<string> NoValue { get; } = new SimpraString((string?)null);
    public static SimpraString Empty { get; } = new(string.Empty);

    public string Value { get; private set; }
    public bool HasValue { get; private set; }

    [MemberNotNull(nameof(Value))]
    private void SetValue(string? value)
    {
        Value = value ?? string.Empty;
        HasValue = value is not null;
    }

    public SimpraString(string? value) => SetValue(value);
    public SimpraString(char? value) => SetValue(value?.ToString());

    public static implicit operator string?(SimpraString value) => value.HasValue ? value.Value : null;

    public static implicit operator SimpraString(string? value) => new(value);

    public static implicit operator char?(SimpraString value) => value.HasValue ? (value.Value.Length > 0 ? value.Value[0] : '\0') : null;

    public static implicit operator SimpraString(char? value) => new(value);

    // Every operation that makes a longer string checks SimpraCompilerOptions.MaxValueSize first (findings F2, F3).
    public static SimpraString operator +(SimpraString a, SimpraString b)
    {
        ValueSizeLimit.Check((long)(a.Value?.Length ?? 0) + (b.Value?.Length ?? 0), "string");
        return new(a.Value + b.Value);
    }
    // A negative count repeats zero times, giving the empty string (finding F18: Enumerable.Repeat threw
    // ArgumentOutOfRangeException).
    public static SimpraString operator *(SimpraString a, SimpraNumber b) => a.HasValue && b.HasValue
        ? Repeat(a.Value, Math.Max(0, (int)b.Value))
        : a;

    private static SimpraString Repeat(string value, int count)
    {
        ValueSizeLimit.Check(value.Length * (long)count, "string");
        return new SimpraString(string.Concat(Enumerable.Repeat(value, count)));
    }
    public static SimpraList<SimpraString, string> operator /(SimpraString a, SimpraString b) => a.HasValue && b.HasValue
        ? new SimpraList<SimpraString, string>(a.Value.Split(b.Value).Select(x => new SimpraString(x)))
        : new SimpraList<SimpraString, string>(null);

    public static SimpraString operator +(SimpraString a, SimpraBool b) => a + new SimpraString(b.Value.ToString(CultureInfo.InvariantCulture));
    public static SimpraString operator +(SimpraString a, SimpraNumber b) => a + new SimpraString(b.Value.ToString(CultureInfo.InvariantCulture));
    public static SimpraList<SimpraString, string> operator +(SimpraString a, SimpraList<SimpraString, string> b) => SimpraList<SimpraString, string>.Prepend(a, b);

    public static bool operator ==(SimpraString a, SimpraString b) => a.Value.Equals(b.Value, StringComparisonContext.GetStringComparison());
    public static bool operator !=(SimpraString a, SimpraString b) => !(a == b);

    public static bool operator ==(string a, SimpraString b) => b.Value.Equals(a, StringComparisonContext.GetStringComparison());
    public static bool operator !=(string a, SimpraString b) => !(a == b);

    public static bool operator ==(SimpraString a, string b) => a.Value.Equals(b, StringComparisonContext.GetStringComparison());
    public static bool operator !=(SimpraString a, string b) => !(a == b);

    //
    public static SimpraBool In(SimpraString value, SimpraList<SimpraString, string> lookup) => lookup.Contains(value);

    public readonly SimpraString Min(SimpraString b) => new(string.Compare(Value, b.Value, StringComparisonContext.GetStringComparison()) < 0 ? Value : b.Value);
    public readonly SimpraString Max(SimpraString b) => new(string.Compare(Value, b.Value, StringComparisonContext.GetStringComparison()) > 0 ? Value : b.Value);

    public SimpraString AddAndAssign(SimpraString value)
    {
        ValueSizeLimit.Check((Value?.Length ?? 0) + (long)(value.Value?.Length ?? 0), "string");
        SetValue(Value + value.Value);
        return this;
    }
    //public SimpraString SubtractAndAssign(SimpraString value) { SetValue(Value - value.Value); return this; }

    public static SimpraString Substring(SimpraString value, SimpraNumber index, SimpraNumber count)
    {
        if (!value.HasValue)
            return value;

        // 64-bit arithmetic: `startIndex + length` overflowed int for a large count (finding F17:
        // substring('abc', 2, 2147483647) threw ArgumentOutOfRangeException instead of giving 'bc').
        long startIndex = (int)index.Value - 1L; // convert 1-based to 0-based index
        long length = (int)count.Value;

        if (startIndex < 0)
            startIndex = 0;

        if (length < 0)
            length = 0;

        if (startIndex >= value.Value.Length || length == 0)
            return new SimpraString(string.Empty);

        if (startIndex + length >= value.Value.Length)
        {
            length = value.Value.Length - startIndex;
        }
        return new SimpraString(value.Value.Substring((int)startIndex, (int)length));
    }

    public static SimpraString Substring(SimpraString value, SimpraNumber index) => Substring(value, index, 1);

    public static SimpraBool Like(SimpraString value, SimpraString pattern, TimeSpan timeout)
    {
        if (!value.HasValue || !pattern.HasValue)
            return false;

        // Escape regex special characters in the pattern
        var p = "^" + Regex.Escape(pattern.Value)
                        .Replace("%", ".*")  // Convert % to .*
                        .Replace("_", ".")   // Convert _ to .
                    + "$";

        return IsMatch(value.Value, p, timeout, "like");
    }

    public static SimpraBool Matches(SimpraString value, SimpraString pattern, TimeSpan timeout)
    {
        if (!value.HasValue || !pattern.HasValue)
            return false;

        return IsMatch(value.Value, pattern.Value, timeout, "matches");
    }

    /// <summary>
    /// <see cref="Regex.IsMatch(string, string, RegexOptions, TimeSpan)"/> with the script's case sensitivity and the
    /// compiler's <see cref="SimpraCompilerOptions.RegexTimeout"/>. A match that runs longer (catastrophic backtracking)
    /// stops the script with a <see cref="SimpraException"/> instead of keeping a CPU busy indefinitely.
    /// </summary>
    private static bool IsMatch(string input, string pattern, TimeSpan timeout, string operatorName)
    {
        try
        {
            return Regex.IsMatch(input, pattern, StringComparisonContext.GetRegexOptions(), timeout);
        }
        catch (RegexMatchTimeoutException e)
        {
            throw new SimpraException($"The '{operatorName}' comparison took longer than {timeout.TotalMilliseconds} ms (SimpraCompilerOptions.RegexTimeout)", e);
        }
        catch (RegexParseException e)
        {
            // An invalid pattern, e.g. `'abc' matches '['` (finding F21).
            throw new SimpraException($"The '{operatorName}' pattern is not a valid regular expression: {e.Message}", e);
        }
    }

    public static TEnum ToEnum<TEnum>(SimpraString value) where TEnum : struct, Enum
    {
        var isNullable = typeof(TEnum).IsNullableT();

        return value.HasValue
            ? Enum.Parse<TEnum>(value.Value)
            : isNullable
            ? default
            : throw new InvalidOperationException($"Cannot convert null to non-nullable enum of type '{typeof(TEnum).Name}'");
    }

    public static TEnum? ToNullableEnum<TEnum>(SimpraString value)
    {
        var type = typeof(TEnum).IsNullableT(out var underlyingType) ? underlyingType : typeof(TEnum);

        return value.HasValue ? (TEnum?)Enum.Parse(type, value.Value) : default;
    }
    public readonly bool Equals(SimpraString other) => Value == other.Value;

    /// <inheritdoc />
    public override readonly bool Equals(object? obj) => obj switch
    {
        null => !HasValue,
        SimpraString simpraVar => Equals(simpraVar),
        string s => string.Equals(Value, s, StringComparisonContext.GetStringComparison()),
        _ => obj is char c && string.Equals(Value, c.ToString(), StringComparisonContext.GetStringComparison())
    };

    /// <inheritdoc />
    public override readonly int GetHashCode() => HasValue ? Value.GetHashCode() : 0;

    /// <inheritdoc />
    public override readonly string? ToString() => HasValue ? Value : null;
}
