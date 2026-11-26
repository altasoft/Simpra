# Simpra Formal Safety Specification Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Lean 4 model of Simpra with proven safety guarantees G1–G19, counterexamples for the ones that fail, C# tests confirming every finding against the real library, and a plain-language `formal/GUARANTEES.md`.

**Architecture:** `formal/` is a standalone Lake project (no Mathlib). The model mirrors the *implementation* — including its suspected holes (member-access-only mutability check, in-place `+=` on shared lists) — so counterexamples are real. C# side adds a conformance corpus and per-guarantee probe tests to the existing xUnit project, run through both `Execute` and `ExecuteAsync`.

**Tech Stack:** Lean 4 `leanprover/lean4:v4.29.1` (installed), Lake; C# / xUnit, net10.0 + net11.0.

**Spec:** `docs/superpowers/specs/2026-11-26-simpra-formal-safety-design.md` — read it first; guarantee numbers G1–G19 and assumptions H1–H4 come from it.

## Global Constraints

- Work on branch `feature/formal-safety`, never on `main`.
- Lean: pin `leanprover/lean4:v4.29.1` in `formal/lean-toolchain`; no Mathlib; no `sorry`/`admit`/`axiom` in finished files except the opaque host/regex parameters declared in `Host.lean`.
- Numbers: exact rationals implemented in `Decimal.lean` as normalized `Int × Nat` (numerator, positive denominator) — Lean core has no `Rat`, and we avoid Mathlib/Batteries with overflow error when `|x| > 79228162514264337593543950335`; `round` = banker's rounding.
- C#: follow `.editorconfig`; no primary constructors; file-scoped namespace `AltaSoft.Simpra.Tests.Safety`; `var` allowed.
- Finding tests: name `Finding_G<n>_<Scenario>`, `[Trait("Category","SafetyFinding")]`, assert *current unsafe* behaviour, comment `// SAFE BEHAVIOUR: ...`. Holding guarantees: `Guarantee_G<n>_<Scenario>`, `[Trait("Category","SafetyGuarantee")]`.
- Every C# safety test runs both sync and async via `[Theory] [InlineData(false)] [InlineData(true)]` using `SafetyRunner.Run` (Task 6).
- Never let a test crash the test host: stack-overflow repro runs out-of-process and is `Skip`ped by default; memory/regex repros use capped sizes and assert growth/time ratios.
- No changes to `src/` in this work.

## Review Focus

1. Model faithfulness for list aliasing: `let l = Model.List; l += 1` must mutate the model in Lean too (heap model), otherwise G2 is falsely "proven". Test in Task 3 Step 1.
2. Indexer assignment `Model.Values[1] = 5` under `Immutable` — the C# mutability check only inspects `MemberAccess`; probe in Task 7.
3. Async path divergence: a guarantee holding in `Execute` but not `ExecuteAsync` (e.g. directive state leaking via `AsyncLocal`); every probe runs both (Task 7).
4. Compile-time crashes on hostile source (deep nesting) — compile counts per threat model; probe in Task 8.
5. Culture-dependent results (`string(1.5)`, `date('01/02/2026')`) under `de-DE` vs `en-US`; probe G11 in Task 7 with `CultureInfo.CurrentCulture` switched.

---

### Task 1: Lean project scaffold, syntax and values

**Files:**
- Create: `formal/lean-toolchain`, `formal/lakefile.toml`, `formal/Simpra.lean` (imports all modules), `formal/Simpra/Syntax.lean`, `formal/Simpra/Value.lean`, `formal/Simpra/Decimal.lean`, `formal/.gitignore` (`.lake/`)

**Interfaces:**
- Produces:
  - `inductive Expr` with one constructor per `exp`/`objectref` alternative in `src/AltaSoft.Simpra/G4/SimpraParser.g4`: `bool`, `num (q : Dec)`, `str`, `list (es : List Expr)`, `var (x : String)`, `call (f : String) (args : List Expr)`, `member (e : Expr) (p : String)`, `index (e i : Expr)`, `hasValue`, `unary (op : UnOp)`, `percent`, `binary (op : BinOp)`, `chained (e : Expr) (l : CmpOp) (a : Expr) (conj : Conj) (r : CmpOp) (b : Expr)`, `cmp`, `and`, `or`, `when (arms : List (Expr × Expr)) (els : Expr)`.
  - `inductive Stmt`: `letDecl x e`, `assign (lhs : Expr) e`, `ret e`, `ifElse (arms : List (Expr × List Stmt)) (els : Option (List Stmt))`, `compound (lhs : Expr) (op : AddSub) e`, `directive (d : Directive) (on : Bool)`. Comments are not modelled (lexer skips them).
  - `inductive Program | block (ss : List Stmt) | expr (e : Expr)`
  - `structure Dec` (exact rational) with `Dec.add/sub/mul/div/idiv/neg/percent/round/roundTo/abs/min/max/cmp`, `Dec.maxAbs : Nat := 79228162514264337593543950335`, `Dec.checked : Dec → Except Err Dec`
  - `inductive Value | num (Option Dec) | str (Option String) | bool (Option Bool) | date (Option Int) | list (Option Ref) | obj (Option ObjId)` — `none` payload = Simpra "no value"; lists live in a heap via `Ref : Nat`.
  - `Expr.size`, `Expr.depth`, `Program.size`, `Program.depth : Nat` (structural).

- [ ] **Step 1:** Write `formal/Simpra/Tests/SyntaxTests.lean` with `#guard (Expr.binary .add (.num 1) (.num 2)).size == 3` and `#guard Dec.round (Dec.ofFrac 5 2) == Dec.ofNat 2` (banker's) and `#guard Dec.round (Dec.ofFrac 7 2) == Dec.ofNat 4`.
- [ ] **Step 2:** Run `cd formal && lake build` — expect failure (modules missing).
- [ ] **Step 3:** Implement the files above.
- [ ] **Step 4:** Run `cd formal && lake build Simpra Simpra.Tests.SyntaxTests` — expect success, no warnings about `sorry`.
- [ ] **Step 5:** Commit `feat(formal): Lean scaffold, Simpra syntax and values`.

### Task 2: Host model, effects and error whitelist

**Files:**
- Create: `formal/Simpra/Host.lean`, `formal/Simpra/Error.lean`

**Interfaces:**
- Produces:
  - `inductive Err` — **the whitelist (G17)**: `overflow`, `divByZero`, `badConversion (fn : String)`, `hostThrew (name : String)`, `regexTimeout`, `compile (msg : String)`. Any C# exception type discovered in Task 7 that is *not* one of these is a finding, never a new constructor without a spec note in GUARANTEES.md.
  - `structure Heap` (`lists : Ref → List Value`, `objs : ObjId → String → Value`)
  - `structure Host` with opaque, total fields: `prop : ObjId → String → Option Value` (only declared public properties), `fn : String → List Value → Except Err Value`, `regex : String → String → Bool → Except Err Bool`, `culture : Culture`. Theorems quantify over all `Host`s (H1, H2).
  - `inductive Effect | readProp (o : ObjId) (p : String) | writeProp (o) (p) | writeList (r : Ref) | hostCall (f : String) | regexCall` and `abbrev Trace := List Effect`.
  - `structure Opts := (caseSensitive : Bool) (mutability : Mutability)` with `inductive Mutability | immutable | defaultImmutable | defaultMutable`.

- [ ] **Step 1:** Test file `formal/Simpra/Tests/HostTests.lean`: `#guard (Err.overflow != Err.divByZero)` and a sample `Host` value `Host.sample` (model root obj 0 with properties `Amount := num 50`, `Values := list 0`, heap list 0 = `[1,2,3]`) that later tasks reuse.
- [ ] **Step 2–4:** Implement, `lake build`, pass.
- [ ] **Step 5:** Commit `feat(formal): host, heap, effect trace, error whitelist`.

### Task 3: Evaluator mirroring the C# implementation

**Files:**
- Create: `formal/Simpra/Eval.lean`, `formal/Simpra/Tests/EvalTests.lean`

**Interfaces:**
- Consumes: Tasks 1–2.
- Produces:
  - `structure State := (env : List (String × Value)) (heap : Heap) (opts : ActiveOpts) (trace : Trace)` where `ActiveOpts := (caseSensitive isMutable canEnableMutable : Bool)` initialised exactly as `ActiveCompilerOptions` in `src/AltaSoft.Simpra/SimpraCompilerOptions.cs`.
  - `evalExpr (h : Host) : Expr → State → Except Err (Value × State)`
  - `execBlock (h : Host) : List Stmt → State → Except Err (Option Value × State)` (`some v` = returned)
  - `run (h : Host) (o : Opts) (p : Program) : Except Err (Option Value × State)`
  - Defined by **structural recursion only** (no `partial`, no fuel) — this is G4.

Semantics to mirror (check each against C# code/tests, cite file:line in a comment):
- list index 1-based; out of range/0/negative → element default (`num (some 0)` for numbers) (`Types/SimpraList.cs:24`).
- `+=`/`-=` on a list → **in-place** heap write to the same `Ref` (`AddAndAssign`, `Types/SimpraList.cs:50`), emitting `writeList r`.
- `assign` to a `member` lhs when `¬isMutable` → `Err.compile`; to an `index` lhs → **no check** (mirrors `Visitor/SimpraParserVisitor.assign.cs:11`).
- `$mutable on` when `¬canEnableMutable` → `Err.compile`.
- arithmetic through `Dec.checked`; `/` by zero → `divByZero` unless Task 7 shows the C# result differs, then match C#.
- missing-value propagation: mirror `NullSafetyTests.cs` expectations.
- `matches` → `h.regex`, emits `regexCall`; `like` → pure pattern function in Lean.

- [ ] **Step 1:** Write `EvalTests.lean` `#guard`s: `run Host.sample defaults [let x = 10, x += 5, return x]` = `15`; list `[10,20,30]` index 1 → 10, index 0 → 0, index 4 → 0; **aliasing**: with `Host.sample`, program `let l = Values; l += 4; return length(Values)` returns `4` and trace contains `writeList 0`; `Amount = 1` under `immutable` → `.error (.compile _)`; `when false then 1 else 2 end` → 2; `10 // 3` → 3; `50%` → 1/2.
- [ ] **Step 2:** `lake build Simpra.Tests.EvalTests` — fails.
- [ ] **Step 3:** Implement `Eval.lean`.
- [ ] **Step 4:** Build passes.
- [ ] **Step 5:** Commit `feat(formal): structural evaluator mirroring Simpra runtime`.

### Task 4: Static checks and core theorems (G3, G4, G10–G12, G15–G19)

**Files:**
- Create: `formal/Simpra/Static.lean`, `formal/Simpra/Theorems/Core.lean`

**Interfaces:**
- Produces: `wellScoped : Program → Bool` (every `var x` preceded by `letDecl x` or is a host property name; reserved words from README rejected), and theorems:
  - `theorem G4_terminates : ∀ h o p, ∃ r, run h o p = r` (trivial by totality; the docstring explains why that *is* the guarantee).
  - `theorem G10_noStuck : ∀ h o p, wellScoped p → run h o p ≠ .error (.compile _) → ...` — run never produces a "type error"; state as: result is `.ok` or `.error e` with `e ∈ Err.runtimeWhitelist`.
  - `theorem G17_errorWhitelist`, corollaries `G15_index_total`, `G16_noNull` (member on `obj none` yields a missing value, never an error), `G18_conversions`, `G19_emptyAggregates` (`sum []` = 0, `length` of missing list defined).
  - `theorem G11_deterministic : run h o p = run h o p` stated with culture as an explicit `Host` field, plus docstring that determinism is relative to `h.culture`.
  - `theorem G3_mutableRejected : o.mutability = .immutable → p contains directive mutable true → run h o p = .error (.compile _)` (precise form left to builder).
  - `theorem G12_scope` (undeclared var → compile error).
- [ ] **Step 1:** Write the theorem statements with `sorry`; `lake build` succeeds with sorry warnings.
- [ ] **Step 2:** Prove each; `lake build` passes; `grep -rn "sorry\|admit" formal/Simpra` returns nothing.
- [ ] **Step 3:** Commit `feat(formal): core safety theorems`.

### Task 5: Capability, immutability, resource bounds and counterexamples (G1, G2, G5–G7, G14)

**Files:**
- Create: `formal/Simpra/Cost.lean`, `formal/Simpra/Theorems/Capability.lean`, `formal/Simpra/Theorems/Resources.lean`, `formal/Simpra/Counterexamples.lean`

**Interfaces:**
- Produces:
  - `Value.size : Heap → Value → Nat` (string length; list = sum of element sizes + 1)
  - `theorem G1_capability`: every effect in the final trace is `readProp`/`writeProp` on an object reachable from the root via host properties, `hostCall f` with `f` a name in the program, or `regexCall`. No other effect constructors exist — state this in the docstring as "no I/O".
  - `theorem G2_immutable_memberOnly`: under `immutable` the trace has no `writeProp`. **Counterexamples** `G2_cex_listAlias` and `G2_cex_indexAssign`: concrete programs whose trace contains `writeList r` with `r` reachable from the model.
  - `theorem G2_immutable_ifNoListWrites`: the conditional guarantee — no model change if the program has no `compound`/`index`-assign on model-derived lists.
  - `theorem G7_depth`: evaluation recursion depth ≤ `p.depth` (via a depth-indexed evaluator or measure lemma).
  - `theorem G5_steps`: number of `evalExpr` calls ≤ `p.size` (count host/regex calls as one step each; docstring: regex/host time unbounded, H1/H2).
  - `theorem G6_cex_exponential : ∀ n, ∃ p, p.size ≤ 10*n+10 ∧ resultSize (run Host.sample defaults p) ≥ 2^n` using `let a = 'xx'` then `a = a + a` repeated `n` times. Also `theorem G6_linear_noSelfConcat` (bound holds for programs without repeated self-concatenation — builder picks precise side condition).
  - `theorem G14_directiveScope`: a directive only affects `opts` for subsequent statements; `run` starts from `Opts` each time (no cross-run state in the model; C# side checks the real thing).
- [ ] **Step 1:** State all with `sorry`, build.
- [ ] **Step 2:** Prove; build; no `sorry`.
- [ ] **Step 3:** Commit `feat(formal): capability, immutability, resource theorems and counterexamples`.

### Task 6: Conformance corpus (Lean ↔ C#)

**Files:**
- Create: `formal/Simpra/Conformance.lean`, `formal/corpus/*.simpra` (≈30 files, one per program), `formal/corpus/expected.json` (`{ "file": "...", "result": <json> | {"error": "<Err ctor>"} }`)
- Create: `tests/AltaSoft.Simpra.tests/Safety/SafetyRunner.cs`, `tests/AltaSoft.Simpra.tests/Safety/ConformanceTests.cs`
- Modify: `tests/AltaSoft.Simpra.tests/AltaSoft.Simpra.Tests.csproj` (copy `..\..\formal\corpus\**` to output)

**Interfaces:**
- Produces: `public static class SafetyRunner { public static TResult Run<TResult, TModel>(TModel model, string code, bool async, SimpraCompilerOptions? options = null); }` — async path calls `ExecuteAsync(...).GetAwaiter().GetResult()`.
- Corpus covers every grammar alternative in `SimpraParser.g4` at least once, plus the Task 3 test programs. Programs use only `TestModelFactory.GetTestModel()` properties so C# can run them; Lean side mirrors the needed subset in `Host.sample`.
- Lean side: `Conformance.lean` contains the same programs as ASTs (hand-written; no parser) with `#guard run ... == expected`.

- [ ] **Step 1:** Write `ConformanceTests.Corpus_MatchesExpected(string file, bool async)` with `[MemberData]` over `expected.json`; run `dotnet test tests/AltaSoft.Simpra.tests --filter "FullyQualifiedName~ConformanceTests"` — fails (no corpus).
- [ ] **Step 2:** Add corpus + expected results, taking expected values from the Lean `#guard`s.
- [ ] **Step 3:** Run C# filter and `lake build Simpra.Conformance` — both pass. Any mismatch: decide whether Lean model or C# is wrong; fix the model if it misread C#, otherwise record as a finding (Task 7 rules).
- [ ] **Step 4:** Commit `test: Lean/C# conformance corpus`.

### Task 7: Per-guarantee probes in C#

**Files:**
- Create: `tests/AltaSoft.Simpra.tests/Safety/CapabilityTests.cs` (G1), `ImmutabilityTests.cs` (G2, G3), `ErrorWhitelistTests.cs` (G9, G15–G19), `DeterminismTests.cs` (G11, G14), `ScopeTests.cs` (G12, G13)

Procedure for each probe (applies to every test below):
1. Write it as `Guarantee_G<n>_<Scenario>` asserting the safe behaviour.
2. Run it. If it passes (both sync and async) keep it.
3. If it fails, rename to `Finding_G<n>_<Scenario>`, change the assertion to pin the *observed* behaviour (exception type / mutated value), add `// SAFE BEHAVIOUR: <what should happen>`, trait `SafetyFinding`, and add a row to `formal/FINDINGS.md` (scenario, observed, expected, sync/async).

Probes (minimum set; values exact):
- G1: model type with public property returning `Type` (`public Type T => typeof(string);`) — `return T.Assembly` should be a compile `SimpraException` or documented as H1 exposure; `return GetType()` → `SimpraException`.
- G2: `Immutable`: `Values[1] = 9` → expect `SimpraException`, model unchanged; `let l = CustomerList` then `l += ...` / for numeric list property — model list count unchanged; `DefaultImmutable` without `$mutable on`: same.
- G3: `$mutable on` under `Immutable` → `SimpraException`.
- G9/G17: `1 / 0`, `round(1, 100)`, `79228162514264337593543950335 + 1`, `number('abc')`, `date('x')`, `substring('abc', 0)`, `substring('abc', 2, 99)`, `substring('abc', -1)` — each must throw only a whitelisted type (`SimpraException`, `OverflowException`, `DivideByZeroException`, or return a missing value); assert `Assert.IsNotType<NullReferenceException/IndexOutOfRangeException/ArgumentOutOfRangeException/InvalidCastException/FormatException>`.
- G15: list index `0`, `-1`, `4`, `1.5` on `[10,20,30]`; `Countries['ZZ']` missing key; index into null `CustomerList`.
- G16: `Transfer` set to `null` then `return Transfer.Amount has value` → `false`, no NRE; `Ccy = null` then `length(Ccy)`; `CustomerList` containing a `null` element then `CustomerList[1].Name`.
- G19: `sum([])`, `length(CustomerList)` when null, `[] any in [1]`, `[] all in [1]`.
- G11: run `return string(1.5)` and `return date('01/02/2026')` under `CultureInfo` `en-US` and `de-DE` (set `CultureInfo.CurrentCulture` in try/finally) — equal results expected.
- G14: compile once `$case_sensitive off` + `'a' is 'A'` delegate, then run a second, separately compiled case-sensitive delegate `'a' is 'A'` on the same thread and in parallel (`Parallel.For` 100 iterations) → second must always be `false`.
- G13: existing `NullSafetyTests.cs` cover it — add only cases not already present (check before writing).

- [ ] **Step 1:** Write all probes as `Guarantee_` tests.
- [ ] **Step 2:** `dotnet test tests/AltaSoft.Simpra.tests --filter "FullyQualifiedName~Safety"`; record failures.
- [ ] **Step 3:** Convert failures to `Finding_` per procedure; rerun — all green.
- [ ] **Step 4:** For each finding, check the Lean model reproduces it (add a counterexample to `Counterexamples.lean` if expressible; if Lean "proved" something C# violates, fix the model to mirror C# and re-prove the conditional form). `lake build` green.
- [ ] **Step 5:** Commit `test: safety guarantee probes and confirmed findings`.

### Task 8: Crash-class findings (stack, memory, regex time)

**Files:**
- Create: `tests/AltaSoft.Simpra.tests/Safety/ResourceTests.cs`, `tests/AltaSoft.Simpra.Crash/` (tiny console project: reads code from argv file, runs `Execute`, exit code 0) added to `AltaSoft.Simpra.slnx`

Probes:
- G7 (stack): in-process, find the largest nesting depth `d` in `{100, 1_000, 10_000}` of `((((1))))` that compiles; assert it compiles at 1 000. Out-of-process `Finding_G7_DeepNesting_CrashesProcess` (`[Fact(Skip = "Run manually: crashes child process")]` *only if* the in-process run at 10 000 cannot be done safely): starts `AltaSoft.Simpra.Crash` with depth 100 000 nesting, asserts non-zero exit code (stack overflow `0xC00000FD`/`-1073741571` on Windows).
- G6 (memory): `let a = 'xx'` + `a = a + a` × k for k = 10, 20 — assert `length(a)` = `2^(k+1)` (pins exponential growth with a linear program; documents 60 lines → OOM without running it). Same with lists `l += l` if it compiles.
- G4/G5 (regex time): `'aaaaaaaaaaaaaaaaaaaaaaaa!' matches '^(a+)+$'` with input length 18 vs 22; assert elapsed(22) > 8 × elapsed(18) (exponential) and that no `RegexMatchTimeoutException` occurs → `Finding_G4_RegexNoTimeout`. Keep total runtime < 5 s.

- [ ] **Step 1–3:** Write, run, convert per Task 7 procedure.
- [ ] **Step 4:** Commit `test: resource-exhaustion findings`.

### Task 9: GUARANTEES.md and README link

**Files:**
- Create: `formal/GUARANTEES.md`, `formal/README.md` (how to build: install elan, `cd formal && lake build`)
- Modify: `README.md` "Safe Evaluation" bullet → link to `formal/GUARANTEES.md`; merge `formal/FINDINGS.md` into GUARANTEES.md and delete it.

Content: threat model (from spec), trusted assumptions H1–H4, then one section per G1–G19: **Guarantee** (plain language), **Holds when**, **Prevents** (e.g. "a rule author reading files from the server"), **Status** (Proven / Proven-conditional / Violated), **Evidence** (Lean theorem name + C# test name). Findings table: scenario, observed, expected, severity (crash > model write > wrong result > undocumented exception), suggested fix (from spec's "Proposed hardening").

- [ ] **Step 1:** Write docs; check every theorem and test name referenced exists (`grep`).
- [ ] **Step 2:** Final verification: `cd formal && lake build` (no sorry), `dotnet test` whole solution green.
- [ ] **Step 3:** Commit `docs: Simpra safety guarantees catalogue`.
