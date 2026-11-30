using System;

namespace AltaSoft.Simpra;

/// <summary>
/// Specifies the mutability options for the compiler.
/// </summary>
public enum MutabilityOption
{
    /// <summary>
    /// Indicates that the object is immutable and cannot be made mutable. Default.
    /// </summary>
    Immutable,

    /// <summary>
    /// Indicates that the object is immutable by default, but can be made mutable.
    /// </summary>
    DefaultImmutable,

    /// <summary>
    /// Indicates that the object is mutable by default. Can be made immutable.
    /// </summary>
    DefaultMutable
}

/// <summary>
/// Specifies the string comparison options for the compiler.
/// </summary>
public enum StringComparisonOption
{
    /// <summary>
    /// Indicates that the string comparison is case-sensitive.
    /// </summary>
    CaseSensitive,

    /// <summary>
    /// Indicates that the string comparison ignores case.
    /// </summary>
    IgnoreCase
}

/// <summary>
/// Represents the compiler options.
/// Default values are:
/// CaseSensitive, Immutable
/// </summary>
public class SimpraCompilerOptions
{
    /// <summary>
    /// Gets or sets the string comparison option.
    /// </summary>
    public StringComparisonOption StringComparisonOption { get; set; } = StringComparisonOption.CaseSensitive;

    /// <summary>
    /// Gets or sets the mutability option.
    /// </summary>
    public MutabilityOption MutabilityOption { get; set; } = MutabilityOption.Immutable;

    /// <summary>
    /// The default of <see cref="MaxNestingDepth"/>.
    /// </summary>
    public const int DefaultMaxNestingDepth = 128;

    /// <summary>
    /// Gets or sets the maximum nesting depth of a script: parentheses, list literals, unary operators,
    /// <c>has value</c>, <c>when</c> expressions, function-call arguments, indexes and <c>if</c> blocks, each nested
    /// inside another. A deeper script is rejected with a <see cref="SimpraException"/> at compile time.
    /// Chains such as <c>a + b + c</c> or <c>a and b and c</c> do not count as nesting.
    /// Default: <see cref="DefaultMaxNestingDepth"/> (128).
    /// </summary>
    /// <remarks>
    /// The limit keeps compilation well inside the stack: without it, a script nested a few hundred levels deep
    /// crashed the process with an uncatchable stack overflow. Compilation also checks the remaining stack, so
    /// a script that is too deep for the stack in another way (e.g. a very long chain) is also rejected with a
    /// <see cref="SimpraException"/> instead of crashing.
    /// </remarks>
    public int MaxNestingDepth
    {
        get => _maxNestingDepth;
        set => _maxNestingDepth = value > 0 ? value : throw new ArgumentOutOfRangeException(nameof(value), value, "The maximum nesting depth must be positive.");
    }

    private int _maxNestingDepth = DefaultMaxNestingDepth;

    /// <summary>
    /// The default of <see cref="RegexTimeout"/>: one second.
    /// </summary>
    public static readonly TimeSpan DefaultRegexTimeout = TimeSpan.FromSeconds(1);

    /// <summary>
    /// Gets or sets the longest time one <c>matches</c> or <c>like</c> comparison may take. A pattern that runs longer
    /// (for example a catastrophically backtracking regex such as <c>'^(a+)+$'</c>) stops the script with a
    /// <see cref="SimpraException"/>. Default: <see cref="DefaultRegexTimeout"/> (1 second).
    /// </summary>
    public TimeSpan RegexTimeout
    {
        get => _regexTimeout;
        set => _regexTimeout = value > TimeSpan.Zero ? value : throw new ArgumentOutOfRangeException(nameof(value), value, "The regex timeout must be positive.");
    }

    private TimeSpan _regexTimeout = DefaultRegexTimeout;

    /// <summary>
    /// The default of <see cref="MaxValueSize"/>: 1 048 576.
    /// </summary>
    public const int DefaultMaxValueSize = 1_048_576;

    /// <summary>
    /// Gets or sets the largest string (in characters) or list (in elements) a script may build with <c>+</c>,
    /// <c>*</c> or <c>+=</c>. A larger one stops the script with a <see cref="SimpraException"/> before it is
    /// allocated. Values read from the model or returned by host functions are not limited.
    /// Default: <see cref="DefaultMaxValueSize"/> (1 048 576).
    /// </summary>
    /// <remarks>
    /// Without a limit, a script of a few lines (<c>a = a + a</c> repeated) or three tokens (<c>'x' * 2000000000</c>)
    /// could exhaust the host's memory. A script has no loops, so it creates at most one value per evaluation step, and
    /// the memory a run allocates is at most about its size times this limit.
    /// </remarks>
    public int MaxValueSize
    {
        get => _maxValueSize;
        set => _maxValueSize = value > 0 ? value : throw new ArgumentOutOfRangeException(nameof(value), value, "The maximum value size must be positive.");
    }

    private int _maxValueSize = DefaultMaxValueSize;
}

/// <summary>
/// Represents the active compiler options.
/// </summary>
internal sealed class ActiveCompilerOptions
{
    /// <summary>
    /// Gets or sets a value indicating whether the string comparison is case-sensitive.
    /// </summary>
    public bool IsCaseSensitive { get; set; }

    /// <summary>
    /// Gets or sets a value indicating whether the object is mutable.
    /// </summary>
    public bool IsMutable { get; set; }

    /// <summary>
    /// Gets or sets a value indicating whether the object can be made mutable.
    /// </summary>
    public bool CanEnableMutable { get; set; }

    /// <summary>
    /// Gets the largest string or list a script may build.
    /// </summary>
    public int MaxValueSize { get; } = SimpraCompilerOptions.DefaultMaxValueSize;

    /// <summary>
    /// Gets the longest time one <c>matches</c> or <c>like</c> comparison may take.
    /// </summary>
    public TimeSpan RegexTimeout { get; }

    /// <summary>
    /// Initializes a new instance of the <see cref="ActiveCompilerOptions"/> class.
    /// </summary>
    /// <param name="compilerOptions">The compiler options.</param>
    public ActiveCompilerOptions(SimpraCompilerOptions? compilerOptions)
    {
        IsCaseSensitive = true;
        IsMutable = false;
        CanEnableMutable = false;
        RegexTimeout = SimpraCompilerOptions.DefaultRegexTimeout;

        if (compilerOptions is null)
            return;

        IsCaseSensitive = compilerOptions.StringComparisonOption != StringComparisonOption.IgnoreCase;
        IsMutable = compilerOptions.MutabilityOption == MutabilityOption.DefaultMutable;
        CanEnableMutable = compilerOptions.MutabilityOption != MutabilityOption.Immutable;
        RegexTimeout = compilerOptions.RegexTimeout;
        MaxValueSize = compilerOptions.MaxValueSize;
    }
}
