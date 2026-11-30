# Handoff: formal safety findings and fixes (branch `feature/formal-safety`)

State on 2026-11-30. **Nothing is committed**: all work below is in the working tree on top of
`f658ad0`. Read this file, then `formal/GUARANTEES.md` (the catalogue: guarantees G1–G19, findings
F1–F28 with status, tests and Lean references).

## How to verify

```bash
# C#, excluding open findings (must be all green: 869 on net10.0 and net11.0)
dotnet test tests/AltaSoft.Simpra.tests --filter "Category!=SafetyOpenFinding"
# open findings (red by design until fixed; none left since F26)
dotnet test tests/AltaSoft.Simpra.tests --filter "Category=SafetyOpenFinding"
# Lean model and proofs (no `sorry`), then the conformance check
cd formal && lake build && lake env lean Simpra/ConformanceCheck.lean
```

`formal/corpus/expected.json` is generated from the model: `lake env lean <file>` with
`import Simpra.Conformance` and `#eval IO.print Simpra.Conformance.expectedJson`; keep the file's
line endings. The test suite takes ~25 s (child-process crash tests in `ResourceTests`).

## Workflow agreed with the user

- Each finding has a C# test asserting the **safe** behaviour; it is red (`Finding_F<n>_*`,
  trait `SafetyOpenFinding`) until fixed, then renamed `Guarantee_*` with trait `SafetyGuarantee`.
- A fix in C# is mirrored in the Lean model (`formal/Simpra`), proofs repaired, old counterexample
  theorems restated (e.g. `G5_cex_chained` → `G5_chained_linear`), corpus regenerated.
- `GUARANTEES.md` rows say "Was: … **Fixed** (date): …".
- Follow `.editorconfig` (CRLF for `.cs`), no primary constructors (user's global rule).
- CI (`.github/workflows/dotnet.yml`) runs `dotnet test` unfiltered, so it is red while open
  findings exist; none are left (all green since F26 was fixed).

## Fixed in this session (all with tests, Lean, docs)

F1 deep nesting (MaxNestingDepth 128 + stack guards in parser, visitor, 6 async rewriters) ·
F2/F3 memory (MaxValueSize 1 048 576, checked before allocation) · F4 regex timeout (RegexTimeout
1 s, also `like`) · F5 chained comparison evaluated operand twice · F6 `$mutable on` only at top
level · F7/F8/F13 `System.Object` members, property accessors and reflection-typed members never
reachable (model methods otherwise **always** callable; an `AllowModelMethods` option was added
then removed at the user's request) · F9 nested run restored case sensitivity · F10 in-place writes
to model lists rejected at compile time · F14 async empty block · F15–F25 raw exceptions →
SimpraException / missing value / overflow · F27 chained `or` now means OR.

New public API: `SimpraCompilerOptions.MaxNestingDepth`, `RegexTimeout`, `MaxValueSize`
(+ `Default*` constants); four new `SimpraException` constructors. New files:
`src/AltaSoft.Simpra/NestingDepth.cs`, `ValueSizeLimit.cs`, `ANTLR/SimpraParser.StackGuard.cs`,
`tests/.../Safety/ChainedComparisonTests.cs`.

## Open

1. ~~F26~~ **fixed** (2026-11-30): `SyntaxErrors.cs` (`SyntaxErrorListener`, `SimpraErrorStrategy`)
   makes every syntax error a `SimpraException` with line/column, nothing on the console. Only a
   missing `end` of a `when` is still added silently (grammar unchanged: an optional `end` would
   make scripts ambiguous). Inside an `if` block that repair is impossible and the script is now
   rejected (before, it parsed as empty and returned null).
   **New, not yet raised as a finding:** the lexer sends unknown characters to the hidden channel
   (`ERROR: . -> channel(HIDDEN)`), so `return 1;` and `return 1 @` return 1 (verified). Rejecting
   them could break scripts that end lines with `;`; ask the user. Noted in GUARANTEES.md (G9).
2. ~~F28~~ **accepted** (user, 2026-11-30): nested `if` with conditions like `a > 1 and b` still
   parses in cubic time (120 levels 2.4 s), but no real rule nests that deep. Grammar kept; the red
   test became `Guarantee_F28_NestedIfWithCompoundConditions_RealisticDepth_ParsesFast` (30 levels).
3. ~~F19 follow-up~~ **reversed** (user, 2026-11-30): `number('abc')`/`date('x')` now throw a run-time
   `SimpraException` naming the text (a missing value compared as 0 and approved invalid input).
   C#, Lean (`callFn`, `G18_number`, `G18_date`, Lean tests) and docs updated.

## Gotchas

- The generated parser is in the **global namespace** (`SimpraParser`); the partial in
  `SimpraParser.StackGuard.cs` must be too.
- The visitor must not have try/catch per frame (it shortens the longest chain that fits on the
  stack); compile-time wrapping is done once in `Simpra.Parse` using `visitor.CurrentContext`.
- `StmtSound.lean` keeps a copy of `execCompound` (`compoundCore`) that must equal it by `rfl`.
- F6 and F10 checks are in Lean's `typecheck` (pre/post-checks), not `tcStmt`, to avoid
  reworking many proofs; `typecheck_block_ok` (Basic.lean) skips them.
- Shell heredocs with quotes break in this environment; write Python scripts to the scratchpad.
