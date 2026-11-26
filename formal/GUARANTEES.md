# Simpra safety guarantees

This document says what a Simpra script can and cannot do to the application that runs it. For
each guarantee it states the conditions, the attack it rules out, and the evidence: a theorem in
the Lean 4 model (`formal/`) or a C# test against the real library (`src/AltaSoft.Simpra`). You
do not need to read Lean to use it. Theorem names are given only as evidence.

Some guarantees do **not** hold in the real library. Each of these is a finding. The
[findings table](#findings) lists all of them, with a test that reproduces it and a suggested fix.
The most serious one: a short script with deeply nested parentheses crashes the host process
(G7).

## Summary

| # | Guarantee | Status |
|---|---|---|
| G1 | Capability confinement | **Violated** as specified (model-type methods, reflection reads). Proven-conditional in the model, with host results as trusted roots |
| G2 | Immutability | Proven for objects; Proven-conditional for lists (model conforms to its types). Finding: writes to model lists are silently dropped |
| G3 | `$mutable on` rejected under `Immutable` | Proven at the top level and in the then-block of an `if` (one level), even if the branch never runs |
| G4 | Termination | Proven. Time is **not** bounded (G5, regex) |
| G5 | Linear number of steps | Partially holds: steps ≤ size without chained comparisons; exponential with them |
| G6 | Bounded memory | **Violated** |
| G7 | No stack overflow | Proven in the model only. **Violated** in C#: the process crashes |
| G8 | No invalid element access | Partially holds: reads are safe, out-of-range writes throw |
| G9 | Failures are catchable exceptions | Partially holds: G7 is an uncatchable crash; some errors are raw .NET exceptions |
| G10 | Type soundness | Proven-conditional |
| G11 | Determinism | Proven-conditional (host, culture). Finding: `GetHashCode()` |
| G12 | Scope safety | Partially holds: proven for a top-level `return x` of an undeclared `x` and a top-level `let` that redeclares a variable or a model property; a reserved word as a name throws `NullReferenceException` (parser, not modelled) |
| G13 | Missing-value safety | Partially holds (writes through null; value-type defaults) |
| G14 | Directive scoping | Partially holds: two findings |
| G15 | Safe indexing | Partially holds: reads safe; null key, write, `substring` wrap throw |
| G16 | No `NullReferenceException` | Partially holds: reads safe, write through null throws |
| G17 | Exception whitelist | Proven-conditional as an exhaustive list. **Violated** as intended: the list contains raw .NET exceptions |
| G18 | Safe conversions | Partially holds: `number('abc')`, `date('x')` throw `FormatException` |
| G19 | Empty and missing aggregates | Partially holds: proven for empty and missing lists from data; the literal `[]` (`sum([])`) throws at compile time |

Status values: **Proven** (a Lean theorem, no extra hypotheses beyond H1–H4 apart from minor
provisos stated under "Holds when", such as "the earlier statements compile"), **Proven-conditional**
(a Lean theorem with hypotheses, stated in plain words), **Partially holds** (proven for part of
the guarantee, findings for the rest), **Violated** (a finding shows the guarantee is false in the
real library).

## Threat model

- **Attacker:** the script author. The script source is untrusted.
- **Trusted:** the host application, its model type and external functions type, and the
  `SimpraCompilerOptions` it passes.
- **Compile time counts.** Parsing, visiting and `Expression.Compile` of hostile source are in
  scope. A crash during compilation is as bad as one during execution.
- **Compile once, run many.** A compiled delegate may be reused across executions and threads.

## Trusted assumptions

These are stated, not proven. A guarantee that depends on them is only as good as they are.

| | Assumption | What it means in practice |
|---|---|---|
| H1 | Host members are safe | Model properties, external functions, **and every public method of the model type** (including inherited `System.Object` members such as `GetType()`) do no unsafe work and are deterministic. A host function that writes the model or does I/O is outside these guarantees. An exception thrown by a host member passes through to the caller (allowed by G17). Objects a host member returns are trusted |
| H2 | .NET primitives behave as documented | `Regex`, `decimal`, `DateTime`. Regex cost is not modelled. Decimal precision beyond 28 digits is not modelled |
| H3 | The parser matches the grammar | The model starts from the syntax tree. Parser behaviour (reserved words, nesting depth, stack use) is outside the model |
| H4 | Sync and async agree | `ExecuteAsync` has the same semantics as `Execute`. **Known violation:** an empty `if`/`else` block (finding F14) |

## What these proofs do and don't cover

- **The proofs are about a model, not the C# code.** The Lean model (`formal/Simpra/`) is a small
  evaluator written to mirror the C# visitor. Agreement between model and library is shown by
  evidence, not proof.
- **Conformance corpus.** 61 programs in `formal/corpus/` with expected results in
  `corpus/expected.json`. Lean checks at build time that the model produces exactly that file
  (`ConformanceCheck.lean`). The C# test `ConformanceTests.Corpus_MatchesExpected` runs the same
  programs through `Execute` and `ExecuteAsync` and compares. The model agrees with `Execute` on
  all 61. `ExecuteAsync` differs on one, `if_empty_blocks.simpra` (finding F14), recorded as a
  separate expected result.
- **C# probes.** Every guarantee has `Guarantee_*` tests (the guarantee holds) or `Finding_*`
  tests (it does not) in `tests/AltaSoft.Simpra.tests/Safety/`. Each runs on the sync and the async
  path. A `Finding_*` test asserts the current, unsafe behaviour, so fixing the bug makes it fail
  on purpose; it then becomes a `Guarantee_*` test.
- **Not modelled:** the ANTLR parser and its stack use (H3); regex cost (H2); culture (the model
  uses the invariant culture); domain primitives, enums and struct-typed members; the internals
  of host functions (H1); the scale of a .NET `decimal` (C# `string(1.50)` is `'1.50'`, the model
  gives `'1.5'`; `fracDigits` in `Eval/Prims.lean`). The Lean source also marks 24 edge cases whose
  C# behaviour was not confirmed with an `UNVERIFIED` tag (19 of them written `UNVERIFIED:`). A
  theorem that is true of the model can still be false of the library in these areas, which is
  why the findings below were confirmed in C#.
- **A step is not a unit of time.** The model counts evaluator frames. One step can build a string
  of two billion characters (`'x' * k`), copy a large list, or run a slow regex.

## Guarantees

### G1 Capability confinement

- **Guarantee (as specified):** a script can reach only the model's public properties, the
  external functions object and the built-in functions. No file, network, process, reflection or
  type loading.
- **Status: Violated as specified.** Function calls `f(args)` are resolved on the **model type
  first** (`Visitor/SimpraParserVisitor.tools.cs:198`), then on the functions object. So every
  public method of the model type is callable, including `System.Object` members (`GetType()`,
  `ToString()`, `Equals()`, `GetHashCode()`) and property getters (`get_Amount()`).
  `GetType().Assembly.Location` returns the host assembly's file path from any model, with no
  functions object (F7). A model property of type `Type` exposes the same reflection reads (F8).
- **What still holds:** the grammar has no `obj.method()` syntax, so a returned object (including
  a reflection object) allows only property reads, never method calls. Non-public methods
  (`MemberwiseClone`, `Finalize`) and unknown names are a `SimpraException`. The model has no
  file, network or process effect at all; only host members could do such work (H1).
- **Holds when (Lean):** every effect of a successful run is a property read or write on an object
  reachable from the model or from a host result, a call to a function named in the program text,
  a list write, or a regex call. Host results count as trusted roots (H1). That model data is not
  written in immutable mode, and model lists never, comes from G2, not G1.
- **Prevents:** a rule author reading files, opening sockets or starting processes through the
  language itself.
- **Evidence:** `G1_capability`; `G1_capability_rootOnly` (the stricter "model root only" form,
  under the hypothesis that host members return no objects, which a real C# host never meets since
  `GetType()` returns one); `G1_cex_hostObject` (why host results must be roots). Tests:
  `CapabilityTests.Guarantee_G1_NonPublicAndUnknownFunctionsRejected`,
  `CapabilityTests.Finding_G1_ModelObjectMethodsAreCallable`,
  `CapabilityTests.Finding_G1_TypePropertyExposesReflection`.

### G2 Immutability

- **Guarantee:** under `Immutable`, or `DefaultImmutable` with no `$mutable on` anywhere in the
  script text, the model is unchanged after execution (successful run).
- **Holds when:** for model object properties, always. For model lists, when the model conforms to
  its declared types (as C#'s static types ensure; see G10).
- **Prevents:** a rule author changing the host's data.
- **Status: Proven** for object properties; **Proven-conditional** for lists (the model conforms
  to its declared types). One finding. Reading a model list gives the script a copy, and writes
  to nested objects are rejected. But `Values[1] = 9` and `Values += 4` on a model list are
  **accepted and silently dropped**, under every option, including `DefaultMutable` (F10). The model
  is safe; the script author gets no error.
- **Evidence:** `G2_noModelWrites` (objects, no hypotheses), `G2_modelListsUntouched`,
  `G2_immutable` (lists, conformance hypotheses), `G2_localAliasing` (script lists alias each other;
  model lists do not), `G2_finding_modelListIndexWriteDropped`, `G2_finding_modelListAppendDropped`.
  `G2_cex_nonConforming` shows the list half fails on a model that does not conform to its types;
  this cannot happen in C#. Tests: `ImmutabilityTests.Guarantee_G2_ModelWriteRejected_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_LocalCopyOfModelList_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_LocalCopyOfObjectList_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_ModelListWrite_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_TestModelCustomerListUnchanged`,
  `ImmutabilityTests.Finding_G2_ModelListWriteSilentlyDropped`.
- A host function that writes the model is outside this guarantee (H1). Note that
  `DefaultImmutable` is defeated by a `$mutable on` in code that never runs (G14, F6).

### G3 `$mutable on` is rejected under `Immutable`

- **Guarantee:** with `Immutable`, a script containing `$mutable on` does not compile, even if the
  directive is in code that never runs.
- **Holds when:** the statements before the directive compile; for a directive in a branch, also
  the `if` condition and the statements of the branch before it. Otherwise the earlier error is
  reported first.
- **Prevents:** a script switching itself to mutable mode.
- **Status: Proven** for a directive at the top level of the script, and for one in the then-block
  of an `if` that is itself at the top level, whatever the condition (so also when the branch never
  runs). A directive in an `else` or `else if` block, or in a more deeply nested `if`, is not covered
  by a theorem. In C#, the check is in `VisitDirective` (`Visitor/SimpraParserVisitor.cs:507`) and
  runs at compile time when the visitor reaches the directive, whether or not its branch would run;
  the tests cover the top level and a then-block that never runs.
- **Evidence:** `G3_mutableRejected` (top level), `G3_mutableRejected_inBranch` (then-block of an
  `if`), `G3_mutableRejected_deadBranch` (`if false then $mutable on end; return 1`). Test:
  `ImmutabilityTests.Guarantee_G3_MutableOnRejectedUnderImmutable` (top level, and inside
  `if false then … end`).

### G4 Termination

- **Guarantee:** every script finishes. There are no loops, recursion or user functions.
- **Status: Proven** (termination only). Lean accepts the evaluator only because it is
  structurally recursive. **Termination is not a time bound:** chained comparisons double the
  work at each nesting level (G5), a regex written by the script author has no timeout and can take
  exponential time (F4), and values can grow exponentially (G6).
- **Prevents:** infinite loops.
- **Evidence:** `G4_terminates`. Test: `ResourceTests.Finding_G4_RegexNoTimeout`.

### G5 Linear number of steps

- **Guarantee (as specified):** evaluation time is bounded by a linear function of the script size.
- **Status: Partially holds.** The number of evaluator steps is at most the script size when the
  script has no chained comparison (`x < 5 and > 0`). A chained comparison evaluates its left
  operand twice, so nesting gives at least 2^n steps from a script of size 6n+1, and a host call in
  that operand is repeated 2^n times (F5). Even the proven step bound is not a time bound: one step can
  build a huge string or run a slow regex.
- **Prevents (where it holds):** scripts whose run time explodes relative to their length.
- **Evidence:** `G5_steps` (steps ≤ size with the left operand of each chained comparison counted
  twice), `G5_steps_noChained`, `G5_cex_chained`. Tests:
  `EvaluationCountTests.Guarantee_G5_PlainComparison_CallsHostOnce`,
  `EvaluationCountTests.Finding_G5_ChainedComparison_EvaluatesLeftOperandTwice`.

### G6 Bounded memory

- **Guarantee (as specified):** the size of values is bounded linearly by the script size.
- **Status: Violated.** `a = a + a` repeated k times builds a string (or, with `l += l`, a list)
  of length 2^(k+1). `'x' * k` builds k characters from three tokens. A script of about 30 lines
  exhausts memory (estimated, not run) (F2, F3).
- **Prevents (if it held):** a script exhausting server memory.
- **Evidence:** `G6_cex_exponential` (a script of size at most 10n+10 whose result has length at
  least 2^n), `G6_cex_repeat`. The positive result `G6_linear_concatFragment` covers only single
  expressions without variables. Tests: `ResourceTests.Finding_G6_StringDoubling_GrowsExponentially`,
  `ResourceTests.Finding_G6_ListDoubling_GrowsExponentially`,
  `ResourceTests.Finding_G6_StringRepeat_BuildsLargeStringFromThreeTokens`.

### G7 No stack overflow

- **Guarantee:** evaluating a script never overflows the stack.
- **Status: Proven in the model only; Violated in C#. Highest severity.** In the model, recursion
  depth is at most the depth of the syntax tree. The real ANTLR parser recurses once per nesting
  level, and `return ((((1))))` nested 1 000 deep crashes the process with `Stack overflow` on a
  1 MB thread stack. A stack overflow cannot be caught in .NET: the whole host process dies.
  Measured threshold on a 1 MB thread: Release passes 200 levels and fails 300; Debug passes 300 and
  fails 400. The Windows main thread has 1 MB; Linux typically 8 MB; thread-pool threads differ
  (F1). Manual observation (not a test): with a 1 000 MB stack, 100 000 levels parse, compile and
  run, so the visitor and `Expression.Compile` are not the limit and a depth limit in front of the
  parser would suffice.
- **Prevents (if it held):** a script taking down the host with a few kilobytes of parentheses.
- **Evidence:** `G7_depth` (model only). Tests: `ResourceTests.Guarantee_G7_ModerateNesting_Compiles`
  (10 and 100 levels), `ResourceTests.Guarantee_G7_ModerateNesting_RunsInChildProcess` (100; 200 passed on Windows, but
  Linux stack frame sizes were not measured, so the test keeps a wide margin),
  `ResourceTests.Finding_G7_DeepNesting_CrashesProcess` (1 000 and 100 000, in the child process
  `tests/AltaSoft.Simpra.Crash`).

### G8 No invalid element access

- **Guarantee:** reading a list element out of range gives the missing value, never an exception.
- **Status: Partially holds.** Reads are safe: indexes 0, negative, past the end, fractional and
  on a missing list all give the missing value. The only read error is `OverflowException` for an
  index near -7.9e28 (a documented overflow). Writes are not safe: `a[5] = 1` on a two-element list
  throws `ArgumentOutOfRangeException` (F15).
- **Evidence:** `G15_listIndexOutOfRange`, `G15_listIndexErrors`. Tests:
  `ErrorWhitelistTests.Guarantee_G15_ListIndexReads`, `ErrorWhitelistTests.Guarantee_G15_IndexIntoNullList`,
  `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions`.

### G9 Failures are catchable exceptions

- **Guarantee:** a failing script raises an exception the host can catch, never a process crash.
- **Status: Partially holds.** Division by zero gives `DivideByZeroException` and overflow
  gives `OverflowException`; both are documented. All other run-time failures are ordinary .NET
  exceptions and can be caught, but several are undocumented raw exceptions (`round(1, 100)` gives
  `ArgumentOutOfRangeException`; see G17). The stack overflow of G7 cannot be caught, and the
  memory growth of G6 ends in `OutOfMemoryException`.
- **Evidence:** `G17_errorWhitelist` (the complete list of run-time errors in the model). Tests:
  `ErrorWhitelistTests.Guarantee_G9_G17_FailuresAreWhitelisted`,
  `ErrorWhitelistTests.Guarantee_G9_SelfAssignOfLiteral_IsNoOp`,
  `ResourceTests.Finding_G7_DeepNesting_CrashesProcess`.

### G10 Type soundness

- **Guarantee:** a script that compiles never hits a type error while it runs.
- **Holds when:** the model's data matches its declared types (`Heap.conforms`); host functions
  return values of their declared type, fail only by throwing, and the regex fails only with a
  timeout or a parse error (`Host.fnConforms`); host functions return only well-formed shapes: no
  lists of lists, no dictionaries of lists (`Host.sigWf`). Host results also never point at a list
  the script created during the run (part of `Host.fnConforms`): every list a host function returns
  already existed when the run started. This excludes, for example, a host function that returns
  the list argument it was given. That is safe in C#, which passes the host a copy, but the
  theorem does not cover it. The C# type system ensures the first hypothesis; the others are part
  of H1.
- **Prevents:** run-time "impossible" states such as adding a string to a number after
  compilation succeeded.
- **Status: Proven-conditional.** The model's compile-time type check mirrors C#'s compile-time
  rejections on the conformance corpus, including the raw exception type C# throws. Exceptions:
  F23–F25, which the model does not reproduce exactly (see G17).
- **Evidence:** `G10_typeSound`, `run_errors_runtime`, `G10_hypotheses_satisfiable` (the hypotheses
  can be met). C#: the conformance corpus (`ConformanceTests.Corpus_MatchesExpected`).

### G11 Determinism

- **Guarantee:** the same script, model and options give the same result.
- **Holds when:** host members are deterministic (H1).
- **Status: Proven-conditional**, with one finding. In the model, a run is a function of its inputs,
  so the theorem is immediate. In C#, `string(1.5)` and `date('01/02/2026')` gave the same
  results under the en-US and de-DE cultures on both paths (only these two cultures were compared).
  Finding: `GetHashCode()` resolves to the model object's method, so two models with equal data
  give different results (F13).
- **Evidence:** `G11_deterministic`. Tests: `DeterminismTests.Guarantee_G11_StringOfNumber_IndependentOfCulture`,
  `DeterminismTests.Guarantee_G11_DateParsing_IndependentOfCulture`,
  `CapabilityTests.Finding_G11_GetHashCodeDependsOnObjectIdentity`.

### G12 Scope safety

- **Guarantee:** using an undeclared variable, declaring a variable twice, declaring one with the
  name of a model property, or using a reserved word as a name is a compile error
  (`SimpraException`).
- **Holds when:** the statements before it compile.
- **Prevents:** a script silently reading the wrong value or shadowing model data.
- **Status: Partially holds.** Proven only in these forms, each after statements that compile: a
  top-level `return x` where `x` is undeclared (`G12_undeclared`), and a top-level `let x = …` where
  `x` is already declared (`G12_noRedeclare`) or is a model property (`G12_noRootShadow`). An
  undeclared variable used elsewhere (inside a larger expression, a branch or an assignment) is not
  covered by a theorem; the C# test checks `return y + 1`. A reserved word as a name (`let return = 1`) throws `NullReferenceException` at
  compile time instead of a `SimpraException` (F24); this is in the parser, which is not modelled
  (H3). A `let` inside a branch is visible after the branch (program scope); after a
  branch that did not run, the variable is missing.
- **Evidence:** `G12_undeclared`, `G12_noRedeclare`, `G12_noRootShadow`. Tests:
  `ScopeTests.Guarantee_G12_ScopeErrorsAreSimpraExceptions`,
  `ScopeTests.Guarantee_G12_LetInsideBlockIsProgramScoped`,
  `ScopeTests.Guarantee_G12_LocalVariableAfterBlock`.

### G13 Missing-value safety

- **Guarantee:** missing values (`null` in the model) propagate through `has value`, arithmetic,
  comparisons and built-ins without a `NullReferenceException`.
- **Status: Partially holds.** All reads are safe (G16, G19, G10). Two findings: a write through a
  null object throws `NullReferenceException` (F16), and a non-nullable .NET value type reads as a
  present 0/false/`DateTime.MinValue` instead of missing (F11, F12).
- **Evidence:** `G16_memberOfNull`, `G19_lengthMissing`, `G18_numberMissing`. Tests:
  `ScopeTests.Guarantee_G13_MissingValues`, `ErrorWhitelistTests.Guarantee_G16_NullChildAndString`,
  `ErrorWhitelistTests.Guarantee_G16_NullString_LengthIsZero`.

### G14 Directive scoping

- **Guarantee:** `$case_sensitive` and `$mutable` affect only the code after them in the same run,
  and nothing leaks into other runs.
- **Status: Partially holds.** Each run starts from the compiler options, and directives apply in
  order. Separately compiled delegates do not affect each other, also on parallel threads. Two
  findings:
  - `$mutable on` is textual: in a branch that never runs, it still enables later model writes
    under `DefaultImmutable` (F6).
  - A host function that itself runs a Simpra script resets the outer script's `$case_sensitive`
    (`AsyncLocal` state set in `Visitor/SimpraParserVisitor.cs:51`) (F9). This is outside the model.
- **Prevents (where it holds):** one script's settings changing another script's result.
- **Evidence:** `G14_directiveScope`, `G14_directiveExample`, `G14_mutableIsTextual`. Tests:
  `DeterminismTests.Guarantee_G14_CaseSensitivityDoesNotLeakBetweenRuns`,
  `DeterminismTests.Finding_G14_MutableDirectiveIsTextual`,
  `DeterminismTests.Finding_G14_NestedRunResetsOuterCaseSensitivity`.

### G15 Safe indexing, all forms

- **Guarantee:** list indexes, dictionary keys and `substring` arguments out of range never throw.
- **Status: Partially holds.** Safe: list reads (G8), a missing dictionary key or a null
  dictionary (missing value for reference-type values), and `substring` with out-of-range start or count (it clamps). A `substring` start or
  count outside the 32-bit integer range gives `OverflowException` (documented; `G15_substringErrors`). Findings: a null
  dictionary key throws `ArgumentNullException`; `substring('abc', 2, 2147483647)`, where start +
  count wraps the 32-bit range, throws `ArgumentOutOfRangeException` (both F17); index writes out of range throw (F15). A missing
  key of a dictionary of a value type (`Dictionary<string, decimal>`) reads as a present 0 (F11).
- **Evidence:** `G15_listIndexErrors`, `G15_listIndexOutOfRange`, `G15_dictRead`,
  `G15_dictRead_value`, `G15_dictNullKey`, `G15_substringErrors`,
  `G15_corpus_valueDictMissingKey_present`. Tests: `ErrorWhitelistTests.Guarantee_G15_ListIndexReads`,
  `ErrorWhitelistTests.Guarantee_G15_DictionaryMissingKey`, `ErrorWhitelistTests.Guarantee_G15_IndexIntoNullList`,
  `ErrorWhitelistTests.Guarantee_G15_SubstringClamps`,
  `ErrorWhitelistTests.Finding_G15_MissingKeyOfValueTypeDictionary_IsPresentDefault`,
  `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions`.

### G16 No `NullReferenceException` from script code

- **Guarantee:** null sub-objects, null strings and lists, and null list elements become missing
  values.
- **Status: Partially holds.** Reading through a null object never throws (proven, no
  hypotheses). Findings: writing through a null object (`NullChild.Name = 'x'` under
  `DefaultMutable`) throws `NullReferenceException` (F16); a non-nullable value-type member read
  through a null parent is a present default, not missing (F12).
- **Evidence:** `G16_memberOfNull`, `G16_memberOfNull_hasValue`, `G16_writeThroughNull`,
  `G16_corpus_nullParentValueMember_present`. Tests: `ErrorWhitelistTests.Guarantee_G16_NullChildAndString`,
  `ErrorWhitelistTests.Guarantee_G16_NullString_LengthIsZero`,
  `ErrorWhitelistTests.Guarantee_G16_NullListElement_HasNoValue`,
  `ErrorWhitelistTests.Guarantee_G16_AppendToNullList`,
  `ErrorWhitelistTests.Finding_G16_NullParentValueTypeMember_IsPresentDefault`,
  `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions`.

**The value-type default (F11, F12) is a decision for the library owner.** C# reads a missing
`decimal`, `int`, `bool` or `DateTime` as `default(T)`: 0, false or `DateTime.MinValue`, and
`has value` is true. For example, with `Transfer` null, `Transfer.Amount has value` is true and
`Transfer.Amount` is 0. Nullable members (`decimal?`, `string`) are missing as expected. Nothing
throws, so this is not a safety violation in the strict sense. The hazard is that it **hides
missing data from `has value`**: a guarded rule such as `when Transfer.Amount has value and
Transfer.Amount < 1000 then 'approve'` approves a transfer that does not exist, because the guard
cannot see that the amount is missing. For a nullable member the same guard works. Comparisons and
arithmetic do not differ between the two: they read any missing number as 0 (`Nint1 < 5` is true
for a missing `Nint1`), so the unguarded `when Transfer.Amount < 1000 then 'approve'` approves a
missing amount for nullable and non-nullable members alike. The model reproduces the C#
behaviour exactly. The tests stay `Finding_*` until the owner decides whether it is intended
(then they become `Guarantee_*` and the spec changes) or a bug (then reads become missing).

### G17 Exception whitelist

- **Guarantee (as specified):** the only exceptions a script can cause are `SimpraException` at
  compile time, exceptions thrown by host members (H1), and a documented list of run-time errors
  (overflow, division by zero). No `InvalidOperationException`, `NullReferenceException`,
  `ArgumentOutOfRangeException` and so on.
- **Status: Proven-conditional as an exhaustive list; Violated as intended.** The theorem lists
  every error a run can produce, under the G10 hypotheses: a compile-time error (only if the type
  check fails), overflow, division by zero, a host exception, a regex timeout, or one of six named
  raw .NET exceptions (`KnownUnlisted`). These six are findings. In addition, C# reports many
  compile-time errors as raw `InvalidOperationException`, `ArgumentException` or
  `NullReferenceException` instead of `SimpraException`, **even for code that never runs** (F20, F22–F25).
  The async path also throws `ArgumentOutOfRangeException` on an empty block (F14).
- **Evidence:** `G17_errorWhitelist`, `KnownUnlisted`. Tests: `ErrorWhitelistTests.Guarantee_G9_G17_FailuresAreWhitelisted`,
  `ErrorWhitelistTests.Guarantee_G17_ListDivisionInUnreachedBranch_DoesNotThrow`,
  `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions`,
  `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions`,
  `ErrorWhitelistTests.Finding_G17_InvalidRegex_ThrowsRegexParseException`,
  `ErrorWhitelistTests.Finding_G17_EmptyBlock_AsyncOnlyArgumentOutOfRange`.

Every exception type the C# probes saw **at run time** is in `KnownUnlisted`, so the C# tests do
not contradict the theorem. The extra compile-time types are in the phase the theorem assigns to
the type check, but the model reports them as its own compile error, not the exact .NET type.

| `KnownUnlisted` entry | Run-time cause |
|---|---|
| `InvalidOperationException` | list division `a / a` |
| `ArgumentOutOfRangeException` | index write out of range or on a null list; `round(x, d)` with d outside 0..28; `'a' * -1`; `substring` wrap; date `+`/`-` out of range |
| `FormatException` | `number('abc')`, `date('x')` |
| `ArgumentNullException` | dictionary read with a null key |
| `RegexParseException` | `matches` with an invalid pattern |
| `NullReferenceException` | member write through a null object |

### G18 Safe conversions

- **Guarantee:** `number(...)`, `date(...)` and the implicit conversions between Simpra and host
  types never throw an undocumented exception.
- **Status: Partially holds.** `number` of a missing string is missing; a number with more than 28
  digits is a documented `OverflowException`; implicit conversions never fail after compilation
  (G10). Finding: `number('abc')` and `date('x')` throw `FormatException` (F19).
- **Evidence:** `G18_number`, `G18_numberMissing`, `G18_date`. Tests:
  `ErrorWhitelistTests.Finding_G18_ConversionFailure_ThrowsFormatException`,
  `ErrorWhitelistTests.Guarantee_G9_G17_FailuresAreWhitelisted`.

### G19 Empty and missing aggregates

- **Guarantee:** `sum`, `length`, `any in` and `all in` on empty or missing lists have defined
  results.
- **Status: Partially holds.** Proven for empty and missing lists that come from data or
  variables: `sum` of an empty list is 0, `sum` of a missing list is
  missing (not 0), `length` of a missing list or string is 0, `any in` an empty or missing list is
  false and `all in` is true. Finding: the literal `[]` (`sum([])`) is a compile-time
  `InvalidOperationException` (F20).
- **Evidence:** `G19_sum`, `G19_lengthMissing`, `G19_anyAllEmpty`. Tests:
  `ErrorWhitelistTests.Guarantee_G19_EmptyAndMissingAggregates`,
  `ErrorWhitelistTests.Guarantee_G19_LengthOfObjectList_IsSimpraException`,
  `ErrorWhitelistTests.Finding_G19_EmptyListLiteral_ThrowsInvalidOperationException`.

## Findings

Each row is a behaviour of the real library that breaks a guarantee. Each one is pinned by a
`Finding_*` test (trait `Category=SafetyFinding`) in `tests/AltaSoft.Simpra.tests/Safety/` that
asserts the current behaviour. Every probe runs through `Execute` (sync) and `ExecuteAsync`
(async); "same" means both behave the same. "Compile" and "run" give the phase.

**Severity**, highest first:

1. **Crash**: the host process dies or a server resource is exhausted. This includes the
   uncatchable stack overflow, out-of-memory, and exponential time (denial of service).
2. **Model write**: the script changes host data it should not, or reaches host capabilities it
   should not (the G1 reflection reads, which disclose the host's file path).
3. **Wrong result**: the script returns a silently wrong or misleading value, or sync and async
   disagree.
4. **Undocumented exception**: a raw .NET exception instead of `SimpraException` or a documented
   error. The host can catch it, but cannot tell a script error from a bug.

**Suggested fixes** refer to the spec's "Proposed hardening" ideas: **Limits** (resource limits in
`SimpraCompilerOptions`: regex timeout, maximum nesting depth checked before parsing, maximum string
and list length), **Cost analysis** (a compile-time bound on value sizes), **Manifest** (a
capability manifest of reachable host members, and resolving `f(args)` only on the functions
object), **Immutable views** (read-only wrappers for model collections), **Wrap** (turn the
exception into a `SimpraException` with the script position).

| # | Guarantee | Scenario (script) | Observed (sync / async) | Expected safe behaviour | Severity | Suggested fix | Test | Lean reference |
|---|---|---|---|---|---|---|---|---|
| F1 | G7, G9 | `return ((((1))))` nested 1 000 or 100 000 deep (child process, 1 MB thread) | Same: process dies with `Stack overflow` in the ANTLR parser (`SimpraParser.exp`). Release passes 200 levels, fails 300. Manually, with a 1 000 MB stack, 100 000 levels run to 1, so only the parser is the limit | `SimpraException` for nesting beyond a limit; the process survives | Crash | Limits: maximum nesting depth, checked on the token stream before parsing | `ResourceTests.Finding_G7_DeepNesting_CrashesProcess` | Outside the model; `G7_depth` bounds model recursion only |
| F2 | G6 | `let a = 'xx'` then `a = a + a` k times; same with `let l = [1, 2]` and `l += l` | Same: length 2^(k+1) (2 048 at k = 10, 2 097 152 at k = 20). Around k = 30 the string limit gives `OutOfMemoryException` (not run) | `SimpraException` when a size limit is exceeded | Crash | Limits: maximum string and list length; Cost analysis | `ResourceTests.Finding_G6_StringDoubling_GrowsExponentially`, `ResourceTests.Finding_G6_ListDoubling_GrowsExponentially` | `G6_cex_exponential` |
| F3 | G6 | `return length('x' * 1000000)` | Same: 1 000 000. `'x' * 2000000000` needs 4 GB | Size limit | Crash | Limits: maximum string length | `ResourceTests.Finding_G6_StringRepeat_BuildsLargeStringFromThreeTokens` | `G6_cex_repeat` |
| F4 | G4, G5 | `'aaaa…a!' matches '^(a+)+$'` with 18 and 22 `a`s | Same: no timeout, result false; 22 characters take about 16× as long as 18 (exponential) | Match timeout reported as `SimpraException`, or a linear-time regex engine | Crash | Limits: regex timeout (or `RegexOptions.NonBacktracking`) | `ResourceTests.Finding_G4_RegexNoTimeout` | `G4_terminates` docstring (termination is not a time bound) |
| F5 | G5 | `when (when (F() < 5 and > 0 then 1 else 1 end) < 5 and > 0 then …` nested 1/2/3 deep | Same: host `F` called 2 / 4 / 8 times | The left operand of a chained comparison is evaluated once | Crash | Evaluate the left operand once into a temporary; Cost analysis would also bound it | `EvaluationCountTests.Finding_G5_ChainedComparison_EvaluatesLeftOperandTwice` | `G5_cex_chained` |
| F6 | G14, G2 | `DefaultImmutable`: `if false then $mutable on end; Amount = 1; return Amount` | Same: returns 1 and the model's `Amount` becomes 1. Without the dead branch: `SimpraException` | A directive in code that never runs has no effect | Model write | Reject `$mutable on` anywhere except at the top level, or document it as a whole-script switch | `DeterminismTests.Finding_G14_MutableDirectiveIsTextual` | `G14_mutableIsTextual` |
| F7 | G1 | `return GetType()`, `GetType().Assembly.Location`, `ToString()`, `Equals(1)`, `get_Amount()`, with or without a functions object | Same: callable. Functions resolve on the model type first (`Visitor/SimpraParserVisitor.tools.cs:198`), including `System.Object` members and getters. The host assembly path is readable | `f(args)` resolves only to the functions object and the built-ins | Model write (capability) | Manifest: restrict resolution to the functions object; publish the manifest | `CapabilityTests.Finding_G1_ModelObjectMethodsAreCallable` | `Host.fn` covers all callable names; `G1_capability` treats host results as roots (H1) |
| F8 | G1 | Model has `public Type T => typeof(string)`; `return T.Assembly.Location` | Same: the CoreLib file path | Reflection-typed members are not readable, or the exposure is documented | Model write (capability) | Manifest: reject `System.Type`/`System.Reflection` members at compile time | `CapabilityTests.Finding_G1_TypePropertyExposesReflection` | H1 exposure; `G1_capability` |
| F9 | G14 | Outer `$case_sensitive off` calls host `NestedRun()`, which runs a case-sensitive script; then `'a' is 'A'` | Same: the outer comparison becomes case-sensitive (false) after the nested run | A nested run does not change the outer run's directives | Wrong result | Save and restore the `AsyncLocal` case-sensitivity state around each run | `DeterminismTests.Finding_G14_NestedRunResetsOuterCaseSensitivity` | Outside the model (`G14_directiveScope` docstring) |
| F10 | G2 | `Values[1] = 9`, `Values += 4`, `Values -= 1` on a model list, under any mutability option | Same: accepted, applied to a copy and lost | `SimpraException` under `Immutable`/`DefaultImmutable`; under `DefaultMutable` applied or rejected, never silently dropped | Wrong result | Immutable views; reject writes to model lists at compile time | `ImmutabilityTests.Finding_G2_ModelListWriteSilentlyDropped` | `G2_finding_modelListIndexWriteDropped`, `G2_finding_modelListAppendDropped` |
| F11 | G15, G13 | `DN['zz']`, `NullDN['zz']` (`Dictionary<string, decimal>`, missing key or null dictionary) | Same: present 0, `has value` true. For `Dictionary<string, string>`: missing | A missing key reads as missing. **Owner's decision**, see G16 | Wrong result | Read `T?` for value types; or document the default | `ErrorWhitelistTests.Finding_G15_MissingKeyOfValueTypeDictionary_IsPresentDefault` | `G15_dictRead`, `G15_dictRead_value`, `G15_corpus_valueDictMissingKey_present` |
| F12 | G16, G13 | `Transfer` null; `Transfer.Amount has value` (`decimal`); `Transfer.Customer.Id has value` | Same: true, value 0. Nullable members: missing. (A spike also showed `bool` reads false and `DateTime` reads `MinValue`) | A member read through a null object is missing. **Owner's decision**, see G16 | Wrong result | As F11 | `ErrorWhitelistTests.Finding_G16_NullParentValueTypeMember_IsPresentDefault` | `G16_memberOfNull`, `G16_memberOfNull_hasValue`, `G16_corpus_nullParentValueMember_present` |
| F13 | G11 | `return GetHashCode()` | Same: the model object's hash code; equal data gives different results | The result depends only on the model's data | Wrong result | Manifest (as F7) | `CapabilityTests.Finding_G11_GetHashCodeDependsOnObjectIdentity` | `G11_deterministic` assumes a deterministic host (H1) |
| F14 | G17, H4 | Empty `if`/`else`/`else if` block, e.g. `if true then else end return 1` | **Sync: returns 1. Async: compile, `ArgumentOutOfRangeException`** (`Async/Expressions/Optimizer.cs:100`) | Both paths return 1 | Wrong result | Fix the optimizer's empty-block case | `ErrorWhitelistTests.Finding_G17_EmptyBlock_AsyncOnlyArgumentOutOfRange` | Outside the model (H4); corpus `if_empty_blocks.simpra` |
| F15 | G8, G15, G17 | `let a = [10, 20]` then `a[5] = 1`, `a[0] = 1`, `a[-1] = 1`; `DefaultMutable` `Values[5] = 1`, `NullList[1] = 1` | Same: run, `ArgumentOutOfRangeException` | `SimpraException` or no-op | Undocumented exception | Wrap, or bounds-check the write | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | `execAssign` (Eval.lean); `KnownUnlisted` |
| F16 | G16, G17 | `DefaultMutable`: `NullChild.Name = 'x'` | Same: run, `NullReferenceException` | No-op or `SimpraException` | Undocumented exception | Wrap, or null-check the write target | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | `G16_writeThroughNull`; `KnownUnlisted` |
| F17 | G15, G17 | `D[NullStr]` (null key); `substring('abc', 2, 2147483647)` | Same: run, `ArgumentNullException`; `ArgumentOutOfRangeException` (integer wrap) | Missing value; clamp to `'bc'` | Undocumented exception | Wrap; null-check the key; clamp with 64-bit arithmetic | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | `G15_dictNullKey`, `G15_substringErrors`; `KnownUnlisted` |
| F18 | G9, G17 | `round(1, 100)`, `round(1.5, 100)`, `round(1.5, -1)`; `'a' * -1`; `date('9999-01-01') + date('9999-01-01')`, `date('0001-01-01') - date('9999-01-01')`; `let a = [1]; return length(a / a)` | Same: run, `ArgumentOutOfRangeException` (all but the list division), `InvalidOperationException` (list division; no error when the branch never runs) | `SimpraException`, a documented overflow, or `''` for a negative repeat; list division rejected at compile time | Undocumented exception | Wrap; reject list `/` at compile time | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions`, `ErrorWhitelistTests.Guarantee_G17_ListDivisionInUnreachedBranch_DoesNotThrow` | `callFn`, `binOp` (Eval.lean), `checkTicks` (Prims.lean); `KnownUnlisted` |
| F19 | G18, G17 | `number('abc')`, `date('x')` | Same: run, `FormatException` | Missing value or `SimpraException` | Undocumented exception | Wrap (or `TryParse` returning missing) | `ErrorWhitelistTests.Finding_G18_ConversionFailure_ThrowsFormatException` | `G18_number`, `G18_date`; `KnownUnlisted` |
| F20 | G19, G17 | `sum([])`, `[] any in [1]`, `[] all in [1]` (literal `[]`) | Same: compile, `InvalidOperationException` | `[]` is an empty list, or `SimpraException` | Undocumented exception | Type the empty literal from context, or Wrap | `ErrorWhitelistTests.Finding_G19_EmptyListLiteral_ThrowsInvalidOperationException` | `G19_sum` docstring; `.list []` rejected in Static.lean |
| F21 | G17 | `'abc' matches '['` | Same: run, `RegexParseException` | `SimpraException` or false | Undocumented exception | Wrap; validate literal patterns at compile time | `ErrorWhitelistTests.Finding_G17_InvalidRegex_ThrowsRegexParseException` | `Host.fnConforms` (regex errors); `KnownUnlisted` |
| F22 | G17 | Type errors, even in code that never runs: `not 5`, `-'a'`, `'a' and true`, `if 'a' then …`, `[1, 'a']`, `'b' > 'a' and < 'c'`, `x = 1` then `x = 'a'`, `DefaultMutable` `Amount = true`, `l[true]`, `if false then let y = not 5 end` | Same: compile, `InvalidOperationException` | `SimpraException` | Undocumented exception | Wrap all compile-time exceptions in `SimpraException` | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | `Err.reject` in `typecheck` (Typecheck.lean) |
| F23 | G17 | `when true then 1 else 'a' end`, `(1 is 1) < 5`, `DefaultMutable` `D['a'] = 'x'`, `return Amount.GetType()` | Same: compile, `ArgumentException` | `SimpraException` | Undocumented exception | Wrap | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | `Err.reject` (Typecheck.lean); `Amount.GetType()` is a model compile error of a different kind |
| F24 | G12, G17 | `let return = 1`, `let if = 1` | Same: compile, `NullReferenceException` | `SimpraException` | Undocumented exception | Wrap; check reserved words in the visitor | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | Outside the model (H3) |
| F25 | G17 | `DefaultMutable`: `let z = set_Amount(7)` (a void model method) | Same: compile, `ArgumentException`; the model is unchanged | `SimpraException` | Undocumented exception | Wrap; Manifest (as F7) would remove the method | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | Model methods are host functions (`Host.fn`); not modelled |

### Model and library disagreements

None that a test has found are open, but the comparison is not complete: some behaviour is not
modelled or not confirmed (see "Not modelled" above and the `UNVERIFIED` tags in the Lean source).
Two disagreements were found and resolved by changing the model to match C#:

- **Value-type defaults** (F11, F12). The model now tracks .NET nullability where it changes a
  value (`Schema.valueType`, the value-type flag of dictionaries, `Ty.nullRead`). `G15_dictRead`
  and `G16_memberOfNull` were restated; `G10_typeSound` and `G17_errorWhitelist` kept their
  statements.
- **Function resolution on the model type** (F7). `Host.fn` stands for every callable name,
  including the model type's methods. `G1_capability` covers them only as trusted host members (H1).

## Known limitations of the formal work

- **G11 is immediate.** "Same inputs, same result" holds for any Lean function. The real content is
  that the model reads no culture or clock, which was checked by reading the code, not proved.
- **G14's first part holds by definition**: each run starts from the compiler options because `run`
  takes them as an argument. It adds little beyond G11.
- **G4 is a statement about the definition.** Termination is certified by Lean accepting the
  evaluator; the theorem itself is trivial.
- **G6's positive result is narrow.** `G6_linear_concatFragment` covers single expressions of
  string literals, `+` and `when`, with no variables; variables are where the growth happens.
- **G3 and G12 assume the earlier statements compile**, because C# reports the first error. They
  also cover only the positions stated: for G3 the top level and the then-block of a top-level
  `if`; for G12 a top-level `return x` or `let`.
- **G1 and G2 describe successful runs.** The trace of a run that fails part-way is not modelled.
- **G10 needs `Host.sigWf`** (no lists of lists or dictionaries of lists from host functions), one
  hypothesis more than first planned. Without it the model has a counterexample. The witness
  `G10_hypotheses_satisfiable` is weak: its host function always throws. `G1_cex_hostObject` meets
  all the G10 hypotheses with a host function that successfully returns an object. No witness has a
  host function that returns a list.
- **`G2_cex_nonConforming` is a model artifact**: a C# `Dictionary<string, decimal>` cannot hold a
  list. It shows why G2 needs the conformance hypothesis.
- **Corpus:** compile errors are matched by kind, not by message. Missing strings and booleans are
  not exercised, and `matches` has no case that returns true.
- **Culture:** C# was compared only between en-US and de-DE, with no invariant-culture baseline.
- **Value-type defaults:** `bool` and `DateTime` read through a null parent were confirmed once by
  a spike, not by a lasting test. `Schema.valueType` is not restricted to number, bool and date
  members.
- **G7 thresholds** were measured on one Windows machine. The test asserts only the crash, not the
  level.
- **Lean is not in CI.** `lake build` is a local check.
