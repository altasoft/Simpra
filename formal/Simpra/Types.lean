import Simpra.Value
/-!
Static types of the expression tree the C# visitor builds (`Visitor/SimpraParserVisitor*.cs`).

Every script expression has one of the Simpra struct types (`SimpraNumber`, `SimpraString`,
`SimpraBool`, `SimpraDate`, `SimpraList<T,_>`, `SimpraInteropObject<T>`) or a raw .NET
`bool`, which `is`, `is not`, comparisons, chained comparisons, `and`, `or` and `has value`
produce (`op_Equality`/`CompareTo`/`AndAlso`/`HasValue` return `bool`). Raw `bool` and
`SimpraBool` are different types for operator lookup and for `Expression.Condition`, so they
are different `Ty`s, although both evaluate to `Value.bool`.

A model object property's .NET type is mapped to the Simpra type it is read as
(`GetCorrespondingSimpraType`, tools.cs:29-70). Model classes are named; the `Schema` gives
each class's properties. Dictionaries are modelled with `string` keys only.
-/
namespace Simpra

inductive Ty where
  | num
  | str
  /-- `SimpraBool` -/
  | bool
  /-- raw .NET `System.Boolean` -/
  | rbool
  | date
  | list (t : Ty)
  /-- `SimpraInteropObject<C>` for the model class named `cls`. -/
  | obj (cls : String)
  /-- `SimpraInteropObject<Dictionary<string, V>>`; `v` is the Simpra type `V` reads as. -/
  | dict (v : Ty)
  deriving DecidableEq, Repr, Inhabited

/-- The compile-time model type (`TModel`): the root class and every class's properties. A
property's type is the Simpra type it reads as. -/
structure Schema where
  root : String
  props : String → String → Option Ty

/-- The type of a statement/block expression. `Expression.Block` has the type of its last
expression; `Expression.Condition` requires both branches to have the same type.
`raw t` is the raw .NET type of a model property that reads as `t` (assignment to a
property has the property's .NET type, e.g. `decimal`, not `SimpraNumber`). -/
inductive BTy where
  | void
  | val (t : Ty)
  | raw (t : Ty)
  deriving DecidableEq, Repr

namespace Ty

/-- Raw .NET type of a property that reads as `t`; a `bool` property is raw `bool`.
UNVERIFIED: distinct .NET types mapping to the same Simpra type (`int`/`decimal`,
`decimal?`, `List<T>`/`T[]`) are identified. -/
def rawProp : Ty → BTy
  | .bool => .val .rbool
  | t => .raw t

/-- `ConvertToSimpraType` of an array element: raw `bool` becomes `SimpraBool`. -/
def simpra : Ty → Ty
  | .rbool => .bool
  | t => t

def isScalar : Ty → Bool
  | .num | .str | .bool | .date => true
  | _ => false

/-- A list whose elements are lists. Controller run: `[[1],[2]] + [[3]]` and
`length([[1],[2]] + [[3]])` → SimpraException; the model rejects lists of lists. -/
def isNestedList : Ty → Bool
  | .list (.list _) => true
  | _ => false

/-- `default(T)` of a declared variable (SimpraParserVisitor.cs:63-65): a Simpra struct's
default has `HasValue = false`; raw `bool` defaults to `false`. A `default(SimpraList)` has a
null `Value` (UNVERIFIED: modelled as a missing list). -/
def missing : Ty → Value
  | .num => .num none
  | .str => .str none
  | .bool => .bool none
  | .rbool => .bool (some false)
  | .date => .date none
  | .list _ => .list none
  | .obj _ | .dict _ => .obj none

/-- Value typing. `kind o` is the static type (`obj c` or `dict v`) of heap object `o`. Each
missing value has its own type, so `.obj none` (a null object) inhabits only `obj`/`dict`.
Under `run` the evaluator produces typed missing values only (`State.schema`/`tys`). -/
def admits (kind : ObjId → Option Ty) (lists : Ref → List Value) : Ty → Value → Prop
  | .obj _, .obj none | .dict _, .obj none => True
  | .num, .num _ => True
  | .str, .str _ => True
  | .bool, .bool _ => True
  | .rbool, .bool _ => True
  | .date, .date _ => True
  | .list _, .list none => True
  | .list t, .list (some r) => ∀ x, x ∈ lists r → admits kind lists t x
  | .obj c, .obj (some o) => kind o = some (.obj c)
  | .dict t, .obj (some o) => kind o = some (.dict t)
  | _, _ => False

end Ty

end Simpra
