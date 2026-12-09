# Proving Simpra safe: formal verification with Lean 4

This page explains why Simpra has a formal model, what we got from it, how the work was done and
how Claude Code helped. For reference material, see:

- [`formal/GUARANTEES.md`](../formal/GUARANTEES.md): every guarantee, finding and assumption, with
  its Lean theorem and C# tests;
- [`formal/README.md`](../formal/README.md): how to build and check the proofs;
- [`CHANGELOG.md`](../CHANGELOG.md): the breaking changes and how to check existing scripts before
  upgrading.

## Why we needed it

Simpra is a small expression language for business rules. A host application passes in a script, a
model object and, optionally, an object with host functions. Simpra compiles the script to a .NET
expression tree and runs it. The scripts are written by analysts and operations staff, not by the
developers who own the host application, and they are often stored and changed long after the host
was deployed.

So **every script is untrusted input**, and one question matters more than any other: *what is the
worst a script can do to the application that runs it?*

We had a good set of unit tests, but a unit test only shows that the inputs someone thought of
behave well. It says nothing about the input nobody thought of, and an attacker, or just a careless
rule, is exactly that input. We wanted statements that hold for **every** script.

## Why Lean 4

[Lean 4](https://lean-lang.org) is a programming language and a proof assistant. You write a
program, state theorems about it, and Lean checks every proof step mechanically. A proof that
compiles is correct. There is no "it looks right to the reviewer".

That suited us for three reasons:

- **The model is a program.** The Simpra evaluator in Lean is ordinary functional code that mirrors
  the C# visitor. It runs, so we can execute the same scripts in Lean and in C# and compare the
  results.
- **No heavy dependencies.** The model does not need Mathlib. A cold `lake build` takes about a
  minute, so it can run in CI.
- **The proofs cannot hide gaps.** There is no `sorry`, `admit`, `axiom` or `native_decide` in
  `formal/Simpra/`, and CI fails if a `sorry` appears.

## How we did it

### 1. Threat model first

Before writing any Lean code we wrote down who we defend against and what we trust:

- **Attacker:** the script author. The script source is untrusted.
- **Trusted:** the host application, its model type, its host functions and the compiler options
  it passes.
- **Compile time counts.** Parsing and compiling hostile source is in scope. A crash during
  compilation is as bad as one during execution.

We also wrote down the four assumptions we do not prove (H1–H4): host code is trusted, .NET
primitives such as `Regex` and `decimal` behave as documented, the ANTLR parser matches the grammar,
and `Execute` and `ExecuteAsync` agree. A guarantee is only as strong as these assumptions, so they
are stated in plain words next to every guarantee that uses them.

### 2. Nineteen guarantees

Then we listed what a script must never be able to do. Some examples:

| | Guarantee |
|---|---|
| G1 | **Capability confinement.** A script reaches only model properties, host functions and built-ins. No files, network, processes or reflection. |
| G2 | **Immutability.** Under `Immutable`, the model is unchanged after the run. |
| G4, G5 | **Termination and linear cost.** Every run ends, in no more steps than the program has nodes. |
| G6 | **Bounded memory.** No string or list a script builds exceeds `MaxValueSize`. |
| G7 | **No stack overflow.** The host process cannot be killed by a deeply nested script. |
| G10 | **Type soundness.** A script that compiles does not go wrong at run time because of types. |
| G17 | **Exception whitelist.** A script fails only with `SimpraException`, `OverflowException`, `DivideByZeroException`, or an exception thrown by host code. |

The full list of 19, each with its status and evidence, is in
[`GUARANTEES.md`](../formal/GUARANTEES.md#summary).

### 3. A model, and proofs about it

The Lean model (`formal/Simpra/`) has a syntax tree, run-time values, exact rationals standing in
for `decimal`, a type checker that mirrors the C# compile-time checks, and an evaluator. The host
is a parameter: the model heap, host functions and regex are opaque, and the evaluator records every
effect in a trace. Capability and immutability theorems are statements about that trace.

In total that is about 9,100 lines of Lean with more than 300 theorems and lemmas, organized by
area: core guarantees, type soundness, capability, and resources.

### 4. When a proof fails, look for a bug

This turned out to be the most valuable part. When a proof did not go through, we did not weaken
the theorem until it passed. We built a counterexample, usually as a proved theorem in
`Counterexamples.lean`, and then checked whether the real C# library behaved the same way.

Each confirmed case became a **finding** with a C# test, `Finding_F<n>_…`. The test asserts the
*safe* behaviour, so it fails while the bug exists. When the bug is fixed, the test passes and is
renamed `Guarantee_…`. Every test runs through both `Execute` and `ExecuteAsync`.

### 5. Keeping the model honest

A proof about a model is only worth something if the model matches the code. Three things keep them
aligned:

1. **A conformance corpus.** 61 scripts in `formal/corpus/` with expected results in
   `expected.json`. Lean checks at build time that the model produces exactly that file. The C#
   test `ConformanceTests.Corpus_MatchesExpected` runs the same scripts through `Execute` and
   `ExecuteAsync`. All three must agree. The corpus caught a case where the sync and async paths
   disagreed (F14).
2. **A rule for every behaviour change.** Change the C#, mirror it in Lean, repair any theorem that
   breaks, and update the corpus, `GUARANTEES.md`, the README and the changelog.
3. **CI on both sides.** `.github/workflows/lean.yml` builds the proofs, fails on `sorry` and checks
   the corpus. `.github/workflows/dotnet.yml` runs the C# safety tests.

## What it gave us

### 28 findings

The formal work found 28 behaviours of the real library that broke a guarantee. 25 are fixed, two
are intended behaviour (F11, F12), and one is accepted (F28). The full table, with scenarios, tests
and Lean references, is in [`GUARANTEES.md`](../formal/GUARANTEES.md#findings). The most
important ones, grouped by severity:

**The host process could be taken down.**

- **F1:** a deeply nested script, for example `((((1))))` a few thousand levels deep, crashed the
  host with a stack overflow in the parser. A stack overflow cannot be caught in .NET; the process
  dies. Now `MaxNestingDepth` (default 128) and stack checks in the parser and visitor turn it into a
  `SimpraException`.
- **F2, F3:** `a = a + a` in a few statements, or `'x' * 2000000000`, allocated until
  `OutOfMemoryException`. Now `MaxValueSize` (default 1 048 576) is checked *before* the memory is
  allocated.
- **F4:** a regex such as `'aaaa…a!' matches '^(a+)+$'` doubled its run time with every extra
  character. Now every `matches` and `like` has a `RegexTimeout` (default 1 s).
- **F5:** in a nested chained comparison, a host function was called 2ⁿ times. Now it is called
  once.

**A script could reach things it should not.**

- **F7, F13:** function calls were resolved on the model type first, so `GetType()`, `ToString()`,
  `GetHashCode()` and property getters were callable. `GetType().Assembly.Location` returned the
  host assembly's file path.
- **F8:** a model property of type `System.Type` exposed the whole reflection graph.
- **F6:** `$mutable on` inside an `if false` block still enabled writes to the model, because the
  directive took effect at compile time.

**Results were silently wrong.**

- **F26:** syntax errors were printed to the console and silently "repaired", so `return 1 += 2`
  returned 1.
- **F27:** `Amount < 10 or > 40` was evaluated as **and**: it was false for every amount. This one
  was found while fixing F5, and an existing unit test had pinned the wrong behaviour.
- **F10:** writes such as `Values[1] = 9` to a list in the model went to a copy and were lost
  without an error.

**Raw .NET exceptions escaped.** `FormatException`, `ArgumentOutOfRangeException`,
`NullReferenceException`, `InvalidOperationException`, `ArgumentException` and `RegexParseException`
could all reach the host (F15–F25). A host could catch them, but could not tell a script error from
a bug in Simpra. Now there are four exception types a script can raise, and the list is a theorem
(G17) and a test.

### A document that answers the question

[`GUARANTEES.md`](../formal/GUARANTEES.md) answers "what is the worst a script can do?" in plain
English. Each guarantee states its conditions, the attack it rules out, and the evidence: a Lean
theorem, C# tests, or both. You do not need to read Lean to use it.

It is just as clear about what is **not** proven: the proofs are about a model, not the C# code;
the parser, regex cost and culture are not modelled; some guarantees are proven only under stated
hypotheses. A guarantee you can rely on needs its limits written down.

### Better defaults for everyone

New options on `SimpraCompilerOptions` (`MaxNestingDepth`, `MaxValueSize`, `RegexTimeout`) come
with safe defaults, so every host gets the protection on upgrade without changing code.

## Decisions a proof cannot make

A proof can show that a behaviour exists. It cannot tell you whether you *want* it. Several
findings needed a decision from the maintainers, and some decisions went against the first fix:

- **Model methods stay callable.** The first idea for F7 was to resolve functions only on the host
  functions object. We chose to keep public model methods callable, since they are host code that
  the host author wrote on purpose, and to block only `System.Object` members, property accessors and
  reflection types.
- **`number('abc')` throws (F19).** The first fix made an unparsable number a missing value. We
  reverted it: a missing number compares as 0, so `when number('abc') < 1000 then 'approve'` would
  approve invalid input. It is now a `SimpraException` that names the text.
- **Value-type defaults are intended (F11, F12).** A missing `decimal` member reads as `0`, `bool`
  as `false` and `DateTime` as `DateTime.MinValue`. We changed the Lean model to match the library,
  not the other way round.
- **Very deep nested `if`s parse slowly (F28).** Two-stage parsing made the common case linear, but
  hundreds of nested `if` blocks with compound conditions still parse in about cubic time. No real
  rule nests that deep, so we kept the grammar and documented it.

## How Claude helped

The work was done in five days (26–30 November 2026, 45 commits) by one developer working with
[Claude Code](https://claude.com/claude-code). Without an AI pair, we would not have started a
project of this size.

Claude did most of the writing:

- **Built the Lean model** by reading the C# visitor, the built-in functions and the type checks,
  and mirroring them.
- **Wrote the proofs.** Lean is unforgiving: a proof either checks or it doesn't, which makes it a
  good fit for an AI that can iterate quickly against a strict checker.
- **Turned failed proofs into evidence.** For each counterexample it wrote a C# `Finding_` test
  that reproduced the behaviour in the real library, on both the sync and async paths, before any
  fix.
- **Fixed the bugs** in C#, mirrored each fix in Lean, repaired the theorems that broke and kept the
  corpus in sync.
- **Wrote the documentation**: `GUARANTEES.md`, the README section, the changelog with its breaking
  changes, and the notes for AI agents in `CLAUDE.md`.

The developer stayed in charge of the decisions: the threat model, which behaviour is intended,
what to accept, and where the language's limits are (see the section above). The checker kept
everyone honest: Lean rejects a wrong proof no matter who wrote it, and a `Finding_` test fails
until the bug is really gone.

The lesson we took from it: formal verification used to be too expensive for a small library like
this. With an AI doing the long, mechanical part of the work and a machine checking every step, it
now fits in a week, and it found real bugs that ordinary testing had not.

## Try it yourself

```sh
cd formal
lake build                                        # checks every proof
lake env lean Simpra/ConformanceCheck.lean        # checks the model against the corpus

cd ..
dotnet test --filter "FullyQualifiedName~Safety"  # C# safety tests and the corpus
```
