import Simpra.Decimal
/-!
Runtime values. A `none` payload is Simpra's "no value" (null) of that type.
Lists live in a heap and are referenced by `Ref`; objects by `ObjId`.
-/
namespace Simpra

abbrev Ref := Nat
abbrev ObjId := Nat

inductive Value where
  | num (v : Option Dec)
  | str (v : Option String)
  | bool (v : Option Bool)
  | date (v : Option Int)
  | list (v : Option Ref)
  | obj (v : Option ObjId)
  deriving DecidableEq, BEq, Repr

end Simpra
