# Simpra safety guarantees

This document says what a Simpra script can and cannot do to the application that runs it. For
each guarantee it states the conditions, the attack it rules out, and the evidence: a theorem in
the Lean 4 model (`formal/`) or a C# test against the real library (`src/AltaSoft.Simpra`). You
do not need to read Lean to use it. Theorem names are given only as evidence.

Some guarantees do **not** hold in the real library. Each of these is a finding. The
[findings table](#findings) lists all of them, with a test that reproduces it and a suggested fix.
The most serious ones were crashes of the host process (deep nesting, G7), unbounded regex time
(G4), unbounded memory (G6) and the reach of scripts into the model's methods and reflection (G1);
all are fixed, as is the silent repair of syntax errors (F26). Accepted:
absurdly deep nested `if` blocks with certain conditions parse in about cubic time (F28).

## Summary

| # | Guarantee | Status |
|---|---|---|
| G1 | Capability confinement | Holds: no `System.Object` members, accessors or reflection types reachable (F7, F8, F13 fixed); public model methods are host members (H1). Proven-conditional in the model, with host results as trusted roots |
| G2 | Immutability | Proven for objects; Proven-conditional for lists (model conforms to its types). In-place writes to model lists are rejected (F10 fixed) |
| G3 | `$mutable on` rejected under `Immutable` | Proven at the top level and in the then-block of an `if` (one level), even if the branch never runs |
| G4 | Termination | Proven. Each regex match is bounded by `RegexTimeout` (F4 fixed); memory is not bounded (G6) |
| G5 | Linear number of steps | Proven: steps ≤ size (F5 fixed). Steps are not time (G4, G6) |
| G6 | Bounded memory | Holds per value: no string or list a script builds exceeds `MaxValueSize` (F2, F3 fixed) |
| G7 | No stack overflow | Holds: nesting limit `MaxNestingDepth` (128) and stack checks give a `SimpraException` (F1 fixed) |
| G8 | No invalid element access | Holds: reads give a missing value; out-of-range writes are a `SimpraException` (F15 fixed) |
| G9 | Failures are catchable exceptions | Holds (F1, F2, F3, F26 fixed). Unknown characters such as `;` are skipped by the lexer (intended) |
| G10 | Type soundness | Proven-conditional |
| G11 | Determinism | Proven-conditional (host, culture). `GetHashCode()` is no longer callable (F13 fixed) |
| G12 | Scope safety | Partially holds: proven for a top-level `return x` of an undeclared `x` and a top-level `let` that redeclares a variable or a model property; a reserved word as a name is a syntax error (`SimpraException`, F24, F26 fixed) |
| G13 | Missing-value safety | Holds (F16 fixed); value-type defaults are intended (F11, F12) |
| G14 | Directive scoping | Holds: `$mutable on` only at the top level (F6 fixed), nested runs restore the flag (F9 fixed) |
| G15 | Safe indexing | Holds (F15, F17 fixed); a 32-bit index overflow is a documented `OverflowException` |
| G16 | No `NullReferenceException` | Holds: reads give a missing value, a write through null is a `SimpraException` (F16 fixed) |
| G17 | Exception whitelist | Proven-conditional: only `SimpraException`, overflow, division by zero and host exceptions (F15–F25 fixed) |
| G18 | Safe conversions | Holds: an unparsable `number(…)`/`date(…)` is a `SimpraException` (F19 fixed) |
| G19 | Empty and missing aggregates | Holds for empty and missing lists from data; the literal `[]` is a compile-time `SimpraException` (F20 fixed) at compile time |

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
| H1 | Host members are safe | Model properties and external functions do no unsafe work and are deterministic. A host function that writes the model or does I/O is outside these guarantees. An exception thrown by a host member passes through to the caller (allowed by G17). Objects a host member returns are trusted. Public model methods are host members too; `System.Object` members, property accessors and reflection-typed members are never reachable (F7, F8, F13 fixed) |
| H2 | .NET primitives behave as documented | `Regex`, `decimal`, `DateTime`. Regex cost is not modelled. Decimal precision beyond 28 digits is not modelled |
| H3 | The parser matches the grammar | The model starts from the syntax tree. Parser behaviour (reserved words, nesting depth, stack use) is outside the model |
| H4 | Sync and async agree | `ExecuteAsync` has the same semantics as `Execute`. No known violation (F14, an empty `if`/`else` block, is fixed) |

## What these proofs do and don't cover

- **The proofs are about a model, not the C# code.** The Lean model (`formal/Simpra/`) is a small
  evaluator written to mirror the C# visitor. Agreement between model and library is shown by
  evidence, not proof.
- **Conformance corpus.** 61 programs in `formal/corpus/` with expected results in
  `corpus/expected.json`. Lean checks at build time that the model produces exactly that file
  (`ConformanceCheck.lean`). The C# test `ConformanceTests.Corpus_MatchesExpected` runs the same
  programs through `Execute` and `ExecuteAsync` and compares. The model agrees with `Execute` on
  all 61, and so does `ExecuteAsync` (it differed on `if_empty_blocks.simpra` until finding F14
  was fixed; `asyncDivergences` in `Conformance.lean` is now empty).
- **C# probes.** Every guarantee has `Guarantee_*` tests (the guarantee holds) or `Finding_*`
  tests (it does not) in `tests/AltaSoft.Simpra.tests/Safety/`. Each runs on the sync and the async
  path. A `Finding_*` test asserts the expected safe behaviour, so it fails until the bug is
  fixed; it then becomes a `Guarantee_*` test.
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

- **Guarantee:** a script can reach only the model's public properties, the external functions
  object and the built-in functions. No file, network, process, reflection or type loading.
- **Status: Holds** in C#; **Proven-conditional** in the model (host results are trusted roots, H1).
  Fixed findings:
  - function calls `f(args)` resolved on the **model type first**, so every public method of the
    model was callable, including `System.Object` members (`GetType()`, `ToString()`, `Equals()`,
    `GetHashCode()`) and property getters (`get_Amount()`); `GetType().Assembly.Location` returned
    the host assembly's file path (F7, F13). Now `System.Object` members and compiler-generated
    methods (property accessors, operators) are never callable, on the model or the functions object.
    Ordinary public model methods stay callable: they are host members (H1);
  - a model property, member or host-function result of a reflection type (`Type`, `MemberInfo`,
    `Assembly`, `Module`, delegates, anything in `System.Reflection`, and arrays or generics of
    those) was readable, with its whole property graph (F8). It is now a `SimpraException` at
    compile time.
- **What else holds:** the grammar has no `obj.method()` syntax, so a returned object allows only
  property reads, never method calls. Non-public methods (`MemberwiseClone`, `Finalize`) and unknown
  names are a `SimpraException`. The model has no file, network or process effect at all; only host
  members could do such work (H1).
- **Holds when (Lean):** every effect of a successful run is a property read or write on an object
  reachable from the model or from a host result, a call to a function named in the program text,
  a list write, or a regex call. Host results count as trusted roots (H1). That model data is not
  written in immutable mode, and model lists never, comes from G2, not G1.
- **Prevents:** a rule author reading files, opening sockets, starting processes or reading host
  details through the language itself.
- **Evidence:** `G1_capability`; `G1_capability_rootOnly` (the stricter "model root only" form,
  under the hypothesis that host members return no objects); `G1_cex_hostObject` (why host results
  must be roots). Tests: `CapabilityTests.Guarantee_G1_NonPublicAndUnknownFunctionsRejected`,
  `CapabilityTests.Guarantee_G1_ModelObjectMethods_AreNotCallable`,
  `CapabilityTests.Guarantee_G1_TypeProperty_IsNotReadable`,
  `CapabilityTests.Guarantee_G1_HostFunctionReturningType_IsRejected`,
  `CapabilityTests.Guarantee_G1_ObjectMembersAndAccessors_NeverCallable`,
  `CapabilityTests.Guarantee_G1_OrdinaryModelMethod_IsCallable`.

### G2 Immutability

- **Guarantee:** under `Immutable`, or `DefaultImmutable` with no `$mutable on` anywhere in the
  script text, the model is unchanged after execution (successful run).
- **Holds when:** for model object properties, always. For model lists, when the model conforms to
  its declared types (as C#'s static types ensure; see G10).
- **Prevents:** a rule author changing the host's data.
- **Status: Proven** for object properties; **Proven-conditional** for lists (the model conforms
  to its declared types). Reading a model list gives the script a copy, and writes to nested
  objects are rejected. An in-place write to a list that is not a local variable (`Values[1] = 9`,
  `Values += 4`, `Child.List += x`) is rejected at compile time under every option, with a message
  pointing to whole-list assignment (`Values = Values + 4`, under mutable state). Fixed finding
  F10: such writes were accepted, went to a copy and were silently lost.
- **Evidence:** `G2_noModelWrites` (objects, no hypotheses), `G2_modelListsUntouched`,
  `G2_immutable` (lists, conformance hypotheses), `G2_localAliasing` (script lists alias each other;
  model lists do not), `G2_modelListWriteRejected`, `G2_modelListWriteRejected_corpus`.
  `G2_cex_nonConforming` shows the list half fails on a model that does not conform to its types;
  this cannot happen in C#. Tests: `ImmutabilityTests.Guarantee_G2_ModelWriteRejected_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_LocalCopyOfModelList_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_LocalCopyOfObjectList_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_ModelListWrite_ModelUnchanged`,
  `ImmutabilityTests.Guarantee_G2_TestModelCustomerListUnchanged`,
  `ImmutabilityTests.Guarantee_G2_ModelListWrite_IsRejected`,
  `ImmutabilityTests.Guarantee_G2_WholeListAssignment_StillWorks`.
- A host function that writes the model is outside this guarantee (H1). Note that
  `DefaultImmutable` was defeated by a `$mutable on` in code that never runs (F6); that directive is
  now rejected outside the top level (G14).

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
- **Status: Proven** (termination). Lean accepts the evaluator only because it is structurally
  recursive. Each `matches`/`like` comparison stops after `SimpraCompilerOptions.RegexTimeout`
  (default 1 s) with a `SimpraException` (F4, fixed: a catastrophically backtracking regex such as
  `'^(a+)+$'` ran for hours on a 40-character input). Memory is not bounded (G6), and compiling
  nested `if` blocks with conditions such as `a > 1 and b` takes about cubic time in the depth
  (F28, accepted: noticeable only far beyond realistic depths).
- **Prevents:** infinite loops and runaway regex matches.
- **Evidence:** `G4_terminates`. Tests: `ResourceTests.Guarantee_G4_CatastrophicRegex_IsBounded`,
  `ResourceTests.Guarantee_G4_RegexTimeout_IsConfigurable` (`matches` and `like`),
  `ResourceTests.Guarantee_G4_OrdinaryRegex_Unaffected`.

### G5 Linear number of steps

- **Guarantee (as specified):** evaluation time is bounded by a linear function of the script size.
- **Status: Proven** for steps: the number of evaluator steps is at most the script size, for every
  script. Until finding F5 was fixed, a chained comparison (`x < 5 and > 0`) evaluated its left
  operand twice, so nesting gave at least 2^n steps from a script of size 6n+1, and a host call in
  that operand ran 2^n times. The step bound is not a time bound: one step can build a huge string
  or run a slow regex (G6, F4).
- **Prevents (where it holds):** scripts whose run time explodes relative to their length.
- **Evidence:** `G5_steps`, `G5_steps_size` (steps ≤ size), `G5_chained_linear` (the former
  counterexample `chainNest n` now takes at most 6n+1 steps). Tests:
  `EvaluationCountTests.Guarantee_G5_PlainComparison_CallsHostOnce`,
  `EvaluationCountTests.Guarantee_G5_ChainedComparison_EvaluatesLeftOperandOnce`.

### G6 Bounded memory

- **Guarantee:** every string or list a script builds is bounded in size.
- **Status: Holds per value**, with a configurable bound. `SimpraCompilerOptions.MaxValueSize`
  (default 1 048 576) limits every string (characters) and list (elements) a script builds with
  `+`, `*` or `+=`; the size is checked before the value is allocated, so `'x' * 2000000000` fails
  at once instead of allocating 4 GB. A script has no loops, so it creates at most one value per
  evaluation step (G5), and a run allocates at most about `size × MaxValueSize`. Values read from
  the model or returned by host functions are not limited (H1). Fixed findings: `a = a + a`
  repeated k times built a string (or, with `l += l`, a list) of length 2^(k+1), and `'x' * k`
  built k characters from three tokens; a script of about 30 lines exhausted memory (F2, F3).
- **Prevents:** a script exhausting server memory.
- **Evidence:** `G6_concat_bounded` (every concatenation result has at most `maxValueSize`
  characters), `G6_repeat_bounded` (`'x' * k` returns k characters up to the limit, and fails
  beyond it), `G6_doubling_capped` (doubling still doubles up to the limit), and
  `G6_linear_concatFragment`. The model fixes the default limit; C# lets the host configure it.
  Tests: `ResourceTests.Guarantee_G6_ValueSize_HitsLimit` (string doubling, `+=`, list doubling,
  list `+`, repeat of 2 000 000 and 2 000 000 000), `ResourceTests.Guarantee_G6_SmallDoubling_StillRuns`,
  `ResourceTests.Guarantee_G6_MaxValueSize_IsConfigurable`, `ResourceTests.Guarantee_G6_ModelValues_AreNotLimited`.

### G7 No stack overflow

- **Guarantee:** compiling and evaluating a script never overflows the stack; a script that is too
  deep is rejected with a catchable `SimpraException`.
- **Status: Holds** (F1, fixed). In the model, recursion depth is at most the depth of the syntax
  tree. In C#, four things are recursive: the ANTLR parser (once per nesting level), the visitor
  (once per level of the parse tree, so a flat chain `1 + 1 + … + 1` is as deep as it is long), the
  async rewriters (`Async/Expressions`, once per level of the expression tree) and the .NET
  expression compiler (which guards itself). Before the fix, on a 1 MB thread, 1 000 nested
  parentheses, unary operators or `when` expressions crashed the process in the parser, a chain of
  2 000 terms crashed it in the visitor, and on the async path an `and`/`or` chain of 1 500 terms
  crashed it in `ContinuationBuilder`; a stack overflow cannot be caught in .NET. Now:
  - nesting deeper than `SimpraCompilerOptions.MaxNestingDepth` (default 128) is rejected after
    parsing, by a walk that uses no recursion. Parentheses, `[ ]`, unary operators, `has value`,
    `when`, function-call arguments, indexes and `if` blocks count; chains do not;
  - the parser (`SimpraParser.StackGuard.cs`), the visitor and the six async rewriters call
    `RuntimeHelpers.EnsureSufficientExecutionStack` before every recursive step, which throws a
    catchable exception before the stack runs out; `Simpra` reports it as a `SimpraException`.
    This covers nesting beyond the parser's reach before the depth check runs, and long chains.
  Measured in the child process on a 1 MB thread, Debug build, sync and async:
  - parentheses, unary minus, `not`, nested `when`: 128 levels compile; 129, 1 000, 5 000 and
    50 000 are a `SimpraException`;
  - nested `if`: 128 compiles; 129, 300 and 400 are a `SimpraException` (deeper was not run,
    because parsing it takes minutes, F28);
  - flat chains (`+`, string `+`, `and`, `or`): 1 000 terms compile on both paths; from 1 250 to
    50 000 terms the result is a `SimpraException`, except `and`/`or` on the sync path, which
    compile up to 1 750 terms. No shape or length overflowed the stack.
  The longest chain that compiles depends on the thread's stack size (1 MB here; Linux threads
  usually have more) and the build; beyond it the script is rejected, never a crash.
- **Prevents:** a script taking down the host with a few kilobytes of parentheses.
- **Evidence:** `G7_depth` (model only). Tests: `ResourceTests.Guarantee_G7_ModerateNesting_Compiles`,
  `ResourceTests.Guarantee_G7_ModerateNesting_RunsInChildProcess`,
  `ResourceTests.Guarantee_G7_DeepScript_RejectedWithSimpraException` (child process
  `tests/AltaSoft.Simpra.Crash`: parentheses, unary minus, nested `when`, flat `+` and `and` chains),
  `ResourceTests.Guarantee_G7_MaxNestingDepth_IsExact`, `ResourceTests.Guarantee_G7_MaxNestingDepth_IsConfigurable`,
  `ResourceTests.Guarantee_G7_LongFlatChain_IsNotNesting`,
  `ResourceTests.Guarantee_G7_LongLogicalChain_NeverCrashes` (the 1 500-term async case; it fails
  when the `ContinuationBuilder` check is removed), `ResourceTests.Guarantee_LimitOptions_RejectNonPositiveValues`.

### G8 No invalid element access

- **Guarantee:** reading a list element out of range gives the missing value; writing one out of
  range is a `SimpraException`. Neither throws a raw .NET exception.
- **Status: Holds.** Reads: indexes 0, negative, past the end, fractional and on a missing list all
  give the missing value. The only read error is `OverflowException` for an index near -7.9e28 (a
  documented overflow). Writes: `a[5] = 1` on a two-element list, or a write to a missing list, is a
  `SimpraException` (F15, fixed: it was `ArgumentOutOfRangeException`).
- **Evidence:** `G15_listIndexOutOfRange`, `G15_listIndexErrors`. Tests:
  `ErrorWhitelistTests.Guarantee_G15_ListIndexReads`, `ErrorWhitelistTests.Guarantee_G15_IndexIntoNullList`,
  `ErrorWhitelistTests.Guarantee_G17_RunTimeError_IsWhitelisted`,
  `ErrorWhitelistTests.Guarantee_G15_G18_RunTimeFixes_ExactResults`.

### G9 Failures are catchable exceptions

- **Guarantee:** a failing script raises an exception the host can catch, never a process crash.
- **Status: Holds.** Failures are `SimpraException` (compile time, and
  run-time errors of built-ins), `OverflowException`, `DivideByZeroException`, or an exception of a
  host member (H1). Deep nesting is rejected instead of overflowing the stack (G7, F1 fixed). A
  string or list that would exceed `MaxValueSize` is a `SimpraException` before it is allocated
  (G6, F2, F3 fixed), so a run allocates at most about `size × MaxValueSize`; values from the model
  or host functions are not limited (H1). A syntax error is a `SimpraException` with its line and
  column at compile time, and nothing is printed to the console (F26 fixed: the parser repaired
  it, so `return 1 += 2` returned 1). The one repair kept is a missing `end` of a `when`
  expression, added where the expression cannot continue; inside an `if` block that is not
  possible and the script is rejected (before the fix it parsed as empty and returned null).
  The lexer skips characters that start no token (`ERROR: . -> channel(HIDDEN)` in
  `SimpraLexer.g4`), so `return 1;` and `return 1 @` return 1 without an error. This is
  **intended** (owner, 2026-11-30): rejecting them could break scripts that end lines with `;`.
- **Evidence:** `G17_errorWhitelist` (the complete list of run-time errors in the model). Tests:
  `ErrorWhitelistTests.Guarantee_G9_G17_FailuresAreWhitelisted`,
  `ResourceTests.Guarantee_G7_DeepScript_RejectedWithSimpraException`,
  `ErrorWhitelistTests.Guarantee_G9_SyntaxError_IsRejectedWithSimpraException`,
  `ErrorWhitelistTests.Guarantee_G9_SyntaxError_ReportsPosition`,
  `ErrorWhitelistTests.Guarantee_G9_MissingEndOfWhen_IsAccepted`,
  `SyntaxErrorConsoleTests.Guarantee_G9_Parser_WritesNothingToConsole`.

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
  Fixed finding: `GetHashCode()` resolved to the model object's method, so two models with equal
  data gave different results (F13); `System.Object` members are no longer callable.
- **Evidence:** `G11_deterministic`. Tests: `DeterminismTests.Guarantee_G11_StringOfNumber_IndependentOfCulture`,
  `DeterminismTests.Guarantee_G11_DateParsing_IndependentOfCulture`,
  `CapabilityTests.Guarantee_G11_GetHashCode_IsNotCallable`.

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
  covered by a theorem; the C# test checks `return y + 1`. A reserved word as a name (`let return = 1`) is a
  `SimpraException` at compile time: a syntax error at the reserved word (F24, F26 fixed; it was
  `NullReferenceException`); the parser is not modelled (H3). A `let` inside a
  branch is visible after the branch (program scope); after a
  branch that did not run, the variable is missing.
- **Evidence:** `G12_undeclared`, `G12_noRedeclare`, `G12_noRootShadow`. Tests:
  `ScopeTests.Guarantee_G12_ScopeErrorsAreSimpraExceptions`,
  `ScopeTests.Guarantee_G12_LetInsideBlockIsProgramScoped`,
  `ScopeTests.Guarantee_G12_LocalVariableAfterBlock`.

### G13 Missing-value safety

- **Guarantee:** missing values (`null` in the model) propagate through `has value`, arithmetic,
  comparisons and built-ins without a `NullReferenceException`.
- **Status: Holds.** All reads are safe (G16, G19, G10), a write through a null object is a
  `SimpraException` (F16, fixed), and `number(…)`/`date(…)` of a missing string is missing. By design, a non-nullable .NET value type reads as a present 0/false/`DateTime.MinValue`,
  not missing (F11, F12: intended, see G16).
- **Evidence:** `G16_memberOfNull`, `G16_writeThroughNull`, `G19_lengthMissing`, `G18_numberMissing`.
  Tests: `ScopeTests.Guarantee_G13_MissingValues`, `ErrorWhitelistTests.Guarantee_G16_NullChildAndString`,
  `ErrorWhitelistTests.Guarantee_G16_NullString_LengthIsZero`.

### G14 Directive scoping

- **Guarantee:** `$case_sensitive` and `$mutable` affect only the code after them in the same run,
  and nothing leaks into other runs.
- **Status: Holds.** Each run starts from the compiler options, and directives apply in order.
  Separately compiled delegates do not affect each other, also on parallel threads. Two findings
  are fixed:
  - `$mutable on` takes effect at compile time, so inside a branch that never runs it used to
    enable later model writes under `DefaultImmutable` (F6). It is now allowed only at the top level
    of a script, where text order is execution order; inside a block it is a `SimpraException`
    (`$mutable off` in a block is still allowed: it only makes later writes fail to compile).
  - A host function that itself runs a Simpra script reset the outer script's `$case_sensitive`
    (F9). Every program now restores the caller's flag when it ends. This is outside the model.
- **Prevents:** one script's settings changing another script's result, and a dead directive
  enabling writes.
- **Evidence:** `G14_directiveScope`, `G14_directiveExample`, `G14_nestedMutableRejected` (any block
  with a nested `$mutable on` is rejected whenever mutability can be enabled), `G14_mutableNotTextual`.
  Tests: `DeterminismTests.Guarantee_G14_CaseSensitivityDoesNotLeakBetweenRuns`,
  `DeterminismTests.Guarantee_G14_MutableDirectiveInDeadBranch_DoesNotEnableWrites`,
  `DeterminismTests.Guarantee_G14_TopLevelMutableOn_StillEnablesWrites`,
  `DeterminismTests.Guarantee_G14_NestedRun_KeepsOuterCaseSensitivity`.

### G15 Safe indexing, all forms

- **Guarantee:** list indexes, dictionary keys and `substring` arguments out of range never throw a
  raw .NET exception.
- **Status: Holds.** List reads give the missing value and out-of-range writes are a
  `SimpraException` (G8). A missing dictionary key, a null dictionary and a null key (F17, fixed:
  it was `ArgumentNullException`) give the missing value for reference-type values. `substring`
  clamps out-of-range start and count, also when start + count passes the 32-bit range
  (`substring('abc', 2, 2147483647)` is `'bc'`; F17, fixed: it was `ArgumentOutOfRangeException`).
  A start or count outside the 32-bit range gives a documented `OverflowException`
  (`G15_substringErrors`). By design, a missing key of a dictionary of a value type
  (`Dictionary<string, decimal>`) reads as a present 0 (F11, intended).
- **Evidence:** `G15_listIndexErrors`, `G15_listIndexOutOfRange`, `G15_dictRead`,
  `G15_dictRead_value`, `G15_dictNullKey`, `G15_substringErrors`,
  `G15_corpus_valueDictMissingKey_present`. Tests: `ErrorWhitelistTests.Guarantee_G15_ListIndexReads`,
  `ErrorWhitelistTests.Guarantee_G15_DictionaryMissingKey`, `ErrorWhitelistTests.Guarantee_G15_IndexIntoNullList`,
  `ErrorWhitelistTests.Guarantee_G15_SubstringClamps`,
  `ErrorWhitelistTests.Guarantee_G15_MissingKeyOfValueTypeDictionary_IsDefault`,
  `ErrorWhitelistTests.Guarantee_G15_G18_RunTimeFixes_ExactResults`.

### G16 No `NullReferenceException` from script code

- **Guarantee:** null sub-objects, null strings and lists, and null list elements become missing
  values.
- **Status: Holds.** Reading through a null object never throws (proven, no hypotheses). Writing
  through a null object (`NullChild.Name = 'x'` under `DefaultMutable`) is a `SimpraException` at the
  assignment's position (F16, fixed: it was `NullReferenceException`). By design, a non-nullable
  value-type member read through a null parent is a present default, not missing (F12, intended).
- **Evidence:** `G16_memberOfNull`, `G16_memberOfNull_hasValue`, `G16_writeThroughNull`,
  `G16_corpus_nullParentValueMember_present`. Tests: `ErrorWhitelistTests.Guarantee_G16_NullChildAndString`,
  `ErrorWhitelistTests.Guarantee_G16_NullString_LengthIsZero`,
  `ErrorWhitelistTests.Guarantee_G16_NullListElement_HasNoValue`,
  `ErrorWhitelistTests.Guarantee_G16_AppendToNullList`,
  `ErrorWhitelistTests.Guarantee_G16_NullParentValueTypeMember_IsDefault`,
  `ErrorWhitelistTests.Guarantee_G16_WriteThroughMissingObject_HasPosition`.

**The value-type default (F11, F12) is intended** (library owner's decision, 2026-11-27). C# reads a missing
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
behaviour exactly, and the tests are `Guarantee_*` tests that pin it. A host that needs scripts to
tell a missing value from 0 should declare the member nullable (`decimal?`).

### G17 Exception whitelist

- **Guarantee:** the only exceptions a script can cause are `SimpraException` (compile time, and
  run-time errors of built-ins), exceptions thrown by host members (H1), and the documented
  `OverflowException` and `DivideByZeroException`. No `InvalidOperationException`,
  `NullReferenceException`, `ArgumentOutOfRangeException` and so on.
- **Status: Proven-conditional**, under the G10 hypotheses: the theorem lists every error a run can
  produce: a compile-time error (only if the type check fails), overflow, division by zero, a host
  exception, a regex timeout, or a run-time `SimpraException` from a built-in (`Err.script`). No raw
  .NET exception is reachable: `KnownUnlisted` is empty. Fixed findings:
  - compile time (F20, F22–F25): any exception the visitor does not report itself (an `Expression`
    factory rejecting a type, or a null from the parser's error repair) is wrapped in a
    `SimpraException` at the innermost node's line and column, with the original as
    `InnerException`, also for code that never runs. Any other exception of the compile phase (the
    async rewriters, `Expression.Lambda`, `Compile`) is wrapped too, without a position. No host
    code runs while compiling, so this cannot hide a host exception (H1);
  - run time (F15–F19, F21): each built-in reports its own errors (table below).
- **Evidence:** `G17_errorWhitelist`, `KnownUnlisted` (empty). Tests:
  `ErrorWhitelistTests.Guarantee_G9_G17_FailuresAreWhitelisted`,
  `ErrorWhitelistTests.Guarantee_G17_ListDivisionInUnreachedBranch_DoesNotThrow`,
  `ErrorWhitelistTests.Guarantee_G17_RunTimeError_IsWhitelisted`,
  `ErrorWhitelistTests.Guarantee_G17_CompileTimeError_IsSimpraException`,
  `ErrorWhitelistTests.Guarantee_G17_CompileTimeError_HasPosition`,
  `ErrorWhitelistTests.Guarantee_G17_InvalidRegex_IsSimpraException`,
  `ErrorWhitelistTests.Guarantee_H4_EmptyBlock_ReturnsOneOnBothPaths` (F14, fixed).

The conformance corpus checks the compile-time wrapping: an `Err.reject x` entry must be a
`SimpraException` whose `InnerException` has type `x`.

| Former raw exception | Run-time cause | Now |
|---|---|---|
| `InvalidOperationException` | list division `a / a` | `SimpraException`, still at run time (a division in a branch that never runs is harmless) |
| `ArgumentOutOfRangeException` | index write out of range or on a missing list | `SimpraException` |
| `ArgumentOutOfRangeException` | `round(x, d)` with d outside 0..28 | `SimpraException` |
| `ArgumentOutOfRangeException` | `'a' * -1` | `''` |
| `ArgumentOutOfRangeException` | `substring` start + count past the 32-bit range | clamped (`'bc'`) |
| `ArgumentOutOfRangeException` | date `+`/`-` out of range | `OverflowException` |
| `FormatException` | `number('abc')`, `date('x')` | `SimpraException` naming the text |
| `ArgumentNullException` | dictionary read with a null key | missing value |
| `RegexParseException` | `matches` with an invalid pattern | `SimpraException` |
| `NullReferenceException` | member write through a null object | `SimpraException` with position |

### G18 Safe conversions

- **Guarantee:** `number(...)`, `date(...)` and the implicit conversions between Simpra and host
  types never throw an undocumented exception.
- **Status: Holds.** `number`/`date` of a missing string is missing; of an unparsable string it is
  a run-time `SimpraException` naming the text (`number: 'abc' is not a number`). F19, fixed: it
  threw `FormatException`. A missing value was tried first and rejected by the owner
  (2026-11-30): it compares as 0, so `when number('abc') < 1000 then 'approve'` approved invalid
  input. A number with more than 28 digits is a documented `OverflowException`; implicit
  conversions never fail after compilation (G10).
- **Evidence:** `G18_number` (fails only with overflow or that `SimpraException`),
  `G18_numberMissing`, `G18_date` (fails only with that `SimpraException`). Tests:
  `ErrorWhitelistTests.Guarantee_G18_ConversionFailure_IsSimpraException`,
  `ErrorWhitelistTests.Guarantee_G15_G18_RunTimeFixes_ExactResults`,
  `ErrorWhitelistTests.Guarantee_G9_G17_FailuresAreWhitelisted`.

### G19 Empty and missing aggregates

- **Guarantee:** `sum`, `length`, `any in` and `all in` on empty or missing lists have defined
  results.
- **Status: Partially holds.** Proven for empty and missing lists that come from data or
  variables: `sum` of an empty list is 0, `sum` of a missing list is
  missing (not 0), `length` of a missing list or string is 0, `any in` an empty or missing list is
  false and `all in` is true. The literal `[]` (`sum([])`) has no element type, and is rejected at
  compile time with a `SimpraException` (F20, fixed: it was `InvalidOperationException`).
- **Evidence:** `G19_sum`, `G19_lengthMissing`, `G19_anyAllEmpty`. Tests:
  `ErrorWhitelistTests.Guarantee_G19_EmptyAndMissingAggregates`,
  `ErrorWhitelistTests.Guarantee_G19_LengthOfObjectList_IsSimpraException`,
  `ErrorWhitelistTests.Guarantee_G19_EmptyListLiteral_IsSimpraException`.

## Findings

Each row is a behaviour of the real library that breaks a guarantee. Each one has a
`Finding_F<n>_*` test (trait `Category=SafetyOpenFinding`) in `tests/AltaSoft.Simpra.tests/Safety/`
that asserts the **expected safe behaviour**, so it fails until the finding is fixed. Its failure
message shows the observed behaviour, which is C# evidence for the Lean counterexample in the last
column. A test's comment says what it asserts (SAFE BEHAVIOUR) and what was observed (OBSERVED). When
a finding is fixed, its test passes; rename it to `Guarantee_*` and change its trait to
`SafetyGuarantee`. To run the suite without the open findings:
`dotnet test --filter "Category!=SafetyOpenFinding"`. F11 and F12 are intended behaviour and are
pinned by `Guarantee_*` tests.

Every probe runs through `Execute` (sync) and `ExecuteAsync` (async); "same" means both behave the
same. "Compile" and "run" give the phase.

**Severity**, highest first:

1. **Crash**: the host process dies or a server resource is exhausted. This includes the
   uncatchable stack overflow, out-of-memory, and exponential time (denial of service).
2. **Model write**: the script changes host data it should not, or reaches host capabilities it
   should not (the G1 reflection reads, which disclose the host's file path).
3. **Wrong result**: the script returns a silently wrong or misleading value, or sync and async
   disagree.
4. **Undocumented exception**: a raw .NET exception instead of `SimpraException` or a documented
   error. The host can catch it, but cannot tell a script error from a bug.

**Suggested fixes** use these hardening ideas: **Limits** (resource limits in
`SimpraCompilerOptions`: regex timeout, maximum nesting depth checked before parsing, maximum string
and list length), **Cost analysis** (a compile-time bound on value sizes), **Manifest** (a
capability manifest of reachable host members, and resolving `f(args)` only on the functions
object), **Immutable views** (read-only wrappers for model collections), **Wrap** (turn the
exception into a `SimpraException` with the script position).

| # | Guarantee | Scenario (script) | Observed (sync / async) | Expected safe behaviour | Severity | Suggested fix | Test | Lean reference |
|---|---|---|---|---|---|---|---|---|
| F1 | G7, G9 | `return ((((1))))` nested 1 000 or 100 000 deep; also unary chains, nested `when`, and flat chains of 5 000+ terms (child process, 1 MB thread) | Was: the process died with `Stack overflow` in the ANTLR parser (`SimpraParser.exp`) or, for flat chains, in the visitor (`VisitBinary`). **Fixed** (2026-11-27): `MaxNestingDepth` (128) after parsing, plus stack checks in the parser and visitor; every shape is a `SimpraException` | `SimpraException`; the process survives | Crash | Done | `ResourceTests.Guarantee_G7_DeepScript_RejectedWithSimpraException`, `ResourceTests.Guarantee_G7_MaxNestingDepth_IsExact` | Outside the model (H3); `G7_depth` bounds model recursion only |
| F2 | G6 | `let a = 'xx'` then `a = a + a` k times; same with `let l = [1, 2]` and `l += l` | Was: length 2^(k+1) (2 097 152 at k = 20; about k = 30 gave `OutOfMemoryException`). **Fixed** (2026-11-27): `MaxValueSize` (default 1 048 576) is checked before every `+`, `*` and `+=` that builds a string or list; beyond it, `SimpraException` | `SimpraException` when a size limit is exceeded | Crash | Done | `ResourceTests.Guarantee_G6_ValueSize_HitsLimit` | `G6_concat_bounded`, `G6_doubling_capped` (formerly `G6_cex_exponential`) |
| F3 | G6 | `return length('x' * 2000000000)` | Was: needed 4 GB (2 000 000 tested). **Fixed** (2026-11-27): `SimpraException` before allocating | Size limit | Crash | Done | `ResourceTests.Guarantee_G6_ValueSize_HitsLimit` | `G6_repeat_bounded` (formerly `G6_cex_repeat`) |
| F4 | G4, G5 | `'aaaa…a!' matches '^(a+)+$'` with 18 to 28 `a`s; also `like '%a%a…%b'` | Was: no timeout; each extra `a` doubled the time (28 characters: about 12 s). **Fixed** (2026-11-27): `RegexTimeout` (default 1 s) on every `matches`/`like`, reported as `SimpraException` | Match timeout reported as `SimpraException` | Crash | Done | `ResourceTests.Guarantee_G4_CatastrophicRegex_IsBounded`, `ResourceTests.Guarantee_G4_RegexTimeout_IsConfigurable` | `G4_terminates` docstring (termination is not a time bound) |
| F5 | G5 | `when (when (F() < 5 and > 0 then 1 else 1 end) < 5 and > 0 then …` nested 1/2/3 deep | Was: host `F` called 2 / 4 / 8 times. **Fixed** (2026-11-27): `HandleChainedComparison` evaluates the operand once into a temporary; `F` runs once | The left operand of a chained comparison is evaluated once | Crash | Done | `EvaluationCountTests.Guarantee_G5_ChainedComparison_EvaluatesLeftOperandOnce` | `G5_chained_linear` (formerly `G5_cex_chained`) |
| F6 | G14, G2 | `DefaultImmutable`: `if false then $mutable on end; Amount = 1; return Amount` | Was: returned 1 and the model's `Amount` became 1. **Fixed** (2026-11-27): `$mutable on` is allowed only at the top level; inside a block it is a `SimpraException` | A directive in code that never runs has no effect | Model write | Done | `DeterminismTests.Guarantee_G14_MutableDirectiveInDeadBranch_DoesNotEnableWrites` | `G14_nestedMutableRejected`, `G14_mutableNotTextual` (formerly `G14_mutableIsTextual`) |
| F7 | G1 | `return GetType()`, `GetType().Assembly.Location`, `ToString()`, `Equals(1)`, `get_Amount()`, with or without a functions object | Was: callable; functions resolved on the model type first, including `System.Object` members and getters. **Fixed** (2026-11-27): `System.Object` members and accessors are never callable; ordinary model methods stay callable | No `System.Object` members or accessors callable | Model write (capability) | Done | `CapabilityTests.Guarantee_G1_ModelObjectMethods_AreNotCallable`, `CapabilityTests.Guarantee_G1_ObjectMembersAndAccessors_NeverCallable` | `Host.fn` covers all callable names; `G1_capability` treats host results as roots (H1) |
| F8 | G1 | Model has `public Type T => typeof(string)`; `return T.Assembly.Location` | Was: the CoreLib file path. **Fixed** (2026-11-27): a member or function result of a reflection type is a `SimpraException` at compile time | Reflection-typed members are not readable | Model write (capability) | Done | `CapabilityTests.Guarantee_G1_TypeProperty_IsNotReadable`, `CapabilityTests.Guarantee_G1_HostFunctionReturningType_IsRejected` | H1 exposure; `G1_capability` |
| F9 | G14 | Outer `$case_sensitive off` calls host `NestedRun()`, which runs a case-sensitive script; then `'a' is 'A'` | Was: the outer comparison became case-sensitive (false) after the nested run. **Fixed** (2026-11-27): every program restores the caller's `AsyncLocal` flag in a `finally` (`RestoringCaseSensitivity`) | A nested run does not change the outer run's directives | Wrong result | Done | `DeterminismTests.Guarantee_G14_NestedRun_KeepsOuterCaseSensitivity` | Outside the model (`G14_directiveScope` docstring) |
| F10 | G2 | `Values[1] = 9`, `Values += 4`, `Values -= 1` on a model list, under any mutability option | Was: accepted, applied to a copy and lost. **Fixed** (2026-11-27): rejected at compile time under every option (an in-place write to a list that is not a local variable); `Values = Values + 4` still works under mutable state | `SimpraException` under `Immutable`/`DefaultImmutable`; under `DefaultMutable` applied or rejected (rejected was chosen) | Wrong result | Done | `ImmutabilityTests.Guarantee_G2_ModelListWrite_IsRejected` | `G2_modelListWriteRejected` (formerly `G2_finding_modelListIndexWriteDropped`, `G2_finding_modelListAppendDropped`) |
| F11 | G15, G13 | `DN['zz']`, `NullDN['zz']` (`Dictionary<string, decimal>`, missing key or null dictionary) | Same: present 0, `has value` true. For `Dictionary<string, string>`: missing | **Not a bug: intended** (owner, 2026-11-27), see G16 | None | Documented in G16 | `ErrorWhitelistTests.Guarantee_G15_MissingKeyOfValueTypeDictionary_IsDefault` | `G15_dictRead`, `G15_dictRead_value`, `G15_corpus_valueDictMissingKey_present` |
| F12 | G16, G13 | `Transfer` null; `Transfer.Amount has value` (`decimal`); `Transfer.Customer.Id has value` | Same: true, value 0. Nullable members: missing. (A spike also showed `bool` reads false and `DateTime` reads `MinValue`) | **Not a bug: intended** (owner, 2026-11-27), see G16 | None | Documented in G16 | `ErrorWhitelistTests.Guarantee_G16_NullParentValueTypeMember_IsDefault` | `G16_memberOfNull`, `G16_memberOfNull_hasValue`, `G16_corpus_nullParentValueMember_present` |
| F13 | G11 | `return GetHashCode()` | Was: the model object's hash code; equal data gave different results. **Fixed** (2026-11-27) (with F7): not callable | The result depends only on the model's data | Wrong result | Done | `CapabilityTests.Guarantee_G11_GetHashCode_IsNotCallable` | `G11_deterministic` assumes a deterministic host (H1) |
| F14 | G17, H4 | Empty `if`/`else`/`else if` block, e.g. `if true then else end return 1` | Was: sync returned 1, async failed to compile with `ArgumentOutOfRangeException` (`Async/Expressions/Optimizer.cs`, `expressions[^1]` on an empty block). **Fixed** (2026-11-27) | Both paths return 1 | Wrong result | Done | `ErrorWhitelistTests.Guarantee_H4_EmptyBlock_ReturnsOneOnBothPaths` | Outside the model (H4); corpus `if_empty_blocks.simpra` |
| F15 | G8, G15, G17 | `let a = [10, 20]` then `a[5] = 1`, `a[0] = 1`, `a[-1] = 1`; `DefaultMutable` `Values[5] = 1`, `NullList[1] = 1` | Was: `ArgumentOutOfRangeException`. **Fixed** (2026-11-27): `SimpraException` from the list indexer | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G17_RunTimeError_IsWhitelisted`, `ErrorWhitelistTests.Guarantee_G15_G18_RunTimeFixes_ExactResults` | `execAssign` (Eval.lean): `Err.script` |
| F16 | G16, G17 | `DefaultMutable`: `NullChild.Name = 'x'` | Was: `NullReferenceException`. **Fixed** (2026-11-27): null check in the generated assignment; `SimpraException` with the assignment's line and column | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G16_WriteThroughMissingObject_HasPosition` | `G16_writeThroughNull` |
| F17 | G15, G17 | `D[NullStr]` (null key); `substring('abc', 2, 2147483647)` | Was: `ArgumentNullException`; `ArgumentOutOfRangeException` (integer wrap). **Fixed** (2026-11-27): missing value (null-key check, key evaluated once); `'bc'` (64-bit arithmetic) | Missing value; clamp to `'bc'` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G15_G18_RunTimeFixes_ExactResults` | `G15_dictNullKey`, `G15_substringErrors` |
| F18 | G9, G17 | `round(1, 100)`, `round(1.5, -1)`; `'a' * -1`; `date('9999-01-01') + date('9999-01-01')`; `let a = [1]; return length(a / a)` | Was: `ArgumentOutOfRangeException`; `InvalidOperationException` (list division). **Fixed** (2026-11-27): `round` → `SimpraException`; `'a' * -1` → `''`; date overflow → `OverflowException`; list division → `SimpraException`, still at run time (so `Guarantee_G17_ListDivisionInUnreachedBranch_DoesNotThrow` still holds) | `SimpraException`, a documented overflow, or `''` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G17_RunTimeError_IsWhitelisted`, `ErrorWhitelistTests.Guarantee_G15_G18_RunTimeFixes_ExactResults` | `callFn`, `binOp` (Eval.lean), `checkTicks` (Prims.lean) |
| F19 | G18, G17 | `number('abc')`, `date('x')` | Was: `FormatException`. **Fixed** (2026-11-30): `SimpraException` naming the text, at run time (a number beyond the `decimal` range is still `OverflowException`). The first fix (2026-11-27) gave a missing value; the owner reverted it because a missing number compares as 0, so `when number('abc') < 1000 then 'approve'` approved invalid input | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G18_ConversionFailure_IsSimpraException` | `G18_number`, `G18_date` |
| F20 | G19, G17 | `sum([])`, `[] any in [1]`, `[] all in [1]` (literal `[]`) | Was: compile, `InvalidOperationException`. **Fixed** (2026-11-27): compile, `SimpraException` (wrapping it) | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G19_EmptyListLiteral_IsSimpraException` | `.list []` rejected in Static.lean |
| F21 | G17 | `'abc' matches '['` | Was: run, `RegexParseException`. **Fixed** (2026-11-27): `SimpraException` | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G17_InvalidRegex_IsSimpraException` | `Host.fnConforms` (regex fails with a timeout or `Err.script`) |
| F22 | G17 | Type errors, even in code that never runs: `not 5`, `-'a'`, `'a' and true`, `if 'a' then …`, `[1, 'a']`, `'b' > 'a' and < 'c'`, `x = 1` then `x = 'a'`, `DefaultMutable` `Amount = true`, `l[true]`, `if false then let y = not 5 end` | Was: compile, `InvalidOperationException`. **Fixed** (2026-11-27): the visitor wraps it in a `SimpraException` at the node's position | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G17_CompileTimeError_IsSimpraException`, `ErrorWhitelistTests.Guarantee_G17_CompileTimeError_HasPosition` | `Err.reject` in `typecheck` (Typecheck.lean) |
| F23 | G17 | `when true then 1 else 'a' end`, `(1 is 1) < 5`, `DefaultMutable` `D['a'] = 'x'`, `return Amount.GetType()` | Was: compile, `ArgumentException`. **Fixed** (2026-11-27): `SimpraException` (wrapped). `Amount.GetType()` is now rejected earlier, as a syntax error (F26) | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G17_CompileTimeError_IsSimpraException` | `Err.reject` (Typecheck.lean) |
| F24 | G12, G17 | `let return = 1`, `let if = 1` | Was: compile, `NullReferenceException` (a null left by the parser's error repair). **Fixed** (2026-11-27): `SimpraException` (wrapped). Since F26 is fixed, the syntax error itself is reported | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G17_CompileTimeError_IsSimpraException` | Outside the model (H3) |
| F25 | G17 | `DefaultMutable`: `let z = set_Amount(7)` (a void model method) | Was: compile, `ArgumentException`; the model was unchanged. **Fixed** (2026-11-27): `SimpraException` (wrapped). Manifest (as F7) would remove the method | `SimpraException` | Undocumented exception | Done | `ErrorWhitelistTests.Guarantee_G17_CompileTimeError_IsSimpraException` | Model methods are host functions (`Host.fn`); not modelled |
| F26 | G9, G17 | `return 1 += 2`, `let return = 1`, `let if = 1`, `return Amount.GetType()` (syntax errors) | Was: ANTLR printed `line 1:9 mismatched input '+=' expecting <EOF>` to the console, repaired the tree, and the repaired program was compiled. `return 1 += 2` returned 1 (`+= 2` dropped); the others failed later with `NullReferenceException` (F24) or `ArgumentException` (F23); a `when` without `end` inside an `if` block made the whole script parse as empty (it returned null). **Fixed** (2026-11-30): `SyntaxErrorListener` and `SimpraErrorStrategy` (`SyntaxErrors.cs`) turn every syntax error into a `SimpraException` with its line and column, and print nothing. For compatibility a missing `end` of a `when` expression is still added silently where the expression cannot continue (5 existing tests omit it); the grammar is unchanged, since an optional `end` would make some scripts ambiguous. Not covered, by decision: the lexer still skips characters that start no token, so `return 1;` returns 1 (see G9) | `SimpraException` with the line and column, at compile time | Wrong result | Done | `ErrorWhitelistTests.Guarantee_G9_SyntaxError_IsRejectedWithSimpraException`, `ErrorWhitelistTests.Guarantee_G9_SyntaxError_ReportsPosition`, `ErrorWhitelistTests.Guarantee_G9_MissingEndOfWhen_IsAccepted`, `SyntaxErrorConsoleTests.Guarantee_G9_Parser_WritesNothingToConsole` | Outside the model (H3: the parser matches the grammar) |
| F27 | — | `Amount < 10 or > 40` (chained comparison with `or`; Amount = 50) | Was: false for every Amount: `HandleChainedComparison` never read the connective and always built `AndAlso`, so `or` meant `and`. **Fixed** (2026-11-27): `or` builds `OrElse` | `x < a or x > b` | Wrong result | Done (`OperatorTests.ChainedComparison_WithOrKeyword_*` updated: it pinned the AND behaviour) | `ChainedComparisonTests.Guarantee_ChainedOr_IsDisjunction` | `Eval.lean` `.chained` now honours the connective; corpus `chained_or` is now true. Found 2026-11-27 while fixing F5 |
| F28 | G4 | 100, 200, 400 nested `if` blocks | Was: compiling took 1.1 s, 7.6 s, 60 s (about cubic), in the ANTLR parser, before `MaxNestingDepth` can reject the script. **Partly fixed** (2026-11-27): two-stage parsing (SLL first, full LL only if SLL fails) parses nested `if`s with simple conditions in linear time. **Still open**: with conditions such as `a > 1 and a < 100` (which could start a chained comparison) SLL gives up and LL is still cubic (60 levels 0.36 s, 120 levels 2.4 s, 200 levels 10 s). **Accepted** (owner, 2026-11-30): no real rule nests that deep, so the grammar is kept; 30 levels compile in milliseconds | Compile time about linear in the script size | Slow compile of absurdly deep scripts | Not applied. Would be: make `else` required in `extraIf: ELSE? IF …` (the optional `else` makes a bare `if` after a block ambiguous: a new arm or a nested statement); this would remove the undocumented `else`-less arm form (`if a then … if b then … end`), which `ControlFlowTests.…FromNestedIfWithoutElse` and corpus `if_bare_extra_if` use | `ResourceTests.Guarantee_F28_NestedIfWithCompoundConditions_RealisticDepth_ParsesFast`, `ResourceTests.Guarantee_F28_NestedIfWithSimpleConditions_ParsesFast` | Outside the model (H3). Found 2026-11-27 while fixing F1 |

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
- **CI covers Lean only for `main`.** `.github/workflows/lean.yml` runs `lake build`, fails on
  `sorry` and checks the corpus, on pushes to `main` and pull requests into `main` that touch
  `formal/**`. A change to the grammar (`.g4`) runs only the C# tests: new syntax must be added to
  the model and the corpus by hand.
