import Simpra.Value
import Simpra.Error
/-!
The host environment: total, effect-free functions standing in for C# callbacks, plus the
heap holding list contents and object properties, and the effect trace.
Theorems quantify over all `Host`s.
-/
namespace Simpra

/-- Culture parameter (opaque to the model; theorems quantify over it). -/
structure Culture where
  name : String
  deriving DecidableEq, BEq, Repr

inductive Mutability where
  | immutable
  | defaultImmutable
  | defaultMutable
  deriving DecidableEq, BEq, Repr

structure Opts where
  caseSensitive : Bool
  mutability : Mutability
  deriving DecidableEq, BEq, Repr

structure Heap where
  lists : Ref → List Value
  objs : ObjId → String → Value

structure Host where
  /-- Only declared public properties are `some`. -/
  prop : ObjId → String → Option Value
  fn : String → List Value → Except Err Value
  /-- `regex input pattern ignoreCase`; a timeout is `.error .regexTimeout`. -/
  regex : String → String → Bool → Except Err Bool
  culture : Culture

inductive Effect where
  | readProp (o : ObjId) (p : String)
  | writeProp (o : ObjId) (p : String)
  | writeList (r : Ref)
  | hostCall (f : String)
  | regexCall
  deriving DecidableEq, BEq, Repr

abbrev Trace := List Effect

/-- Sample heap: list 0 = [1, 2, 3]; every other list is empty; object properties mirror
`Host.sample.prop` (root object 0). Later tasks extend this. -/
def Heap.sample : Heap where
  lists := fun r => if r = 0 then [.num (some 1), .num (some 2), .num (some 3)] else []
  objs := fun o p =>
    if o = 0 && p = "Amount" then .num (some 50)
    else if o = 0 && p = "Values" then .list (some 0)
    else .obj none

/-- Sample host: root object 0 with `Amount := num 50`, `Values := list 0`.
Regex never matches; every function call throws. -/
def Host.sample : Host where
  prop := fun o p =>
    if o = 0 && p = "Amount" then some (.num (some 50))
    else if o = 0 && p = "Values" then some (.list (some 0))
    else none
  fn := fun f _ => .error (.hostThrew f)
  regex := fun _ _ _ => .ok false
  culture := ⟨"invariant"⟩

end Simpra
