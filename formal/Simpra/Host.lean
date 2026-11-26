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

/-- The heap. `objs` is the single authoritative object-property store, used for both reads
and writes (`none` = undeclared property). `next` is the allocation frontier: every `Ref ≥ next`
is unused, so `next` is a fresh reference for a newly created list (Task 3). -/
structure Heap where
  lists : Ref → List Value
  objs : ObjId → String → Option Value
  next : Ref

/-- Host callbacks are pure total functions. Object properties live in `Heap.objs`, which is
authoritative for reads and writes. A host callback that mutates the model would fall under
the trusted assumption H1. -/
structure Host where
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
the property table (root object 0, defined only here). Later tasks extend this. -/
def Heap.sample : Heap where
  lists := fun r => if r = 0 then [.num (some 1), .num (some 2), .num (some 3)] else []
  objs := fun o p =>
    if o = 0 && p = "Amount" then some (.num (some 50))
    else if o = 0 && p = "Values" then some (.list (some 0))
    else none
  next := 1

/-- Sample host (properties `Amount := num 50`, `Values := list 0` are in `Heap.sample`).
Regex never matches; every function call throws. -/
def Host.sample : Host where
  fn := fun f _ => .error (.hostThrew f)
  regex := fun _ _ _ => .ok false
  culture := ⟨"invariant"⟩

end Simpra
