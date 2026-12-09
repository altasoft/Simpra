# AltaSoft.Simpra
[![Version](https://img.shields.io/nuget/v/AltaSoft.Simpra?label=Version&color=0c3c60&style=for-the-badge&logo=nuget)](https://www.nuget.org/profiles/AltaSoft)
[![Dot NET 10+](https://img.shields.io/static/v1?label=DOTNET&message=10%2B&color=0c3c60&style=for-the-badge)](https://dotnet.microsoft.com)

**Simpra** is a powerful expression language designed for evaluating dynamic expressions in .NET applications. It enables developers to execute logic dynamically within their applications, similar to how scripting languages work but optimized for business rules.

## Installation

To install **AltaSoft.Simpra**, use NuGet:

```sh
dotnet add package AltaSoft.Simpra
```

Or in your `.csproj` (see the NuGet badge above for the latest version):

```xml
<PackageReference Include="AltaSoft.Simpra" Version="2.1.5" />
```

## Features

- **Dynamic Expression Execution**: Evaluate expressions at runtime.
- **Rich Syntax**: Conditionals, arithmetic, lists, pattern matching, regex, membership, null checks.
- **Mutability Control**: Toggle between immutable and mutable execution.
- **String & List Operations**: Manipulate and aggregate data easily.
- **Custom Functions**: Extend with user-defined or async functions.
- **Safe Evaluation**: No loops, recursion, or external resource access. Scripts are untrusted input: a script cannot crash the host, run forever, exhaust memory, reach reflection or change the model unless you allow it. Formally verified with Lean 4, see [Safety and formal verification](#safety-and-formal-verification).

## Safety and formal verification

[![Lean model and proofs](https://img.shields.io/github/actions/workflow/status/altasoft/Simpra/lean.yml?branch=main&label=Lean%20proofs&style=for-the-badge)](https://github.com/altasoft/Simpra/actions/workflows/lean.yml)

Simpra is meant to run rules written by people you do not fully trust. Its safety is checked in two ways:

- **Machine-checked proofs.** A model of the language, written in the [Lean 4](https://lean-lang.org) proof assistant ([`formal/`](https://github.com/altasoft/Simpra/tree/main/formal)), mirrors the C# evaluator and type checker. The guarantees below are theorems about **every** script, not a sample of scripts. Lean checks each proof mechanically; there is no `sorry` (unproven step) in the model, and CI fails if one appears.
- **Tests against the real library.** Each guarantee has tests in [`tests/AltaSoft.Simpra.tests/Safety/`](https://github.com/altasoft/Simpra/tree/main/tests/AltaSoft.Simpra.tests/Safety), run through both `Execute` and `ExecuteAsync`. A shared corpus of 61 scripts with expected results is run by the Lean model and by both C# paths, and all three must agree, so the model cannot quietly drift from the library.

### What is guaranteed

The **Status** column says how each guarantee is established:

- **Proven:** a Lean theorem, with no hypotheses beyond the trusted assumptions listed below.
- **Proven, with conditions:** a Lean theorem whose conditions are given in the table.
- **Holds:** confirmed by C# tests. These guarantees concern the parser or the .NET runtime, which the model does not cover.

| | Guarantee: for every script… | Status | Lean proof | C# tests |
|---|---|---|---|---|
| G1 | It can reach only model properties, your functions object and the built-in functions. No files, network, processes, reflection or `GetType()` | Proven, with conditions (objects your functions return are trusted) | `G1_capability` | `CapabilityTests` |
| G2 | Under `Immutable`, the model is unchanged after the run | Proven for object properties. For lists, proven when the model's data matches its declared types (which C# ensures) | `G2_noModelWrites`, `G2_immutable`, `G2_modelListWriteRejected` | `ImmutabilityTests` |
| G3 | Under `Immutable`, `$mutable on` is rejected at compile time, even in a branch that never runs | Proven (at the top level and in the then-block of a top-level `if`) | `G3_mutableRejected`, `G3_mutableRejected_deadBranch` | `ImmutabilityTests` |
| G4 | It finishes. Each regex match stops after `RegexTimeout` | Proven | `G4_terminates` | `ResourceTests` |
| G5 | The number of evaluation steps is at most the script size: no exponential blow-up (a chained comparison such as `F() < 5 and > 0` evaluates `F()` once) | Proven | `G5_steps_size`, `G5_chained_linear` | `EvaluationCountTests` |
| G6 | No string or list it builds is larger than `MaxValueSize` | Proven | `G6_concat_bounded`, `G6_repeat_bounded` | `ResourceTests` |
| G7 | Compiling or running it never overflows the stack; a script that is too deep is rejected with a `SimpraException` | Holds (the parser is not modelled; the evaluator's depth is proven bounded) | `G7_depth` | `ResourceTests` (in a child process) |
| G9 | It never crashes the process; every failure is an exception you can catch, and a syntax error is a `SimpraException` with line and column | Holds | `G17_errorWhitelist` | `ErrorWhitelistTests` |
| G10 | A script that compiles never hits a type error while it runs | Proven, with conditions (the model matches its declared types; your functions return their declared types) | `G10_typeSound` | Conformance corpus |
| G11 | The same script, model and options always give the same result | Proven, with conditions (your functions are deterministic) | `G11_deterministic` | `DeterminismTests` |
| G12 | An undeclared variable, or a `let` that redeclares a variable or a model property, is a compile error | Proven for a top-level `return x` and `let`; reserved words as names tested | `G12_undeclared`, `G12_noRedeclare`, `G12_noRootShadow` | `ScopeTests` |
| G14 | `$mutable` and `$case_sensitive` affect only the code after them in the same run | Proven; nested runs tested | `G14_directiveScope`, `G14_nestedMutableRejected` | `DeterminismTests` |
| G15, G8 | Out-of-range indexes and missing dictionary keys never throw a raw .NET exception: reads give a missing value, invalid writes a `SimpraException` | Proven | `G15_listIndexOutOfRange`, `G15_dictRead`, `G15_substringErrors` | `ErrorWhitelistTests` |
| G16, G13 | A `null` in the model becomes a missing value, never a `NullReferenceException` | Proven | `G16_memberOfNull`, `G16_writeThroughNull` | `ErrorWhitelistTests`, `ScopeTests` |
| G17 | It can fail **only** with `SimpraException`, `OverflowException`, `DivideByZeroException`, or an exception thrown by your own code. No `NullReferenceException`, `InvalidOperationException`, `ArgumentOutOfRangeException` and so on | Proven, with the G10 conditions | `G17_errorWhitelist` | `ErrorWhitelistTests` |
| G18 | `number(…)` and `date(…)` fail only with a `SimpraException` naming the text (or `OverflowException` for a number too large) | Proven | `G18_number`, `G18_date` | `ErrorWhitelistTests` |
| G19 | `sum`, `length`, `any in` and `all in` on empty or missing lists give defined results | Proven | `G19_sum`, `G19_lengthMissing`, `G19_anyAllEmpty` | `ErrorWhitelistTests` |

The full statement of each guarantee, with its exact conditions, all theorem and test names and the 28 findings this work fixed, is in [formal/GUARANTEES.md](https://github.com/altasoft/Simpra/blob/main/formal/GUARANTEES.md).

### What you are trusted to provide

The guarantees assume:

- **Your model and functions are safe.** Public properties and methods of the model type and the functions object run as your code: if a function writes files or changes the model, the script can make it do so. Exceptions they throw reach the caller unchanged.
- **.NET behaves as documented** (`Regex`, `decimal`, `DateTime`).
- **The ANTLR parser matches the grammar.**
- **`ExecuteAsync` means the same as `Execute`.** The tests run every safety check on both.

### Limits

- The proofs are about the Lean model. That the C# library agrees with it is shown by the shared corpus and the tests, not proved.
- A proven step bound is not a time bound: one step can run a regex (limited by `RegexTimeout`) or build a large value (limited by `MaxValueSize`).
- Two behaviours are intentional:
  - A missing non-nullable value-type member (`decimal`, `bool`, `DateTime`) reads as `0`, `false` or `DateTime.MinValue`, and `has value` is true for it. Declare such members nullable (`decimal?`) if scripts must tell a missing value from 0.
  - Characters that start no token, such as `;`, are ignored.

To check the proofs yourself, install [elan](https://github.com/leanprover/elan) and run `lake build` in `formal/`; see [formal/README.md](https://github.com/altasoft/Simpra/blob/main/formal/README.md). Changes made by this work, including breaking ones, are listed in [CHANGELOG.md](https://github.com/altasoft/Simpra/blob/main/CHANGELOG.md).

## Language Specifics

### Literals & Comments

- **Numbers**: `10`, `2.5`
- **Booleans**: `true`, `false`
- **Strings**: `'single'` or `"double"` quoted. There are **no escape sequences**: a string cannot contain a backslash (`\`) or its own quote character.
- **Lists**: `[1, 2, 3]`, `['USD', 'EUR']`
- **Comments**: `# line comment` and `/* block comment */`
- There is **no `null` literal** — use `has value` to check for missing values.

### Supported Operators

- **Arithmetic**
  `+`, `-`, `*`, `/`, `//` (integer division), postfix `%` (percent), `min`, `max`
  ```simpra
  10 // 3     # 3
  50%         # 0.5
  5 min 2     # 2
  5 max 2     # 5
  ```

- **Comparison**
  `is`, `is not`, `<`, `<=`, `>`, `>=`
  ```simpra
  x is 10
  currency is not 'USD'
  a < b and < c   # chained comparison
  ```

- **Logical**
  `and`, `or`, `not`

- **Membership**
  `in`, `not in` test a single value against a list; `any in`, `all in`, `any not in`, `all not in` compare a list against a list (see [Extended Membership Operators](#extended-membership-operators)).
  ```simpra
  x in [1, 2, 3]
  x not in [1, 2, 3]
  ```

- **Pattern Matching**
  - `matches` (regular expression — matches anywhere in the string; use `^…$` to match the whole string)
  - `like` (SQL-like patterns: `%` matches any sequence, `_` matches a single character)
  - Both stop with a `SimpraException` after `SimpraCompilerOptions.RegexTimeout` (default 1 second); an invalid `matches` pattern is also a `SimpraException`
  ```simpra
  email matches '^[a-z]+@[a-z]+[.][a-z]+$'
  name like 'Jo%'
  ```
  Because strings cannot contain a backslash, use character classes instead of escapes in regular expressions (`[.]` instead of `\.`, `[0-9]` instead of `\d`).

- **Null Handling**
  `has value`
  ```simpra
  NullableAmount has value
  ```

---

### Control Flow

- **if … then … else if … else … end** (statement)
- **when … then … when … then … else … end** (expression; `else` is required)
- **return**

```simpra
if x > 10 then
    return 'big'
else if x > 5 then
    return 'medium'
else
    return 'small'
end
```

```simpra
let color = 'red'
return when color is 'red' then 'Stop'
       when color is 'green' then 'Go'
       else 'Unknown'
       end
```

---

### Directives

Simpra supports directives that influence evaluation of the code that follows them:

- **$mutable on/off** – Enables or disables assignment to **model properties** (local variables are always mutable). `$mutable on` is only allowed when `SimpraCompilerOptions.MutabilityOption` is `DefaultImmutable` or `DefaultMutable`; with the default `Immutable` option it throws a `SimpraException`. `$mutable on` must be at the top level of the script, not inside an `if` block: it takes effect when the script is compiled, so inside a branch it would also enable writes when the branch never runs. See [Compiler Options](#compiler-options).
- **$case_sensitive on/off** – Controls case sensitivity in string comparisons (`is`, `like`, `matches`).

Example:

```simpra
let str = 'abc'
$case_sensitive off
return str like 'A%'    # true
```

---

### Variables & Mutability

- **Local variables** declared with `let` are always mutable:
  ```simpra
  let x = 10
  x += 5      # 15
  x -= 2      # 13
  x = x * 2   # 26
  ```

- **Model properties are read-only by default.** To assign them, enable mutability in the compiler options and (unless the option is `DefaultMutable`) turn it on with `$mutable on`:

  ```simpra
  $mutable on
  Transfer.Amount = Transfer.Amount + 50
  ```

- **Lists of the model are read as copies.** Changing one in place (`Values[1] = 9`, `Values += 4`) would change only the copy, so it is a compile-time `SimpraException`. Copy it into a local variable to work on it, or (with mutability enabled) assign the whole list:

  ```simpra
  let l = Values
  l += 4                  # changes the local copy only
  $mutable on
  Values = Values + 4     # writes the model's list
  ```

---

### Lists

List indexes are **1-based**:

```simpra
let items = [10, 20, 30]
items[1]         # 10
items[3]         # 30
sum(items)       # 60
length(items)    # 3
```

An out-of-range index does not throw — for the list above, `items[0]` and `items[4]` return `0`.

---

### Functions & Access

- Function calls: `method('hi')`
- Properties: `obj.prop`
- Indexers: `list[1]`, `dictionary['key']`

---

### Chained Comparisons

Simpra supports chained comparison expressions without repeating the left-hand operand:

```simpra
let x = 5
return x > 0 and < 10    # true:  x > 0 and x < 10 (inside the range)
return x < 0 or > 3      # true:  x < 0 or x > 3   (outside the range)
```

This allows constructs like `a < b and < c` for concise range checks. The left operand is
evaluated once. `and` stops after a false first comparison and `or` after a true one, as the
ordinary `and`/`or` operators do.

---

### Built-in Functions

Simpra provides a set of internal functions out-of-the-box:

- **Math**
  - `abs(x)` – absolute value
  - `round(x)` – round to the nearest integer
  - `round(x, decimals)` – round to the given number of decimal places
  - For the smallest/largest of two values use the `min` / `max` **operators** (`a min b`, `a max b`).

- **Lists**
  - `sum(list)` – sum of values
  - `length(list)` – number of elements

- **Strings**
  - `length(str)` – number of characters
  - `substring(str, index)` – the character at a **1-based** position
  - `substring(str, index, count)` – `count` characters starting at a **1-based** position (`substring('hello', 2, 3)` is `'ell'`)

- **Conversion**
  - `number(str)` – converts a string (or boolean) to a number; a string that is not a number throws a `SimpraException` when the script runs (`number: 'abc' is not a number`); a missing string gives a missing number
  - `date(str)` – converts a string to a date; a string that is not a date throws a `SimpraException` when the script runs; a missing string gives a missing date
  - `string(x)` – converts a number, boolean or date to a string

---

### Extended Membership Operators

In addition to `in` and `not in`, Simpra supports `any in`, `all in`, `any not in`, and `all not in`. Both sides must be lists. Each `not` form is the negation of its positive form:

| Operator | Meaning |
|---|---|
| `a any in b` | at least one element of `a` is in `b` |
| `a all in b` | every element of `a` is in `b` |
| `a any not in b` | `not (a any in b)` — **no** element of `a` is in `b` |
| `a all not in b` | `not (a all in b)` — at least one element of `a` is not in `b` |

```simpra
let values = [1, 2, 3]

[2, 4] any in values       # true  (2 is in values)
[2, 4] all in values       # false (4 is not in values)
[4, 5] any not in values   # true  (neither 4 nor 5 is in values)
[2, 4] any not in values   # false (2 is in values)
[2, 4] all not in values   # true  (4 is not in values)
[1, 2] all not in values   # false (both are in values)
```

For a single value use `in` / `not in`: `2 in values`.

---

### Percent Operator

The `%` operator in Simpra is **postfix percent**, not modulus.

```simpra
50%     # 0.5
200%    # 2
```

This makes it easy to express percentages directly inside formulas.

---

### Reserved Words

The following words are keywords and cannot be used as variable names:
`let`, `if`, `then`, `else`, `end`, `when`, `return`, `true`, `false`, `is`, `not`, `in`, `and`, `or`, `min`, `max`, `matches`, `like`, `has`, `value`, `on`, `off`.

## Usage

The examples below use this model and functions class:

```csharp
public class Transfer
{
    public decimal Amount { get; set; }
    public string Currency { get; set; } = "";
}

public class TestModel
{
    public Transfer Transfer { get; set; } = new();
}

public class TestFunctions
{
    public string Upper(string str) => str.ToUpperInvariant();
}

var simpra = new Simpra();
var model = new TestModel { Transfer = new Transfer { Amount = 50, Currency = "USD" } };
```

The `compilerOptions` argument is passed as `null` (defaults) unless an example needs specific options — see [Compiler Options](#compiler-options).

A call `f(…)` in a script resolves to a built-in function, a public method of the model type, or a public method of the external functions object (`TestFunctions` above). `GetType`, `ToString`, `Equals`, `GetHashCode` and property accessors are never callable, and members of reflection types (`Type`, `Assembly`, …) are never readable.

### Evaluating Simple Expressions

```csharp
const string expression = "return Transfer.Amount * 2";
var result = simpra.Execute<int, TestModel>(model, expression, null);

Console.WriteLine(result); // Output: 100
```

### Conditionals & Logical Operators

```csharp
const string expression = """
let transfer = Transfer
return transfer.Amount > 100 and transfer.Currency is 'USD'
""";

var result = simpra.Execute<bool, TestModel>(model, expression, null);
Console.WriteLine(result); // Output: False
```

### Handling Lists & Aggregations

```csharp
const string expression = """
let values = [10, 20, 30]
return sum(values) / length(values)
""";

var result = simpra.Execute<decimal, TestModel>(model, expression, null);
Console.WriteLine(result); // Output: 20
```

### Using Regular Expressions

```csharp
const string expression = """
let code = 'abc123'
return code matches '^[a-zA-Z_][a-zA-Z_0-9]*$'
""";

var result = simpra.Execute<bool, TestModel>(model, expression, null);
Console.WriteLine(result); // Output: True
```

### Safe Division with `when`

```csharp
const string expression = """
let amount = Transfer.Amount
let divisor = 0
let result = when divisor is not 0 then amount / divisor else 0 end
return result
""";

var result = simpra.Execute<int, TestModel>(model, expression, null);
Console.WriteLine(result); // Output: 0
```

### String Manipulation

```csharp
const string expression = """
let str = 'hello'
return Upper(str) + ' WORLD'
""";

var result = simpra.Execute<string, TestModel, TestFunctions>(model, new TestFunctions(), expression);
Console.WriteLine(result); // Output: HELLO WORLD
```

### Arithmetic Operators (//, %, min, max)

```csharp
const string expression = """
let a = 10
let b = 3
let half = 50%
return [ a // b, half, a min b, a max b ]
""";

var result = simpra.Execute<List<decimal>, TestModel>(model, expression, null);
Console.WriteLine(string.Join(", ", result)); // Output: 3, 0.50, 3, 10
```

## Advanced Features

### Compiler Options

`SimpraCompilerOptions` controls how code is compiled. It is the `compilerOptions` argument of `Execute`, `ExecuteAsync`, `CompileCode` and `CompileAsyncCode`:

- The overloads **without** external functions (`Execute<TResult, TDataModel>`, `ExecuteAsync<TResult, TDataModel>`, `CompileCode<TResult, TDataModel>`, `CompileAsyncCode<TResult, TDataModel>`) require it — pass `null` to use the defaults, or an options instance. `ExecuteAsync<TResult, TDataModel>` also requires a `CancellationToken`.
- `Execute` / `ExecuteAsync` **with** external functions take it as an optional argument.

```csharp
// defaults (case-sensitive, immutable)
var result = simpra.Execute<bool, TestModel>(model, expression, null);

// custom options
var options = new SimpraCompilerOptions { StringComparisonOption = StringComparisonOption.IgnoreCase };
var result = simpra.Execute<bool, TestModel>(model, expression, options);
```

| Option | Values | Default |
|---|---|---|
| `MutabilityOption` | `Immutable` – model properties can never be assigned; `$mutable on` throws<br>`DefaultImmutable` – read-only until `$mutable on`<br>`DefaultMutable` – assignable unless `$mutable off` | `Immutable` |
| `StringComparisonOption` | `CaseSensitive`, `IgnoreCase` (can be changed in code with `$case_sensitive`) | `CaseSensitive` |
| `MaxNestingDepth` | The deepest nesting a script may use: parentheses, `[ ]`, unary operators, `has value`, `when`, function-call arguments, indexes and `if` blocks inside one another. A deeper script throws a `SimpraException` at compile time. Chains such as `a + b + c` or `a and b and c` are not nesting | `128` |
| `RegexTimeout` | The longest time one `matches` or `like` comparison may take; a longer one (e.g. a catastrophically backtracking pattern) throws a `SimpraException` | 1 second |
| `MaxValueSize` | The largest string (characters) or list (elements) a script may build with `+`, `*` or `+=`; a larger one throws a `SimpraException` before it is allocated. Values read from the model or returned by functions are not limited | `1048576` |

Compiling also checks the remaining stack, so a script too deep or too long for the stack (for example a chain of tens of thousands of terms) throws a `SimpraException` instead of crashing the process.

A syntax error is a `SimpraException` at compile time with the line and column (`Line:1, Column: 10. Syntax error: mismatched input '+=' expecting <EOF>`); nothing is written to the console. For compatibility, a `when` expression whose `end` is left out is still accepted where the expression clearly ends (`return when a then 1 else 2`), but not inside an `if` block; write the `end`.

### Mutability: Modifying Model Properties

```csharp
const string expression = """
$mutable on
Transfer.Amount = Transfer.Amount + 50
return true
""";

var options = new SimpraCompilerOptions { MutabilityOption = MutabilityOption.DefaultImmutable };
var model = new TestModel { Transfer = new Transfer { Amount = 100 } };
var result = simpra.Execute<bool, TestModel>(model, expression, options);

Console.WriteLine(result); // Output: True
Console.WriteLine(model.Transfer.Amount); // Output: 150
```

Without `MutabilityOption.DefaultImmutable` (or `DefaultMutable`), the `$mutable on` line throws a `SimpraException`.

### Custom Functions

You can define custom functions (instance or static) and use them in expressions:

```csharp
public class CustomFunctions
{
    public static string Reverse(string input) => new string(input.Reverse().ToArray());
}

const string expression = "return Reverse('hello')";
var result = simpra.Execute<string, TestModel, CustomFunctions>(model, new CustomFunctions(), expression);
Console.WriteLine(result); // Output: olleh
```

### Async Method Execution

Simpra supports calling asynchronous methods (`Task<T>` / `ValueTask<T>`) within expressions. The `Async` suffix may be omitted, and a trailing `CancellationToken` parameter is supplied automatically:

```csharp
public class AsyncFunctions
{
    public Task<int> GetExchangeRateAsync() => Task.FromResult(3);
}

const string expression = "return GetExchangeRate() * 10";
var result = await simpra.ExecuteAsync<int, TestModel, AsyncFunctions>(model, new AsyncFunctions(), expression);

Console.WriteLine(result); // Output: 30
```

### Compiling Once, Executing Many Times

`Execute` and `ExecuteAsync` parse and compile the code on every call. To evaluate the same code repeatedly, compile it once and reuse the delegate:

```csharp
var isLargeTransfer = simpra.CompileCode<bool, TestModel>("return Transfer.Amount > 1000", null);

var result = isLargeTransfer(model);
Console.WriteLine(result); // Output: False
```

## License

**AltaSoft.Simpra** is licensed under the MIT License.
