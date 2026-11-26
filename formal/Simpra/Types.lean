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

.NET nullability: a property or dictionary value whose .NET type is a non-nullable value type
(`decimal`, `int`, `short`, `bool`, `DateTime`, …) is a *value-type* member. Reading it through
a null parent object, or reading a missing key (or a null dictionary) of a value-typed
dictionary, gives the present `default(T)` (`Ty.dflt`: 0, false, `DateTime.MinValue`), not the
missing value (`Schema.valueType`, the `vt` flag of `Ty.dict`). Confirmed by C# (Task 7b spike:
`Child.Dec`/`Child.Int`/`Child.Flag`/`Child.When` with `Child` null give 0 / 0 / false /
01/01/0001 with `has value` true; `decimal?`/`bool?`/`DateTime?`/`string` members give missing;
`Dictionary<string, decimal|int|bool|DateTime>` missing key or null dictionary gives the present
default, also through a local alias `let x = DN`; `Dictionary<string, decimal?|string>` gives
missing; an out-of-range index of `List<decimal>` stays missing).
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
  /-- `SimpraInteropObject<Dictionary<string, V>>`; `v` is the Simpra type `V` reads as, and
  `vt` says whether `V` is a non-nullable .NET value type (a missing key then reads as the
  present `default(V)`, `Ty.nullRead`). -/
  | dict (v : Ty) (vt : Bool)
  deriving DecidableEq, Repr, Inhabited

/-- The compile-time model type (`TModel`): the root class and every class's properties. A
property's type is the Simpra type it reads as. `valueType c p` says that property `p` of class
`c` has a non-nullable .NET value type (`decimal`, `int`, `bool`, `DateTime`, …); `decimal?`,
`string`, lists and classes are not value types. It only matters for a read through a null
parent (`Ty.nullRead`). The default (every property nullable) is the reading before Task 7b. -/
structure Schema where
  root : String
  props : String → String → Option Ty
  valueType : String → String → Bool := fun _ _ => false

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
  | .obj _ | .dict _ _ => .obj none

/-- `default(T)` of a non-nullable .NET value type that reads as `t`, converted to its Simpra
type: a *present* value (C# spike, Task 7b: `decimal`/`int` → 0, `bool` → false, `DateTime` →
`DateTime.MinValue`, ticks 0). Every other type has no value-type form, and its default is the
missing value. -/
def dflt : Ty → Value
  | .num => .num (some 0)
  | .bool | .rbool => .bool (some false)
  | .date => .date (some 0)
  | t => t.missing

/-- What a read with no underlying value gives: a member read through a null parent object
(`Condition(notNull, prop, default(P))`, SimpraParserVisitor.cs:227-253), or a missing key /
null dictionary (`HandleDictionaryIndexAccess`, cs:579-601). `vt` is .NET nullability: a
non-nullable value type gives its present default, anything else the missing value. -/
def nullRead (vt : Bool) (t : Ty) : Value := if vt then t.dflt else t.missing

/-- Value typing. `kind o` is the static type (`obj c` or `dict v vt`) of heap object `o`. Each
missing value has its own type, so `.obj none` (a null object) inhabits only `obj`/`dict`.
Under `run` the evaluator produces typed missing values only (`State.schema`/`tys`). -/
def admits (kind : ObjId → Option Ty) (lists : Ref → List Value) : Ty → Value → Prop
  | .obj _, .obj none | .dict _ _, .obj none => True
  | .num, .num _ => True
  | .str, .str _ => True
  | .bool, .bool _ => True
  | .rbool, .bool _ => True
  | .date, .date _ => True
  | .list _, .list none => True
  | .list t, .list (some r) => ∀ x, x ∈ lists r → admits kind lists t x
  | .obj c, .obj (some o) => kind o = some (.obj c)
  | .dict t vt, .obj (some o) => kind o = some (.dict t vt)
  | _, _ => False

end Ty

end Simpra
