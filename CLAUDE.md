# Simpra: notes for AI agents

Simpra is a small expression language for business rules, compiled to .NET expression trees. A host
application passes a script, a model object and, optionally, an object of external functions.
**Scripts are untrusted input**: every change must keep the safety guarantees in
`formal/GUARANTEES.md`.

- **Language reference:** `README.md`.
- **User-visible changes:** `CHANGELOG.md`.

## Layout

| Path | What it is |
|---|---|
| `src/AltaSoft.Simpra/Simpra.cs` | Public entry points: `Execute`, `ExecuteAsync`, `CompileCode`, `CompileAsyncCode`. Also the compile pipeline: parse, nesting check, visit, compile |
| `src/AltaSoft.Simpra/G4/` | ANTLR grammar: `SimpraLexer.g4`, `SimpraParser.g4` |
| `src/AltaSoft.Simpra/ANTLR/` | Parser **generated** from the grammar and committed (see "Changing the grammar"). `SimpraParser.StackGuard.cs` is hand-written |
| `src/AltaSoft.Simpra/Visitor/` | `SimpraParserVisitor<TResult, TDataModel>`, which turns the parse tree into a `System.Linq.Expressions` tree. Split by area: `.assign.cs`, `.binary.cs`, `.tools.cs` |
| `src/AltaSoft.Simpra/Types/` | Run-time value types (`SimpraNumber`, `SimpraString`, `SimpraList`, `SimpraDate`, …) |
| `src/AltaSoft.Simpra/InternalLanguageFunctions.cs` | Built-in functions (`number`, `date`, `round`, `substring`, …) |
| `src/AltaSoft.Simpra/Async/` | Rewrites the expression tree into an async state machine for `ExecuteAsync` |
| `src/AltaSoft.Simpra/SyntaxErrors.cs`, `NestingDepth.cs`, `ValueSizeLimit.cs` | Safety limits: syntax errors become `SimpraException`; `MaxNestingDepth`; `MaxValueSize` |
| `tests/AltaSoft.Simpra.tests/` | xUnit tests. `Safety/` holds one class per area of the guarantees |
| `tests/AltaSoft.Simpra.Crash/` | Child process for the stack-overflow tests (a crash must not kill the test runner) |
| `formal/` | Lean 4 model of the language with proofs of the guarantees. Build and layout: `formal/README.md` |
| `formal/corpus/` | 61 scripts with `expected.json`. Lean and C# (`ConformanceTests`) must both produce exactly this file |

## Pipeline

`Simpra.ParseProgram` parses in two stages:

1. SLL prediction with `BailErrorStrategy`.
2. If that fails, full LL with `SimpraErrorStrategy` and `SyntaxErrorListener`. Syntax errors
   become `SimpraException`.

Then:

1. `NestingDepth.Check` rejects scripts nested deeper than `MaxNestingDepth`.
2. The visitor builds the expression tree. Any non-`SimpraException` it throws is wrapped in a
   `SimpraException` with the position.
3. The tree is compiled. For the async path, it first goes through `Async/`.

## Commands

```sh
dotnet build
dotnet test                                    # all tests, net10.0 and net11.0
dotnet test --filter "FullyQualifiedName~Safety"
cd formal && lake build                        # Lean proofs; must not print "declaration uses 'sorry'"
cd formal && lake env lean Simpra/ConformanceCheck.lean
```

CI runs only for pushes to `main` and PRs into `main`:

- `.github/workflows/dotnet.yml` runs on changes to `src/**`, `tests/**` and `formal/corpus/**`.
- `.github/workflows/lean.yml` runs on changes to `formal/**`.

## Rules

### Code style

- Follow `.editorconfig`, including `suggestion` rules.
- `.cs` files use CRLF.
- Never use primary constructors. Write an explicit constructor.

### Safety

A script may fail **only** with:

- `SimpraException`;
- `OverflowException`;
- `DivideByZeroException`;
- an exception thrown by host code.

Any other .NET exception a script can trigger is a bug (G17). Report script errors with
`SimpraException`, with a line and column when there is a parse context.

Do not add a switch that disables calling public model methods. Only `System.Object` members,
accessors and reflection types are blocked (G1).

### Tests

Every safety-relevant behaviour is tested on both `Execute` and `ExecuteAsync`. See
`Safety/SafetyRunner.cs` and `SafetyAssert.cs`.

- A guarantee test is named `Guarantee_G<n>_…` with trait `Category=SafetyGuarantee`.
- A confirmed bug not yet fixed is `Finding_F<n>_…` with trait `Category=SafetyOpenFinding`. It
  asserts the safe behaviour, so it fails until the bug is fixed. Then rename it to `Guarantee_…`.

### Behaviour changes

- Change the C# code.
- Mirror the change in the Lean model (`formal/Simpra/Eval.lean` and related files).
- Fix any theorem that breaks.
- Update `corpus/expected.json` if a corpus result changes.
- Update `formal/GUARANTEES.md`, `README.md` and `CHANGELOG.md`.

The Lean model must agree with C# on the corpus.

### Intended behaviour (do not "fix")

- A missing non-nullable value-type member reads as `0`, `false` or `DateTime.MinValue` (F11, F12).
- Characters that start no token, such as `;`, are ignored.
- Very deep nested `if` blocks with compound conditions parse slowly (F28, accepted).

## Changing the grammar

The parser in `ANTLR/` is generated and committed, and CI does **not** regenerate it.

1. Edit `G4/*.g4`.
2. Run `generate_csharp_classes.bat` from `src/AltaSoft.Simpra/` (it needs Java and uses
   `antlr-4.13.2-complete.jar`).
3. Post-process the generated files `SimpraLexer.cs`, `SimpraParser.cs`, `SimpraParserVisitor.cs`
   and `SimpraParserListener.cs`:
   - remove `[System.CLSCompliant(false)]`;
   - change `public partial class` and `public interface` to `internal`.

   Otherwise the parser becomes public API.
4. Lean does not model the parser (assumption H3). New syntax must be added to the model and the
   corpus by hand.
