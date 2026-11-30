# Changelog

## Unreleased

Safety hardening based on a formal analysis of the language (Lean model and proofs in
[`formal/`](formal/), the full list of guarantees and findings in
[`formal/GUARANTEES.md`](formal/GUARANTEES.md)). Finding numbers (F1–F28) refer to that document.
The README has a new section, [Safety and formal verification](README.md#safety-and-formal-verification),
which lists every guarantee with the Lean theorem and tests behind it. The Lean proofs now run in
CI (`.github/workflows/lean.yml`).

**This release contains breaking changes.** Some scripts that compiled before are now rejected,
a few give a different result, and several failures throw a different exception type. Scan stored
scripts before upgrading (see [Checking existing scripts](#checking-existing-scripts)).

### Results that change without an error

Review these first: the script still runs, but the answer can differ.

| Change | Before | Now |
|---|---|---|
| Chained comparison with `or`, e.g. `Amount < 10 or > 40` (F27) | Evaluated as **and** (Amount = 50 gave `false`) | Evaluated as **or** (`true`) |
| A function call in the middle of a chained comparison, e.g. `F() < 5 and > 0` (F5) | `F()` was called twice, and 2ⁿ times when nested | Called once; same result, but host functions with side effects run fewer times |
| Case sensitivity after a host function runs another Simpra script (F9) | The outer script could become case-sensitive | The outer script keeps its own setting |
| `substring('abc', 2, 2147483647)` (F17) | `ArgumentOutOfRangeException` | `'bc'` |
| Dictionary read with a missing (null) key, `D[NullStr]` (F17) | `ArgumentNullException` | Missing value |
| `'a' * -1` (F18) | `ArgumentOutOfRangeException` | `''` |
| Empty `if` / `else` blocks with `ExecuteAsync` (F14) | Failed to compile on the async path | Compile and run as on the sync path |

### Scripts rejected at compile time

Each of these now throws `SimpraException` when the script is compiled, usually with the line
and column.

- **Syntax errors** (F26). They were printed to the console and silently repaired, so
  `return 1 += 2` returned 1. The message now gives the position, e.g.
  `Line:1, Column: 10. Syntax error: mismatched input '+=' expecting <EOF>`.
  - A `when` expression without its `end` is still accepted where the expression clearly ends
    (`return when a then 1 else 2`).
  - Inside an `if` block a `when` without `end` is now rejected. Before, the whole script was
    parsed as empty and returned `null`.
- **`$mutable on` that is not at the top level** (F6), e.g. inside an `if`. It took effect at
  compile time, so a branch that never ran still enabled writes.
- **In-place writes to a list of the model** (F10): `Values[1] = 9`, `Values += 4`,
  `Values -= 1`. They changed a copy, so the write was lost. Copy the list into a local variable,
  or assign the whole list.
- **`System.Object` members and property accessors** (F7, F13, F25): `GetType()`, `ToString()`,
  `Equals(…)`, `GetHashCode()`, `get_Amount()`, `set_Amount(…)`. Use `string(x)` instead of
  `ToString()`. Ordinary public methods of the model stay callable.
- **Members of a reflection type** (F8), e.g. a property of type `System.Type`
  (`T.Assembly.Location`).
- **Nesting deeper than `MaxNestingDepth`** (default 128) (F1). Very deep scripts crashed the
  process with a stack overflow.
- **Type errors** keep failing at compile time, but as `SimpraException` with a position instead
  of `InvalidOperationException`, `ArgumentException` or `NullReferenceException` (F20, F22–F24).
  Examples: `not 5`, `when true then 1 else 'a' end`, `let return = 1`, the literal `[]`.

### Failures at run time

| Script | Before | Now |
|---|---|---|
| `number('abc')`, `date('x')` (F19) | `FormatException` | `SimpraException`: `number: 'abc' is not a number`. A missing string still gives a missing value |
| A string or list longer than `MaxValueSize` (default 1 048 576) built with `+`, `*` or `+=` (F2, F3) | Grew until `OutOfMemoryException` | `SimpraException` before the memory is allocated |
| `matches` / `like` running longer than `RegexTimeout` (default 1 s) (F4) | Could run for hours | `SimpraException` |
| `matches` with an invalid pattern (F21) | `RegexParseException` | `SimpraException` |
| List index write out of range, or on a missing list (F15) | `ArgumentOutOfRangeException` | `SimpraException` |
| Write through a missing object, `NullChild.Name = 'x'` (F16) | `NullReferenceException` | `SimpraException` with position |
| `round(x, d)` with `d` outside 0..28 (F18) | `ArgumentOutOfRangeException` | `SimpraException` |
| List division `a / a` (F18) | `InvalidOperationException` | `SimpraException` |
| Date `+` / `-` out of range (F18) | `ArgumentOutOfRangeException` | `OverflowException` |

### For host developers

- **Exceptions.** A script can now only throw `SimpraException`, `OverflowException`,
  `DivideByZeroException`, or an exception thrown by a host method. Code that catches
  `FormatException`, `ArgumentOutOfRangeException`, `InvalidOperationException`,
  `ArgumentException` or `NullReferenceException` from Simpra should catch `SimpraException`.
- **No console output.** The parser no longer writes syntax errors to the console.
- **New options** on `SimpraCompilerOptions`:

  | Option | Default | Limits |
  |---|---|---|
  | `MaxNestingDepth` | `128` (`DefaultMaxNestingDepth`) | Nesting of parentheses, `when`, `if` blocks, function arguments and similar |
  | `MaxValueSize` | `1 048 576` (`DefaultMaxValueSize`) | Length of a string or list a script builds; values from the model are not limited |
  | `RegexTimeout` | 1 second (`DefaultRegexTimeout`) | Time of one `matches` or `like` comparison |

- **New `SimpraException` constructors:** `(ParserRuleContext, string, Exception)`,
  `(int line, int column, string)`, `(string)`, `(string, Exception)`.

### Unchanged, worth knowing

- Characters that start no token are ignored, so `return 1;` still returns 1 (by decision; a `;`
  at the end of a line stays harmless).
- A missing dictionary key or a null parent of a non-nullable value type (`decimal`, `bool`,
  `DateTime`) still reads as `0`, `false` or `DateTime.MinValue`, not as missing (F11, F12,
  intended).
- Extremely deep nested `if` blocks (around 100 levels) with conditions such as `a > 1 and b`
  still compile slowly (F28, accepted; realistic depths take milliseconds).

### Checking existing scripts

Compile every stored script with the new version and collect the `SimpraException`s:

```csharp
var simpra = new Simpra();
foreach (var (id, script) in LoadScripts())
{
    try
    {
        simpra.CompileCode<object, YourModel>(script, options);
    }
    catch (SimpraException e)
    {
        Console.WriteLine($"{id}: {e.Message}");
    }
}
```

Every message is a script that stops compiling. Messages containing `Syntax error:` are scripts
the old version silently repaired. Also search the scripts for chained comparisons with `or`
(`or <`, `or >`, `or <=`, `or >=`), whose result changes.
