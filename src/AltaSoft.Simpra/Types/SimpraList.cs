using System;
using System.Collections.Generic;
using System.Linq;

namespace AltaSoft.Simpra.Types;

internal readonly struct SimpraList<TSimpraType, TNetType> : ISimpraType<List<TSimpraType>>
    where TSimpraType : ISimpraType<TNetType>
{
    public List<TSimpraType> Value { get; }
    public static ISimpraType<List<TSimpraType>> NoValue => new SimpraList<TSimpraType, TNetType>(null);
    public bool HasValue { get; }
    public SimpraList(List<TSimpraType>? value)
    {
        Value = value ?? [];
        HasValue = value is not null;
    }

    public SimpraList(IEnumerable<TSimpraType>? value) : this(value?.ToList())
    {
    }

    // Sets or Gets the element at the given index.
    public TSimpraType this[SimpraNumber index]
    {
        get
        {
            var i = index - 1;
            return i >= 0 && i < Value.Count ? Value[i] : (TSimpraType)TSimpraType.NoValue;
        }
        set
        {
            // A write outside 1..length was ArgumentOutOfRangeException (finding F15). Reads stay safe (a missing value).
            var i = index - 1;
            if (Value is null || i < 0 || i >= Value.Count)
                throw new SimpraException($"List index {index} is outside the list (length {Value?.Count ?? 0}); a list element can only be written at 1..length");

            Value[i] = value;
        }
    }

    public static implicit operator string[]?(SimpraList<TSimpraType, TNetType> value) => value.HasValue ? value.Value.Select(x => x?.ToString() ?? string.Empty).ToArray() : null;
    public static implicit operator List<string>?(SimpraList<TSimpraType, TNetType> value) => value.HasValue ? value.Value.ConvertAll(x => x?.ToString() ?? string.Empty) : null;

    // Union
    // Every operation that makes a longer list checks SimpraCompilerOptions.MaxValueSize first (finding F2).
    public static SimpraList<TSimpraType, TNetType> operator +(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b)
    {
        ValueSizeLimit.Check(Count(a) + (long)Count(b), "list");
        return new(a.Value.Concat(b.Value));
    }

    /// <summary>
    /// <c>element + list</c>: the element is added at the end (as before), after the size check.
    /// </summary>
    internal static SimpraList<TSimpraType, TNetType> Prepend(TSimpraType element, SimpraList<TSimpraType, TNetType> list)
    {
        ValueSizeLimit.Check(Count(list) + 1L, "list");
        return new(list.Value.Concat([element]));
    }

    private static int Count(SimpraList<TSimpraType, TNetType> list) => list.Value?.Count ?? 0;
    // Difference (Except), [1, 2, 3] - [2, 3] = [1]
    public static SimpraList<TSimpraType, TNetType> operator -(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b) => new(a.Value.Except(b.Value));
    // Intersection, [1, 2, 3] * [2, 3] = [2, 3]
    public static SimpraList<TSimpraType, TNetType> operator *(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b) => new(a.Value.Intersect(b.Value));
    // Division is not defined on lists. It is reported when it runs, so a division in a branch that never runs is
    // harmless (Guarantee_G17_ListDivisionInUnreachedBranch_DoesNotThrow); finding F18: it was InvalidOperationException.
    public static SimpraList<TSimpraType, TNetType> operator /(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b) => throw new SimpraException("Lists cannot be divided");

    public static SimpraList<TSimpraType, TNetType> operator +(SimpraList<TSimpraType, TNetType> a, TSimpraType b) => Prepend(b, a);

    public static bool operator ==(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b) => a.Value.SequenceEqual(b.Value);
    public static bool operator !=(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b) => !(a == b);

    public SimpraList<TSimpraType, TNetType> AddAndAssign(TSimpraType value)
    {
        ValueSizeLimit.Check(Count(this) + 1L, "list");
        Value.Add(value);
        return this;
    }

    public SimpraList<TSimpraType, TNetType> AddAndAssign(SimpraList<TSimpraType, TNetType> value)
    {
        ValueSizeLimit.Check(Count(this) + (long)Count(value), "list");
        Value.AddRange(value.Value);
        return this;
    }

    public SimpraList<TSimpraType, TNetType> SubtractAndAssign(TSimpraType value) { Value.Remove(value); return this; }
    public SimpraList<TSimpraType, TNetType> SubtractAndAssign(SimpraList<TSimpraType, TNetType> value) { Value.RemoveAll(value.Contains); return this; }

    /// <summary>
    /// Determines if any element in the first list is contained in the second list.
    /// </summary>
    /// <returns>A <see cref="SimpraBool"/> indicating whether any element in the first list is contained in the second list.</returns>
    public static SimpraBool Any(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b) => a.Value.Exists(b.Value.Contains);

    /// <summary>
    /// Determines if all elements in the first list are contained in the second list.
    /// </summary>
    /// <returns>A <see cref="SimpraBool"/> indicating whether all elements in the first list are contained in the second list.</returns>
    public static SimpraBool All(SimpraList<TSimpraType, TNetType> a, SimpraList<TSimpraType, TNetType> b) => a.Value.All(b.Value.Contains);

    public bool Equals(SimpraList<TSimpraType, TNetType> other) => Equals(Value, other.Value);

    /// <inheritdoc />
    public override bool Equals(object? obj)
    {
        if (obj is not SimpraList<TSimpraType, TNetType> list)
            return false;

        if (!HasValue && !HasValue)
            return true;

        return HasValue && HasValue && Value.SequenceEqual(list.Value);
    }

    /// <inheritdoc />
    public override int GetHashCode() => HasValue ? Value.GetHashCode() : 0;

    /// <inheritdoc />
    public override string ToString() => !HasValue
        ? "[]"
        : $"[{string.Join(", ", Value.Select(x => x.ToString() ?? "null"))}]";

    internal bool Contains(TSimpraType value) => Value.Any(x => x.Value.Equals(value.Value));

}
