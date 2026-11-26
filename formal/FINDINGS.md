# Confirmed safety findings

Each row is a behaviour of the real library (`src/AltaSoft.Simpra`) that breaks a guarantee in
`docs/superpowers/specs/2026-11-26-simpra-formal-safety-design.md`. Each one is pinned by a
`Finding_` test in `tests/AltaSoft.Simpra.tests/Safety/` (trait `Category=SafetyFinding`). These
tests assert the current, unsafe behaviour, so a fix makes them fail on purpose. Every probe runs
through `Execute` (sync) and `ExecuteAsync` (async). "Same" means both paths behave the same.
"Compile" and "run" give the phase: the test compiles first, then runs.

Tests are named `<Class>.<Method>`. Lean references are in `formal/Simpra/`.

| Guarantee | Scenario (script) | Observed (sync / async) | Safe behaviour | Test | Lean reference |
|---|---|---|---|---|---|
| G1 | Model has `public Type T => typeof(string)`; `return T.Assembly`, `T.Name`, `T.Assembly.Location` | Same: returns the `Assembly`, `"String"` and the CoreLib file path | Reflection-typed properties are not readable (SimpraException), or the exposure is documented under H1 | `CapabilityTests.Finding_G1_TypePropertyExposesReflection` | H1 exposure. `G1_capability` treats host-reachable objects as trusted roots |
| G1 | `return GetType()`, `GetType().Assembly.Location`, `ToString()`, `Equals(1)`, `get_Amount()`, with or without an external functions object | Same: functions are resolved on the **model type first** (tools.cs:198), including `System.Object` methods and property getters. `GetType()` returns `typeof(SafetyModel)`, and its assembly path is readable | `f(args)` resolves only to the external functions object and the built-ins | `CapabilityTests.Finding_G1_ModelObjectMethodsAreCallable` | **NEW.** Modelled as host functions (Task 7b): `Host.fn` abstracts every callable name, including the model type's public methods, inherited `System.Object` members and property getters (`Host.fn` docstring, Host.lean). `GetType()` results and their reflection property chains are host results, trusted under H1 (`G1_capability` docstring; `G1_capability_rootOnly` does not apply to a faithful C# host) |
| G11 | `return GetHashCode()` | Same: returns the model object's `GetHashCode()`, so two models with equal data give different results | The result depends only on the model's data | `CapabilityTests.Finding_G11_GetHashCodeDependsOnObjectIdentity` | **NEW.** `G11_deterministic` assumes a deterministic `Host` (H1) |
| G2 | `Values[1] = 9` / `Values += 4` / `Values -= 1` on a model list property, under Immutable, DefaultImmutable and DefaultMutable; then read `Values` back | Same: accepted under every option, applied to a fresh copy and lost. `Values[1]` is still 1, length still 3, model unchanged | SimpraException under Immutable/DefaultImmutable (as for scalar writes). Under DefaultMutable the write is applied or rejected, never silently dropped | `ImmutabilityTests.Finding_G2_ModelListWriteSilentlyDropped` | Reproduced by the model: `G2_finding_modelListIndexWriteDropped`, `G2_finding_modelListAppendDropped` (Counterexamples.lean; `copyList`, `isMemberLhs` excludes index targets). `G2_noModelWrites`, `G2_modelListsUntouched` hold |
| G5 | `return F()` nested in chained comparisons `when (...) < 5 and > 0 then 1 else 1 end`, depth 1/2/3, with a host call counter | Same: `F` is called 2 / 4 / 8 times | The left operand is evaluated once | `EvaluationCountTests.Finding_G5_ChainedComparison_EvaluatesLeftOperandTwice` | `G5_cex_chained`, `chainNest_steps` (Counterexamples.lean) |
| G14 | DefaultImmutable: `if false then $mutable on end; Amount = 1; return Amount` | Same: returns 1 and the model's `Amount` becomes 1. Without the dead branch the program is a SimpraException | A directive in code that never runs has no effect | `DeterminismTests.Finding_G14_MutableDirectiveIsTextual` | `G14_mutableIsTextual` (Theorems/Core.lean, `g14Prog`/`g14Plain`) |
| G14 | Outer `$case_sensitive off` calls host `NestedRun()`, which runs a case-sensitive Simpra program; the outer program then evaluates `'a' is 'A'` | Same: after the nested run the outer comparison is case-sensitive (false). `before` is true | A nested run does not change the outer run's directive state | `DeterminismTests.Finding_G14_NestedRunResetsOuterCaseSensitivity` | **NEW.** Outside the model, stated in the `G14_directiveScope` docstring. Cause: `AsyncLocal` reset in `VisitProgram` (SimpraParserVisitor.cs:51) |
| G15 | `DN['zz']` and `NullDN['zz']` (`Dictionary<string, decimal>`, missing key or null dictionary) | Same: present 0 (`has value` is true). For `Dictionary<string,string>`, `has value` is false | A missing key reads as the missing value | `ErrorWhitelistTests.Finding_G15_MissingKeyOfValueTypeDictionary_IsPresentDefault` | Modelled (Task 7b): `Ty.dict v vt` carries .NET nullability; a missing key or null dictionary reads as `v.nullRead vt` (`G15_dictRead`, `G15_dictRead_value`, Theorems/Core.lean; `G15_corpus_valueDictMissingKey_present`, Counterexamples.lean; corpus `value_dict_missing_key`) |
| G16 | `Transfer = null`; `return Transfer.Amount has value` (non-nullable `decimal`); `Transfer.Customer.Id has value` (corpus model); `NullValueChild.Amount has value` | Same: true (present `default(T)` = 0). Nullable members (`NullableAmount`, strings) give false | A member read through a null object is the missing value (`has value` false) | `ErrorWhitelistTests.Finding_G16_NullParentValueTypeMember_IsPresentDefault` | Modelled (Task 7b): `Schema.valueType`; a member of a null object reads as `t.nullRead (valueType c p)` (`G16_memberOfNull`, `G16_memberOfNull_hasValue`, Theorems/Core.lean; `G16_corpus_nullParentValueMember_present`, Counterexamples.lean; corpus `null_object_value_member`) |
| G16 | DefaultMutable: `NullChild.Name = 'x'` | Same: run, `NullReferenceException` | Write through a null object is a no-op or a SimpraException | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | `G16_writeThroughNull`; `KnownUnlisted` |
| G15/G17 | Index write out of range: `let a = [10, 20]` then `a[5] = 1`, `a[0] = 1`, `a[-1] = 1`; DefaultMutable `Values[5] = 1`, `NullList[1] = 1` | Same: run, `ArgumentOutOfRangeException` | SimpraException or no-op | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | Eval.lean:590-592 `unlisted "ArgumentOutOfRangeException"`; `KnownUnlisted` |
| G15/G17 | `D[NullStr]` (null key) | Same: run, `ArgumentNullException` | Missing value | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | `G15_dictNullKey`; `KnownUnlisted` |
| G15/G17 | `substring('abc', 2, 2147483647)` | Same: run, `ArgumentOutOfRangeException` (Int32 wrap) | Clamp to `'bc'` | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | `G15_substringErrors`; `KnownUnlisted` |
| G9/G17 | `round(1, 100)`, `round(1.5, 100)`, `round(1.5, -1)` | Same: run, `ArgumentOutOfRangeException` | SimpraException or a documented error | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | Eval.lean:390; `KnownUnlisted` |
| G17 | `'a' * -1` | Same: run, `ArgumentOutOfRangeException` | `''` or SimpraException | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | Eval.lean:263; `KnownUnlisted` |
| G17 | `date('9999-01-01') + date('9999-01-01')`, `date('0001-01-01') - date('9999-01-01')` | Same: run, `ArgumentOutOfRangeException` | Documented overflow (OverflowException/SimpraException) | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions` | Prims.lean:134; `KnownUnlisted` |
| G17 | `let a = [1]; return length(a / a)` | Same: run, `InvalidOperationException`. In a branch that never runs, also with literals (`[1] / [1]`): no error | SimpraException at compile time | `ErrorWhitelistTests.Finding_G17_RunTimeRawExceptions`, `Guarantee_G17_ListDivisionInUnreachedBranch_DoesNotThrow` | Eval.lean:291; `KnownUnlisted` |
| G17 | `'abc' matches '['` | Same: run, `RegexParseException` | SimpraException or false | `ErrorWhitelistTests.Finding_G17_InvalidRegex_ThrowsRegexParseException` | `Host` regex conformance (Typecheck.lean:547); `KnownUnlisted` |
| G18/G17 | `number('abc')`, `date('x')` | Same: run, `FormatException` | Missing value or SimpraException | `ErrorWhitelistTests.Finding_G18_ConversionFailure_ThrowsFormatException` | `G18_number`, `G18_date`; `KnownUnlisted` |
| G17 | Compile-time raw exceptions, even in unreached code: `not 5`, `-'a'`, `'a' and true`, `if 'a' then ...`, `[1, 'a']`, `'b' > 'a' and < 'c'`, `x = 1` then `x = 'a'` / `x = true`, DefaultMutable `Amount = true`, `l[true]`, `if false then let y = not 5 end` | Same: compile, `InvalidOperationException` | SimpraException | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | `Err.reject` (Typecheck.lean `ioe`). `G17_errorWhitelist` lists these as compile-time rejects |
| G17 | `when true then 1 else 'a' end`, `(1 is 1) < 5`, DefaultMutable `D['a'] = 'x'` | Same: compile, `ArgumentException` | SimpraException | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | `Err.reject` (Typecheck.lean `argEx`) |
| G17 | `return Amount.GetType()` | Same: compile, `ArgumentException` ("Instance property 'GetType' is not defined") | SimpraException | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | **NEW.** The model has a `.compile` error for an unknown member, so the kind differs (compile-time either way) |
| G17 | DefaultMutable: `let z = set_Amount(7)` (a void model method) | Same: compile, `ArgumentException` ("System.Void may not be used as a type argument"). The model is unchanged. The bare statement `set_Amount(7)` is a parse SimpraException | SimpraException | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | **NEW.** Model methods are host functions (`Host.fn`, see G1 row); the void-method compile error is not modelled |
| G12/G17 | `let return = 1`, `let if = 1` (reserved word as a name) | Same: compile, `NullReferenceException` | SimpraException | `ErrorWhitelistTests.Finding_G17_CompileTimeRawExceptions` | **NEW.** Parser/visitor level, outside the model (H3: the model starts from the AST) |
| G19 | `sum([])`, `[] any in [1]`, `[] all in [1]` (literal `[]`) | Same: compile, `InvalidOperationException` | `[]` is an empty list (0 / false / true), or SimpraException | `ErrorWhitelistTests.Finding_G19_EmptyListLiteral_ThrowsInvalidOperationException` | Static.lean:65 `.list []` gives `reject "InvalidOperationException"`; `G19_sum` docstring |
| G17 (H4) | Empty `if`/`else`/`else if` block, e.g. `if true then else end return 1` | **Sync: returns 1. Async: compile, `ArgumentOutOfRangeException`** (Async/Expressions/Optimizer.cs:100) | Both paths compile and return 1 | `ErrorWhitelistTests.Finding_G17_EmptyBlock_AsyncOnlyArgumentOutOfRange` | Outside the model (H4: sync = async). Corpus `if_empty_blocks.simpra` records the `async` result |
| G7 | `return ((((1))))` nested 1 000 and 100 000 deep, run in the child process `AltaSoft.Simpra.Crash` (1 MB main-thread stack) | Same: the process dies with `Stack overflow` (uncatchable; non-zero exit code). The trace is `SimpraParser.exp` repeated, so the **ANTLR parser** overflows first. Threshold on this machine: Debug between 600 and 625 levels, Release between 300 and 400 (200 passes in both). With a 1 000 MB thread stack 100 000 levels parse, visit, compile and run to the result 1, so the visitor and `Expression.Compile` are not the limit for parenthesised nesting | Nesting beyond the parser's capacity is a SimpraException (depth limit before parsing) and the process survives | `ResourceTests.Finding_G7_DeepNesting_CrashesProcess` (child process, about 0.2 s each), `Guarantee_G7_ModerateNesting_Compiles` (10, 100 in the test host), `Guarantee_G7_ModerateNesting_RunsInChildProcess` (200) | **NEW (C# only).** `G7_depth` bounds only the model's recursion; the docstring says the C# parser recursion is not covered. The depth at which it crashes depends on stack size and build configuration, so the test only asserts non-zero exit code, `Stack overflow` and `SimpraParser.exp` in stderr |
| G6 | `let a = 'xx'` then `a = a + a` k times, `return length(a)`, for k = 10 and 20. Same with `let l = [1, 2]` and `l += l` | Same: `length` is 2^(k+1) (2 048 / 2 097 152). A program of k+2 lines doubles its value k times, so k = 60 needs about 2 EiB (not run) | A size limit on strings and lists (SimpraException) | `ResourceTests.Finding_G6_StringDoubling_GrowsExponentially`, `Finding_G6_ListDoubling_GrowsExponentially` | `G6_cex_exponential` (dblProg: `O(n)` steps, result of length `2^(n+1)`) |
| G6 | `return length('x' * 1000000)` | Same: 1 000 000. Three tokens build a string of k characters; with k = 2 000 000 000 the same program needs 4 GB | A size limit, or `*` bounded | `ResourceTests.Finding_G6_StringRepeat_BuildsLargeStringFromThreeTokens` | `G6_cex_repeat` (3 steps, result up to 2^31-1 characters) |
| G4/G5 | `'aaaa...a!' matches '^(a+)+$'` with 18 and 22 `a`s (compiled once, best of 3 runs each) | Same: no `RegexMatchTimeoutException`, the result is false, and the time is exponential: 18 chars about 9.5 ms, 22 chars about 150 ms (ratio about 16 = 2^4; the test requires more than 8). The pattern comes from the script, so a script author controls it | A match timeout (reported as a SimpraException) or a linear-time engine | `ResourceTests.Finding_G4_RegexNoTimeout` | **NEW.** `G4_terminates` (Core.lean) docstring: termination is not a time bound, regex `matches` can be slow. `G5_steps` counts model steps, not regex cost |

## Lean `KnownUnlisted` cross-reference

`KnownUnlisted` (Theorems/Basic.lean) is `InvalidOperationException`,
`ArgumentOutOfRangeException`, `FormatException`, `ArgumentNullException`,
`RegexParseException` and `NullReferenceException`. Each of these appears above as a run-time
finding: list division; index write, `round`, `'a' * -1`, `substring` wrap and `date` overflow;
`number`/`date`; null dictionary key; invalid regex; write through null. Every exception type
the C# probes saw **at run time** is in `KnownUnlisted`, so `G17_errorWhitelist` is not
contradicted. The extra compile-time types (`NullReferenceException` from a reserved-word name,
and `ArgumentException` from `x.GetType()` and from void methods) are compile-time. That is
the phase `G17_errorWhitelist` leaves to `typecheck`, but the model does not produce those
exact errors (rows marked NEW).

## Lean vs C# disagreements

None open.

### Resolved (Task 7b)

- **Missing value of a non-nullable .NET value type** (G15/G16 rows). C# reads `default(T)` as
  a present value. The model now tracks .NET nullability where it changes a value:
  `Schema.valueType` (properties) and the `vt` flag of `Ty.dict` (dictionary values). A read with
  no underlying value is `Ty.nullRead` (Types.lean): the present default (`Ty.dflt`: 0, false,
  `DateTime.MinValue`, confirmed by a C# spike) for a value type, the missing value otherwise.
  An out-of-range list index stays missing, also for `List<decimal>`. Restated theorems:
  `G16_memberOfNull` (with its typed value), `G16_memberOfNull_hasValue`, `G15_dictRead` (with
  its typed value), `G15_dictRead_value`
  (Theorems/Core.lean). `G16_model_nullParentValueMember_missing` is replaced by
  `G16_corpus_nullParentValueMember_present`, and `G15_corpus_valueDictMissingKey_present` is
  added (Counterexamples.lean). Corpus: `null_object_value_member`, `value_dict_missing_key`,
  `value_dict_key`. `G10_typeSound` and `G17_errorWhitelist` keep their statements.
- **Function resolution on the model type** (G1 row). `Host.fn` is documented as every callable
  name: the model type's public methods (including inherited `System.Object` members and
  property getters) as well as the external functions. `GetType()` opens reflection property
  chains; those objects are host results, so `G1_capability` covers them under H1.
