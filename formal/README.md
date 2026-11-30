# Simpra formal model

A Lean 4 model of the Simpra language with machine-checked safety theorems. The results, in plain
language, are in [GUARANTEES.md](GUARANTEES.md). This file explains how to build and check them.

## Build

1. Install [elan](https://github.com/leanprover/elan), the Lean toolchain manager. It reads
   `lean-toolchain` (`leanprover/lean4:v4.29.1`) and downloads that version on first use. No
   Mathlib is needed.
2. Build from this directory:

   ```sh
   cd formal
   lake build
   ```

   A cold build takes about a minute. Success means every theorem is proved and every `#guard`
   test passes. There is no `sorry`, `admit`, `axiom` or `native_decide` in `Simpra/`.

Run `lake build` from `formal/`: `ConformanceCheck.lean` reads `corpus/expected.json` by a path
relative to the current directory. Lake does not track that file, so after editing only
`expected.json`, re-check it with `lake env lean Simpra/ConformanceCheck.lean`.

## Layout

| Path | Contents |
|---|---|
| `Simpra/Syntax.lean`, `Value.lean`, `Decimal.lean`, `Types.lean` | Syntax tree, run-time values, exact rationals standing in for `decimal`, static types |
| `Simpra/Host.lean` | The host: model heap, host functions and regex as opaque parameters, effect trace |
| `Simpra/Error.lean` | Error kinds (the G17 whitelist) |
| `Simpra/Eval.lean`, `Simpra/Eval/` | The evaluator (`run`), primitive operations, the compile-time checks (`typecheck`) |
| `Simpra/Cost.lean` | Step and depth counts, program size (G5, G7) |
| `Simpra/Theorems/Core.lean` | G3, G4, G10 witness, G11, G12, G14 (`$mutable`), G15–G19 |
| `Simpra/Theorems/Soundness.lean` | `G10_typeSound` (supported by `Basic`, `Ops`, `ExprSound`, `StmtSound`, `BlockSound`, `TcFacts`, `TcStatic`) |
| `Simpra/Theorems/Capability.lean` | G1, G2, G14 |
| `Simpra/Theorems/Resources.lean` | G5, G6 (linear fragment), G7 |
| `Simpra/Counterexamples.lean` | Proved counterexamples and model reproductions of C# findings |
| `Simpra/Conformance.lean`, `ConformanceCheck.lean`, `corpus/` | The 61-program conformance corpus and its expected results |
| `Simpra/Tests/` | `#guard` unit tests of the model |

## C# safety tests

The matching C# tests are in `tests/AltaSoft.Simpra.tests/Safety/`. Each runs through `Execute`
and `ExecuteAsync`. From the repository root:

```sh
# open findings (assert the safe behaviour, so they fail until fixed; none are open now)
dotnet test tests/AltaSoft.Simpra.tests --filter "Category=SafetyOpenFinding"
# guarantees that hold
dotnet test tests/AltaSoft.Simpra.tests --filter "Category=SafetyGuarantee"
# all safety tests, including the conformance corpus (which has no category)
dotnet test tests/AltaSoft.Simpra.tests --filter "FullyQualifiedName~Safety"
```

The stack-overflow tests start `tests/AltaSoft.Simpra.Crash` as a child process. It is built with
the test project; it must be built in the same configuration (Debug or Release).
