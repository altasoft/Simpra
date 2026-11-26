/-!
The error whitelist (G17). Any runtime failure of a Simpra evaluation is one of these.
A C# exception type that maps to none of them is a finding, not a new constructor
(adding one requires a spec note in GUARANTEES.md).
-/
namespace Simpra

inductive Err where
  | overflow
  | divByZero
  | badConversion (fn : String)
  | hostThrew (name : String)
  | regexTimeout
  | compile (msg : String)
  /-- A C# exception type outside the whitelist; any reachable occurrence is a G17 finding. -/
  | unlisted (exn : String)
  deriving DecidableEq, BEq, Repr

end Simpra
