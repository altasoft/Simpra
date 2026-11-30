/-!
The error whitelist (G17). Any runtime failure of a Simpra evaluation is one of these.
A C# exception type that maps to none of them is a finding, not a new constructor
(adding one requires a spec note in GUARANTEES.md).

There are two phases:
* **Compile time.** The C# visitor builds the expression tree, and a rejected program never
  runs. Its errors are `compile` (a `SimpraException`) and `reject` (an `Expression` factory
  exception such as InvalidOperationException or ArgumentException).
* **Run time.** Every other constructor. `unlisted` is a run-time C# exception outside the
  whitelist.
-/
namespace Simpra

inductive Err where
  | overflow
  | divByZero
  | badConversion (fn : String)
  | hostThrew (name : String)
  | regexTimeout
  /-- Compile-time `SimpraException` (identifier/function/method not found, mutability, …). -/
  | compile (msg : String)
  /-- Compile-time rejection by an `Expression` factory (not a SimpraException), e.g.
  `InvalidOperationException`/`ArgumentException`; the program never runs. -/
  | reject (exn : String)
  /-- A **run-time** C# exception type outside the whitelist; any reachable occurrence is a
  G17 finding. -/
  | unlisted (exn : String)
  /-- A **run-time** `SimpraException` raised by a built-in operator or function (an invalid
  `round` precision, a list index write outside the list, a write through a missing object,
  list division, an invalid regex pattern). Whitelisted (G17). Before the F15–F21 fixes these were
  raw .NET exceptions (`unlisted`). -/
  | script (msg : String)
  deriving DecidableEq, BEq, Repr

end Simpra
