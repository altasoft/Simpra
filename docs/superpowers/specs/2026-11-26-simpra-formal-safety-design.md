# Simpra Formal Safety Specification — Design

Date: 2026-11-26

## Intent

Produce a machine-checked (Lean 4) specification of the Simpra language and a set of
proven **safety guarantees**, each stated with the exact conditions under which it holds
and the attack/failure it rules out (e.g. "a script cannot write the model when
`MutabilityOption = Immutable`", "a script cannot run forever"). Where a guarantee does
*not* hold in the real C# implementation, we confirm it with a failing C# test before any
fix is discussed.

The output must be understandable by someone who will not read Lean: every theorem has a
plain-language statement in a guarantees document.

## Goals

1. A Lean 4 model of Simpra: AST, static checks (scoping, mutability, types), and a
   big-step evaluator with a resource-cost measure on values.
2. Proven theorems for every guarantee that holds, with explicit hypotheses.
3. For every guarantee that does not hold: a counterexample program (in Lean where
   expressible) **and** a failing C# xUnit test reproducing it against the real library.
4. A conformance corpus: example programs with expected results, evaluated both by the
   Lean model (`#eval`/`decide`) and by C# tests, to show the model matches reality.
5. `formal/GUARANTEES.md`: the human-readable catalogue — guarantee, conditions, what it
   prevents, proof link (theorem name) or bug link (test name).

## Non-goals

- Proving the C# compiler/ANTLR parser/.NET runtime correct. Model↔implementation
  agreement is evidence-based (conformance corpus), not proof.
- Modelling .NET regex semantics, decimal arithmetic bit-exactly, or culture-specific
  formatting. These are opaque/abstract in the model.
- Fixing bugs in this work. Fixes are separate, after the user decides per bug.

## Anti-goals

- Theorems that are true of the model but silently false of the implementation (that
  would give false assurance). Every abstraction that hides a real risk must appear as an
  explicit hypothesis or a "trusted assumption" in GUARANTEES.md.
- Lean code nobody on the team can follow: keep the model small and commented.

## Constraints

- Lean toolchain already installed: `leanprover/lean4:v4.29.1`. Pin it in
  `formal/lean-toolchain`. No Mathlib unless a proof genuinely needs it (keeps build fast).
- C# tests go in `tests/AltaSoft.Simpra.tests` and follow the repo `.editorconfig`
  (no primary constructors).
- Bug-confirming tests must not crash the test host: stack-overflow / OOM repros run in a
  child process or are guarded (e.g. size-capped variants that demonstrate growth) so the
  suite stays runnable.

## Approaches considered

1. **Lean model + shared conformance corpus (chosen).** Proves what holds, produces
   counterexamples for what doesn't, small example set ties model to C#.
2. Lean model + randomized differential testing. Stronger model↔C# evidence, ~2× effort.
   Kept as a follow-up.
3. Lean theorems without a cost measure. Cheaper but cannot express memory/stack bounds,
   which are the most interesting guarantees.

User picked 1.

## Guarantee catalogue (to prove or refute)

| # | Guarantee | Expected status (unconfirmed) |
|---|---|---|
| G1 | **Capability confinement**: a script can only reach the data model, the external functions object, and built-ins. No file/network/process/reflection/type-loading. Grammar has no `obj.method()`, only `f(args)` on the functions class + builtins, and public-property reads. | Holds, conditional on host members being safe (trusted assumption H1) |
| G2 | **Immutability**: with `Immutable` (or `DefaultImmutable` without `$mutable on`) the model is unchanged after execution. | **Suspected holes**: check only rejects `MemberAccess` targets — indexer assignment `Model.List[1] = x` and `let l = Model.List; l += x` (`AddAndAssign` mutates in place) |
| G3 | **`$mutable on` rejected** under `Immutable`. | Holds |
| G4 | **Termination**: every program terminates (no loops, recursion, or user functions). | Holds in model; **regex `matches` has no timeout** (ReDoS) — termination ≠ bounded time |
| G5 | **Linear time**: evaluation steps bounded by a function of program size (excluding regex and host calls). | Model: steps ≤ |program|; but operations on large values (string concat, list ops) are not O(1) — see G6 |
| G6 | **Bounded memory**: value sizes bounded linearly in program size. | **Suspected false**: `a = a + a` repeated n times → 2ⁿ length; same for lists |
| G7 | **No stack overflow**: nesting depth of evaluation bounded. | Model: depth ≤ AST depth. **Suspected implementation hole**: deeply nested source overflows recursive parser/visitor → uncatchable process crash |
| G8 | **No invalid element access**: list index out of range yields the documented default, never an exception. | Holds by design; `substring` bounds to verify |
| G9 | **Failures are catchable exceptions**, never process crashes: division by zero, `round(x, 100)`, bad `number('abc')`, `date('x')`. | To verify each |
| G10 | **Type safety / no stuck states**: a program that passes static checks never hits an "impossible" runtime type error. | To prove in model |
| G11 | **Determinism**: same inputs → same result. | Holds modulo culture (`string()`, `date()`, `number()` parsing) and host functions |
| G12 | **Scope safety**: no use of undeclared variables, no reserved-word identifiers, `let` shadowing behaviour well-defined. | To prove |
| G13 | **Missing-value safety** (`has value`, NoValue propagation): no null-reference exceptions from absent values. | To verify against `NullSafetyTests` |
| G14 | **Directive scoping**: `$case_sensitive` / `$mutable` affect only code after them, and do not leak across executions (thread/async-local state). | To verify — `StringComparisonContext` uses static/async-local state |

| G15 | **Safe indexing, all forms**: list index (0, negative, > length, fractional, missing value), dictionary missing key (uses `TryGetValue`), `substring` with out-of-range index/count, indexing a missing-value list — none throw `IndexOutOfRangeException` / `ArgumentOutOfRangeException` / `KeyNotFoundException`. | To verify each form |
| G16 | **No `NullReferenceException` from script code**: null model sub-objects (`Model.A.B` where `A` is null), null strings/lists from the host, null elements inside host lists, null dictionary values — all become missing values. Only exception: a host function that throws internally (H1). | To verify each form |
| G17 | **Exception whitelist**: the only exceptions a script can cause are `SimpraException` (compile time), exceptions thrown inside host functions/properties (H1), and an explicit, documented list of runtime errors (e.g. overflow, division by zero — whatever G9 finds). No `InvalidCastException`, `NullReferenceException`, `IndexOutOfRangeException`, `InvalidOperationException` from the runtime. | To verify; G15/G16 are special cases |
| G18 | **Safe conversions**: `number('abc')`, `date('x')`, implicit conversions between Simpra and host types never throw an undocumented exception. | To verify |
| G19 | **Empty / missing aggregates**: `sum([])`, `length` of missing list, `any in`/`all in` with empty or missing lists have defined results. | To verify |

In the Lean model, G15–G19 are corollaries of G10 (no stuck states): every evaluator
case returns either a value or one of the whitelisted errors, so the theorem is literally
"the error type has only these constructors and `eval` never produces anything else".

Trusted assumptions (stated, not proven):
- H1: host model properties and external functions do not themselves perform unsafe work.
- H2: .NET `Regex`, `decimal`, `DateTime` behave as documented.
- H3: ANTLR parse tree matches the grammar (model starts from AST).

## Lean model design (builder decides details)

```
formal/
  lean-toolchain, lakefile.toml
  Simpra/Syntax.lean       -- AST mirroring SimpraParser.g4 (Expr, Stmt, Program)
  Simpra/Value.lean        -- Value: num (abstract decimal) | str | bool | date | list | none
  Simpra/Host.lean         -- abstract host: model as property tree, functions as opaque total fns
  Simpra/Static.lean       -- scope + mutability checks (mirrors visitor's compile-time rejects)
  Simpra/Eval.lean         -- structural-recursion evaluator: Except Error (Value × Model × Effects)
  Simpra/Cost.lean         -- size/depth measures on values and AST
  Simpra/Theorems/*.lean   -- one file per guarantee
  Simpra/Counterexamples.lean
  Simpra/Conformance.lean  -- corpus programs + expected results
GUARANTEES.md
```

Key modelling choices:
- Evaluator is defined by structural recursion, so Lean itself certifies termination (G4).
- Effects are an explicit trace (model writes, host calls, regex calls). Capability (G1)
  and immutability (G2) become theorems about the trace.
- Regex and host functions are opaque parameters; theorems are quantified over them.
- Mutation via list aliasing is modelled with a heap of list references so G2's suspected
  hole is expressible (a value-semantics model would hide it — anti-goal).

## Bug confirmation

For each suspected hole: write a C# test named `Safety_<Guarantee>_<Scenario>` that shows
the violation (asserts the *safe* behaviour, so it fails today), mark it with a
`[Trait("Category","SafetyFinding")]`, and record it in GUARANTEES.md. Crash-class repros
(stack overflow, OOM) run out-of-process or use a size-capped growth demonstration.

## Proposed hardening (ideas beyond the proofs — user decides, not in this work)

These would turn conditional guarantees into unconditional ones; Lean would then prove the
limits are sufficient:
1. **Resource limits in `SimpraCompilerOptions`**: regex timeout, max parse nesting depth,
   max string length / list length at runtime → closes G4/G6/G7.
2. **Static cost analysis**: a compile-time pass computing an upper bound on value sizes
   (doubling chains are detectable); reject over budget. Soundness proven in Lean.
3. **Capability manifest**: generate (via the existing Metadata project) the full list of
   reachable host members for a model/functions type, for auditors to review — makes H1
   reviewable.
4. **Immutable views**: hand scripts read-only wrappers / copies of model collections so G2
   holds by construction.
5. Randomized differential testing (approach 2) once the model is stable.

## Threat model (proposed — needs user confirmation)

- **Attacker**: the script author. Script source is untrusted.
- **Trusted**: the host application, its model/functions types, and the
  `SimpraCompilerOptions` it passes.
- **Compile time counts**: parsing, visiting and `Expression.Compile` on hostile source are
  in scope for G5/G6/G7 (a crash during compile is as bad as one during run).
- **Compile once, run many**: a compiled delegate may be reused across executions and
  threads; G14 covers leakage between runs of the same delegate.

## Decisions made by the designer (calls, correctable)

- **Finding tests stay green in CI**: each bug-confirming test asserts the *current unsafe
  behaviour* (characterization test), named `Finding_<Guarantee>_<Scenario>`, with
  `[Trait("Category","SafetyFinding")]` and a comment stating the safe behaviour. When a
  bug is fixed the test flips and is rewritten as a guarantee test. No pipeline change,
  nothing blocks releases. Crash-class repros (stack overflow, OOM) are demonstrated
  in-process with capped sizes (show the exponential growth / required depth), plus one
  out-of-process repro that is `Skip`ped by default with instructions to run manually.
- **Async path in scope**: the conformance corpus and finding tests run through both
  `Execute` and `ExecuteAsync` (xUnit theory parameter). Trusted assumption **H4**: the
  async rewriter preserves the sync semantics (evidenced by the corpus, not proven).
- **Numbers**: modelled as exact rationals with a range check against .NET `decimal`
  max (±79228162514264337593543950335) that raises an overflow error — so G9's overflow
  case is expressible and corpus results are computable. `round` uses banker's rounding
  (matches `Math.Round(decimal)`). Precision loss beyond 28 digits is not modelled
  (trusted assumption H2); corpus avoids such values.
- **Lean in CI**: local-only check (`lake build` in `formal/`) for now; adding a workflow
  is a follow-up.

## Left to the builder

Exact Lean encodings, proof tactics, corpus size (aim ~30 programs covering every grammar
rule), how crash-class repros are isolated.
