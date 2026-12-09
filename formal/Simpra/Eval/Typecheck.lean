import Simpra.Eval.Prims
import Simpra.Syntax
import Simpra.Types
/-!
The compile-time pass with static types. The C# visitor builds the whole expression tree
before anything runs. It rejects a program on the first failure in visit order, even when that
failure is in code that would never run. Three kinds of failure come out of it:
* `SimpraException` (`.compile`): an identifier or function is not found, an operator or
  method is not found (`CallBuiltin*Method`, tools.cs:122-140), a mutability violation, or a
  `$mutable on` that is not allowed.
* `InvalidOperationException` (`.reject`): an `Expression` factory rejects the operand types
  (`Convert`, `Negate`, `Not`, `GreaterThan`, `NewArrayInit`, …). An empty `[]` and indexing
  into a non-indexable type also give this.
* `ArgumentException` (`.reject`): the two branches of an `Expression.Condition` have
  different types; `Expression.Property` names a missing property; `Expression.Assign` targets
  something that is not writeable.

`typecheck` is one pass in C# visit order. It also does every reject of `check`
(Eval/Static.lean): scoping, duplicate `let`, mutability and directives. A program that has a
scoping error and a type error therefore fails with whichever error C# hits first. It returns
the declared variables and their types (C# declares them all up front, cs:63-65).

Not modelled: the conversion of `return e` and of a single-expression program to `TResult`
(cs:55, 476). `TResult` is treated as `object`, so every result type is accepted. Domain
primitives, enums and the external-functions object's properties are not modelled either.
.NET nullability is modelled only where it changes a value: a read through a null parent or of
a missing dictionary key (`Schema.valueType`, `Ty.dict`'s flag, `Ty.nullRead`); `int?` and
`int` are otherwise the same `num`.

Citations: "cs" = Visitor/SimpraParserVisitor.cs; tools.cs / binary.cs / assign.cs = its
partial files; paths are relative to `src/AltaSoft.Simpra/`.
-/
namespace Simpra

def ioe {α} : Except Err α := .error (.reject "InvalidOperationException")
def argEx {α} : Except Err α := .error (.reject "ArgumentException")
def notFound {α} (what : String) : Except Err α := .error (.compile s!"Method/operator not found: {what}")

/-! ### Operator and method tables

Lookups use `Type.GetMethod(name, flags, argTypes)` on the left operand's type. The default
binder matches the Simpra struct types exactly, because user-defined conversions are not
considered. Raw `bool` (`System.Boolean`) has no `op_*`, `In`, `Min`/`Max`,
`AddAndAssign` or `Like`. -/

/-- `op_Equality` (binary.cs:10-13): SimpraNumber.cs:92, SimpraString.cs:48,
SimpraBool.cs:182/188 (`SimpraBool == bool`), SimpraDate.cs:63, SimpraList.cs:47. -/
def eqSig : Ty → Ty → Bool
  | .num, .num | .str, .str | .bool, .bool | .bool, .rbool | .date, .date => true
  | .list a, .list b => decide (a = b)
  | _, _ => false

/-- `T.In(T, SimpraList<T>)` (binary.cs:62-65; SimpraNumber.cs:101 etc.). Returns SimpraBool. -/
def inSig : Ty → Ty → Bool
  | .num, .list .num | .str, .list .str | .bool, .list .bool | .date, .list .date => true
  | _, _ => false

/-- `SimpraList.Any/All(L, L)` (binary.cs:66-73, SimpraList.cs:60,66). Returns SimpraBool. -/
def anyAllSig : Ty → Ty → Bool
  | .list a, .list b => decide (a = b)
  | _, _ => false

/-- Instance `Min`/`Max(T)` (binary.cs:84-92). -/
def minMaxSig : Ty → Ty → Bool
  | .num, .num | .str, .str | .bool, .bool | .date, .date => true
  | _, _ => false

/-- `op_Addition`, `op_Subtraction`, `op_Multiply`, `op_Division` on the left type
(binary.cs:15-33). Types/SimpraNumber.cs:85-90, SimpraString.cs:36-46, SimpraBool.cs:167-180,
SimpraDate.cs:59-61, SimpraList.cs:38-45. -/
def arithSig : BinOp → Ty → Ty → Option Ty
  | _, .list (.list _), _ | _, _, .list (.list _) => none
  | .add, l, r =>
    match l, r with
    | .num, .num => some .num
    | .str, .str | .str, .bool | .str, .num => some .str
    | .bool, .bool => some .bool
    | .date, .date => some .date
    -- `L + L` and `L + T` (SimpraList.cs:38, 45)
    | .list a, r => if r = .list a || r = a then some (.list a) else none
    -- `T + SimpraList<T>` for the four scalar types (SimpraNumber.cs:90 etc.)
    | l, .list b => if l = b && l.isScalar then some (.list b) else none
    | _, _ => none
  | .sub, l, r =>
    match l, r with
    | .num, .num => some .num
    | .bool, .bool => some .bool
    | .date, .date => some .date
    | .list a, .list b => if a = b then some (.list a) else none
    | _, _ => none
  | .mul, l, r =>
    match l, r with
    | .num, .num => some .num
    | .str, .num => some .str
    | .bool, .bool => some .bool
    | .list a, .list b => if a = b then some (.list a) else none
    | _, _ => none
  | .div, l, r =>
    match l, r with
    | .num, .num => some .num
    | .str, .str => some (.list .str)
    | .bool, .bool => some .bool
    -- exists, and throws InvalidOperationException when run (SimpraList.cs:43)
    | .list a, .list b => if a = b then some (.list a) else none
    | _, _ => none
  | _, _, _ => none

/-- `CompareTo` instance method (binary.cs:47-52): SimpraNumber.cs:128, SimpraBool.cs:158,
SimpraDate.cs:102, and `Boolean.CompareTo(Boolean)`. A raw `bool` left operand with any other
right operand binds `Boolean.CompareTo(Object)`, and `Expression.Call` rejects the unboxed
argument: ArgumentException at compile time (controller run: `(1 is 1) < 5`; see `cmpTy`). -/
def cmpSig : Ty → Ty → Bool
  | .num, .num | .date, .date | .bool, .bool | .rbool, .rbool => true
  | _, _ => false

/-- `Expression.GreaterThan` etc. (binary.cs:35-45): only `SimpraNumber` and `SimpraDate`
define the relational operators (SimpraNumber.cs:95-98, SimpraDate.cs:66-69); `System.Boolean`
is not numeric. -/
def cmpTy (l r : Ty) : Except Err Ty :=
  if cmpSig l r then .ok .rbool
  else if l = .rbool then argEx
  else notFound "CompareTo"

def chainSig : Ty → Ty → Bool
  | .num, .num | .date, .date => true
  | _, _ => false

/-- `ConvertToBool` (tools.cs:411-422): raw `bool` as is; `Expression.Convert` to `bool`
finds `implicit operator bool` on SimpraBool (SimpraBool.cs:160) and SimpraNumber
(SimpraNumber.cs:41); anything else is an InvalidOperationException. -/
def toBoolOk : Ty → Bool
  | .rbool | .bool | .num => true
  | _ => false

/-- `ConvertToType(right, left.Type)` (tools.cs:424-478) when the target is a Simpra-typed
local variable or list element, or a raw-`bool` variable: identity, or `bool ↔ SimpraBool`
(SimpraBool.cs:160, 163). There is no number/bool conversion. Controller run:
`let x = 1; x = true` → InvalidOperationException. UNVERIFIED: the raw `bool ↔ SimpraNumber`
direction (`implicit operator SimpraNumber(bool)`, SimpraNumber.cs:67, and `implicit operator
bool`, :41) is also rejected, following that ruling; `bool ↔ SimpraBool` is by reading. A list
of a different element type is rejected. -/
def convVar (src dst : Ty) : Bool :=
  src = dst ||
  match src, dst with
  | .rbool, .bool | .bool, .rbool => true
  | _, _ => false

/-- `ConvertToType(right, P)` where `P` is the raw .NET type of a model property that reads
as `dst`. A Simpra type converts to its own .NET type by its implicit operator, a list
element by element (`ConvertAll`), and an interop object through `.Value`. A `bool` property
also accepts a raw `bool` (identity). Controller run: `Amount = true` (decimal) →
InvalidOperationException. UNVERIFIED: `SimpraNumber → bool` property is rejected too.
Lists must have the same element type. -/
def convProp (src dst : Ty) : Bool :=
  src = dst ||
  match src, dst with
  | .rbool, .bool => true
  | _, _ => false

/-- `AddAndAssign`/`SubtractAndAssign` instance methods (binary.cs:94-104):
SimpraNumber.cs:106-107, SimpraString.cs:63 (no `SubtractAndAssign`), SimpraBool.cs:197-198,
SimpraDate.cs:77-78, SimpraList.cs:50-54. -/
def compoundSig (op : AddSub) : Ty → Ty → Bool
  | .num, .num | .bool, .bool | .date, .date => true
  | .str, .str => op == .add
  | .list a, r => !(Ty.list a).isNestedList && (decide (r = a) || decide (r = .list a))
  | _, _ => false

/-- Built-ins: `InternalLanguageFunctions.GetMethod(name, argTypes)` with exact parameter
types (`IsSimpraBuiltinMethod`, tools.cs:16-25; InternalLanguageFunctions.cs:13-37). The
`T[]` overloads of `length` cannot be reached, because no script expression has an array type. -/
def builtinSig : String → List Ty → Option Ty
  | "substring", [.str, .num] | "substring", [.str, .num, .num] => some .str
  | "length", [.str] => some .num
  | "length", [.list .bool] | "length", [.list .date] | "length", [.list .num]
  | "length", [.list .str] => some .num
  | "round", [.num] | "round", [.num, .num] | "abs", [.num] => some .num
  | "sum", [.list .num] => some .num
  | "string", [.num] | "string", [.bool] | "string", [.date] => some .str
  | "number", [.str] | "number", [.bool] => some .num
  | "date", [.str] => some .date
  | _, _ => none

/-- Unary operators (cs:138-151). `Expression.Negate`/`UnaryPlus` find
`op_UnaryNegation`/`op_UnaryPlus` only on SimpraNumber (SimpraNumber.cs:82-83);
`Expression.Not` is defined on raw `bool` and finds `op_LogicalNot` on SimpraBool
(SimpraBool.cs:166). Ground truth: `not 5`, `-'a'` → InvalidOperationException. -/
def unaryTy : UnOp → Ty → Except Err Ty
  | .neg, .num | .pos, .num => .ok .num
  | .not, .rbool => .ok .rbool
  | .not, .bool => .ok .bool
  | _, _ => ioe

/-- Binary operators (cs:82-113) after both operands were visited. -/
def binTy : BinOp → Ty → Ty → Except Err Ty
  | .is, l, r | .isNot, l, r => if eqSig l r then .ok .rbool else notFound "op_Equality"
  | .in_, l, r | .notIn, l, r => if inSig l r then .ok .bool else notFound "In"
  | .anyIn, l, r | .allIn, l, r | .anyNotIn, l, r | .allNotIn, l, r =>
    if anyAllSig l r then .ok .bool else notFound "Any/All"
  | .like, l, r | .matches, l, r =>
    if l = .str && r = .str then .ok .bool else notFound "Like/Matches"
  | .min, l, r | .max, l, r => if minMaxSig l r then .ok l else notFound "Min/Max"
  -- `//` = `round(l / r)` (cs:94): `op_Division`, then `round` needs a SimpraNumber
  | .idiv, l, r =>
    match arithSig .div l r with
    | some .num => .ok .num
    | some _ => notFound "round"
    | none => notFound "op_Division"
  | op, l, r =>
    match arithSig op l r with
    | some t => .ok t
    | none => notFound "arithmetic operator"

/-- `VisitMemberAccess` (cs:200-255): `Expression.Property` on the object's class.
UNVERIFIED: on a Simpra struct (`Amount.Value`, `Name.HasValue`) or a dictionary (`D.Count`)
C# finds the .NET property; the model treats every non-class member as missing. -/
def memberTy (S : Schema) : Ty → String → Except Err Ty
  | .obj c, p =>
    match S.props c p with
    | some t => .ok t
    | none => argEx
  | _, _ => argEx

/-- `VisitIndexAccess` (cs:258-305) after the object and the index were visited. -/
def indexTy : Ty → Ty → Except Err Ty
  -- `CallBuiltinInstanceMethod(_, "Substring")` finds only the static `Substring` (cs:269-273)
  | .str, _ => notFound "SimpraString.Substring (instance)"
  -- `HandleDictionaryIndexAccess` (cs:579-601): key `Expression.Convert(index, string)`
  | .dict v _, ti => if ti = .str then .ok v else ioe
  -- `SimpraList this[SimpraNumber]` (SimpraList.cs:24): the index must be a number.
  -- Controller run: `l[true]` → InvalidOperationException. UNVERIFIED: a raw `bool` index is
  -- rejected too (no number/bool conversion, as in `convVar`).
  | .list e, ti => if ti = .num then .ok e else ioe
  -- no indexer (cs:304). UNVERIFIED: a model class with an indexer is not modelled.
  | _, _ => ioe

/-- `NewSimpraList` of a literal (tools.cs:496-516): `[]` → InvalidOperationException; the
element type is the first element's type, which must be a Simpra type (`GetSimpraTypeNetType`,
UtilsExt.cs:46-59); every element after `ConvertToSimpraType` must have that type
(`Expression.NewArrayInit`). Ground truth: `[1, 'a']` → InvalidOperationException. -/
def listLitTy : List Ty → Except Err Ty
  | [] => ioe
  | t0 :: ts =>
    if t0 = .rbool then ioe
    -- lists of lists (controller run: `[[1],[2]] + [[3]]` → SimpraException). UNVERIFIED: which
    -- node throws; the model rejects the literal.
    else if (match t0 with | .list _ => true | _ => false) then
      .error (.compile "Lists of lists are not supported")
    else if ts.all (fun t => t.simpra = t0) then .ok (.list t0) else ioe

/-- Is `x` a property of the root model (`GetModelProperty`, tools.cs:347)? -/
def Schema.isRoot (S : Schema) (x : String) : Bool := (S.props S.root x).isSome

mutual
/-- Expression types, children visited in C# order. -/
def tcExpr (h : Host) (S : Schema) (vars : List (String × Ty)) : Expr → Except Err Ty
  | .bool _ => .ok .bool
  | .num _ => .ok .num
  | .str _ => .ok .str
  | .list es => do listLitTy (← tcExprs h S vars es)
  | .var x =>
    -- model property first, then local variable (cs:518-548)
    match S.props S.root x with
    | some t => .ok t
    | none =>
      match vars.lookup x with
      | some t => .ok t
      | none => .error (.compile s!"Identifier '{x}' not found. Neither property of a model nor local variable")
  | .call f args => do
    -- arguments first (cs:314-315), then built-in, then host (cs:318-324)
    let ts ← tcExprs h S vars args
    match builtinSig f ts with
    | some t => .ok t
    | none =>
      match h.fnSig f ts with
      | some t => .ok t
      | none => .error (.compile s!"Function '{f}' not found")
  | .member e p => do memberTy S (← tcExpr h S vars e) p
  | .index e i => do
    let t ← tcExpr h S vars e
    let ti ← tcExpr h S vars i
    indexTy t ti
  | .hasValue e => do
    -- `HasValue` property or `!= null`, or the constant `true` for raw `bool` (cs:172-191)
    let _ ← tcExpr h S vars e
    .ok .rbool
  | .unary op e => do unaryTy op (← tcExpr h S vars e)
  | .percent e => do
    -- `Convert(Multiply(e, SimpraNumber 0.01), SimpraNumber)` (cs:148): only a number
    -- survives both steps (`'a'%` multiplies, then fails to convert)
    if (← tcExpr h S vars e) = .num then .ok .num else ioe
  | .binary op l r => do
    let tl ← tcExpr h S vars l
    let tr ← tcExpr h S vars r
    binTy op tl tr
  | .chained e _ a _ _ b => do
    -- visit Left (`a`), Expression (`e`), Right (`b`) (cs:126-135); then `e lo a`, `e ro b`
    let ta ← tcExpr h S vars a
    let te ← tcExpr h S vars e
    let tb ← tcExpr h S vars b
    if chainSig te ta && chainSig te tb then .ok .rbool else ioe
  | .cmp _ l r => do
    let tl ← tcExpr h S vars l
    let tr ← tcExpr h S vars r
    cmpTy tl tr
  | .and l r | .or l r => do
    -- both visited, then `ConvertToBool` left, right (cs:154-169)
    let tl ← tcExpr h S vars l
    let tr ← tcExpr h S vars r
    if toBoolOk tl && toBoolOk tr then .ok .rbool else ioe
  | .when arms els =>
    match arms with
    | [] => tcExpr h S vars els
    | (c0, t0) :: rest => do
      -- cs:334-366: condition, true, false; extra arms last to first; then the outer
      -- `Condition(ConvertToBool(c0), t0, nested)`
      let tc ← tcExpr h S vars c0
      let tt ← tcExpr h S vars t0
      let te ← tcExpr h S vars els
      let nested ← tcWhenRev h S vars rest te
      if !toBoolOk tc then ioe
      else if tt ≠ nested then argEx
      else .ok tt
termination_by structural e => e
def tcExprs (h : Host) (S : Schema) (vars : List (String × Ty)) : List Expr → Except Err (List Ty)
  | [] => .ok []
  | e :: es => do
    let t ← tcExpr h S vars e
    let ts ← tcExprs h S vars es
    .ok (t :: ts)
termination_by structural es => es
/-- `extraWhen` arms, last to first (cs:350-363). Each arm: visit condition and value,
`ConvertToBool` (cs:369-376), then `Condition(_, value, nested)` needs equal types. -/
def tcWhenRev (h : Host) (S : Schema) (vars : List (String × Ty)) : List (Expr × Expr) → Ty → Except Err Ty
  | [], base => .ok base
  | (c, t) :: rest, base => do
    let nested ← tcWhenRev h S vars rest base
    let tc ← tcExpr h S vars c
    let tt ← tcExpr h S vars t
    if !toBoolOk tc then ioe
    else if tt ≠ nested then argEx
    else .ok tt
termination_by structural as => as
end

/-- An assignment target after `Visit(Left)` (cs:463-469). -/
inductive Target where
  /-- `MemberExpression` to a model property of this Simpra type (root identifier or `a.b`):
  checked for mutability (assign.cs:11). -/
  | prop (t : Ty)
  /-- local variable (`ParameterExpression`). -/
  | var (t : Ty)
  /-- list element (`IndexExpression`, writeable). -/
  | elem (t : Ty)
  /-- anything else (dictionary read block, call, literal): not writeable. -/
  | other (t : Ty)

/-- `Visit(Left)` of an assignment: write access (`GetIdentifierAccessType`, tools.cs:579-610). -/
def tcTarget (h : Host) (S : Schema) (vars : List (String × Ty)) : Expr → Except Err Target
  | .var x =>
    match S.props S.root x with
    | some t => .ok (.prop t)
    | none =>
      match vars.lookup x with
      | some t => .ok (.var t)
      | none => .error (.compile s!"Identifier '{x}' not found. Neither property of a model nor local variable")
  | .member e p => do
    -- the object is read; `Expression.Property` on its class (cs:215-224)
    match ← tcExpr h S vars e with
    | .obj c =>
      match S.props c p with
      | some t => .ok (.prop t)
      | none => argEx
    | _ => argEx
  | .index e i => do
    let t ← tcExpr h S vars e
    let ti ← tcExpr h S vars i
    let te ← indexTy t ti
    match t with
    | .list _ => .ok (.elem te)
    | _ => .ok (.other te)
  | e => do .ok (.other (← tcExpr h S vars e))

/-- Compile-time state: `ActiveCompilerOptions.IsMutable`/`CanEnableMutable` and the declared
variables (newest first). -/
structure TState where
  isMutable : Bool
  canEnable : Bool
  vars : List (String × Ty)

/-- `HandleAssignment` (assign.cs:8-22) after both sides were visited: the mutability check,
then `ConvertToType(right, left.Type)`, then `Expression.Assign`. -/
def assignTy (ts : TState) (tgt : Target) (tr : Ty) : Except Err BTy :=
  match tgt with
  | .prop t =>
    if !ts.isMutable then .error (.compile "Cannot mutate state when it's in immutable state")
    else if convProp tr t then .ok t.rawProp
    else ioe
  | .var t | .elem t => if convVar tr t then .ok (.val t) else ioe
  -- Ground truth: `D['a'] = 'x'` → ArgumentException ("Expression must be writeable")
  | .other t => if convVar tr t then argEx else ioe

/-- A local variable (C# `IsLocalVariable`): a name declared with `let`. Any other list (a model
property, a member chain, an index, a function result) is read as a copy. -/
def Expr.isLocalVar (vars : List (String × Ty)) : Expr → Bool
  | .var x => (vars.lookup x).isSome
  | _ => false

/-- A list target that is not a local variable: an in-place write would change only a copy
(finding F10, fixed: such writes are rejected at compile time). -/
def modelListWrite (x : String) : Err :=
  .compile s!"'{x}' is a list of the model (or of a host object); changing it in place would be lost"

mutual
/-- Statement types (`BTy`) and the compile-time state after the statement. -/
def tcStmt (h : Host) (S : Schema) : Stmt → TState → Except Err (BTy × TState)
  | .letDecl x e, ts => do
    -- cs:433-461: right side first, then name clashes; the variable takes the right side's type
    let t ← tcExpr h S ts.vars e
    if S.isRoot x then throw (.compile s!"Property '{x}' is already declared in model")
    if (ts.vars.lookup x).isSome then throw (.compile s!"Variable '{x}' is already declared")
    pure (.val t, { ts with vars := (x, t) :: ts.vars })
  | .assign lhs e, ts => do
    let tgt ← tcTarget h S ts.vars lhs
    let tr ← tcExpr h S ts.vars e
    pure (← assignTy ts tgt tr, ts)
  | .ret e, ts => do
    -- `Expression.Return` is `void` (cs:472-477)
    let _ ← tcExpr h S ts.vars e
    pure (.void, ts)
  | .compound lhs op e, ts => do
    -- cs:414-420: left (read), right, then the instance method; no mutability check
    let tl ← tcExpr h S ts.vars lhs
    let tr ← tcExpr h S ts.vars e
    if compoundSig op tl tr then pure (.val tl, ts) else notFound "AddAndAssign/SubtractAndAssign"
  | .directive d on, ts =>
    match d with
    -- `SetCaseSensitivity`: an assignment to a static `bool` property (tools.cs:572-577)
    | .caseSensitive => .ok (.val .rbool, ts)
    -- cs:505-510; `Expression.Empty()` is void
    | .mutable =>
      if on && !ts.canEnable then .error (.compile "Cannot enable mutable state in this context")
      else .ok (.void, { ts with isMutable := on })
  | .ifElse arms els, ts =>
    match arms with
    | [] => do
      let (t, ts) ← tcOpt h S els ts
      pure (t.getD .void, ts)
    | (c0, b0) :: rest => do
      -- cs:379-411: condition, then-block, else-block (or `Default(then.Type)`), extra arms
      -- last to first, then `Condition(ConvertToBool(c0), then, nested)`
      let tc ← tcExpr h S ts.vars c0
      let (tb, ts) ← tcBlock h S b0 ts
      let (tf, ts) ← tcOpt h S els ts
      let (nested, ts) ← tcIfRev h S rest (tf.getD tb) ts
      if !toBoolOk tc then ioe
      else if tb ≠ nested then argEx
      else pure (tb, ts)
termination_by structural s => s
/-- A block has the type of its last statement; an empty block is void. -/
def tcBlock (h : Host) (S : Schema) : List Stmt → TState → Except Err (BTy × TState)
  | [], ts => .ok (.void, ts)
  | s :: ss, ts => do
    let (t, ts) ← tcStmt h S s ts
    match ss with
    | [] => pure (t, ts)
    | _ => tcBlock h S ss ts
termination_by structural ss => ss
/-- `else if` arms, last to first (cs:395-408). -/
def tcIfRev (h : Host) (S : Schema) : List (Expr × List Stmt) → BTy → TState → Except Err (BTy × TState)
  | [], base, ts => .ok (base, ts)
  | (c, b) :: rest, base, ts => do
    let (nested, ts) ← tcIfRev h S rest base ts
    let tc ← tcExpr h S ts.vars c
    let (tb, ts) ← tcBlock h S b ts
    if !toBoolOk tc then ioe
    else if tb ≠ nested then argEx
    else pure (tb, ts)
termination_by structural as => as
def tcOpt (h : Host) (S : Schema) : Option (List Stmt) → TState → Except Err (Option BTy × TState)
  | none, ts => .ok (none, ts)
  | some b, ts => do
    let (t, ts) ← tcBlock h S b ts
    pure (some t, ts)
termination_by structural o => o
end

mutual
/-- A `$mutable on` anywhere in the statement, nested blocks included. -/
def Stmt.hasMutOn : Stmt → Bool
  | .directive .mutable on => on
  | .ifElse arms els => Stmt.hasMutOnArms arms || Stmt.hasMutOnOpt els
  | _ => false
def Stmt.hasMutOnList : List Stmt → Bool
  | [] => false
  | s :: ss => s.hasMutOn || Stmt.hasMutOnList ss
def Stmt.hasMutOnArms : List (Expr × List Stmt) → Bool
  | [] => false
  | (_, b) :: rest => Stmt.hasMutOnList b || Stmt.hasMutOnArms rest
def Stmt.hasMutOnOpt : Option (List Stmt) → Bool
  | none => false
  | some b => Stmt.hasMutOnList b
end

/-- `e` has a list type under `vars`. -/
def isListTyped (h : Host) (S : Schema) (vars : List (String × Ty)) (e : Expr) : Bool :=
  match tcExpr h S vars e with
  | .ok (.list _) => true
  | _ => false

mutual
/-- An in-place write to a list that is not a local variable: `b[i] = v` or `b += v`/`b -= v`
(finding F10), anywhere in the statement. -/
def Stmt.badListWrite (h : Host) (S : Schema) (vars : List (String × Ty)) : Stmt → Bool
  | .assign (.index b _) _ => !b.isLocalVar vars && isListTyped h S vars b
  | .compound lhs _ _ => !lhs.isLocalVar vars && isListTyped h S vars lhs
  | .ifElse arms els => Stmt.badListWriteArms h S vars arms || Stmt.badListWriteOpt h S vars els
  | _ => false
def Stmt.badListWriteList (h : Host) (S : Schema) (vars : List (String × Ty)) : List Stmt → Bool
  | [] => false
  | s :: ss => s.badListWrite h S vars || Stmt.badListWriteList h S vars ss
def Stmt.badListWriteArms (h : Host) (S : Schema) (vars : List (String × Ty)) :
    List (Expr × List Stmt) → Bool
  | [] => false
  | (_, b) :: rest => Stmt.badListWriteList h S vars b || Stmt.badListWriteArms h S vars rest
def Stmt.badListWriteOpt (h : Host) (S : Schema) (vars : List (String × Ty)) : Option (List Stmt) → Bool
  | none => false
  | some b => Stmt.badListWriteList h S vars b
end

/-- A `$mutable on` inside a nested block (an `if`/`else` branch) of a top-level statement. -/
def Stmt.nestedMutOn : Stmt → Bool
  | .ifElse arms els => Stmt.hasMutOnArms arms || Stmt.hasMutOnOpt els
  | _ => false

/-- The compile-time pass with static types. On success, returns the declared variables with
their types (newest first).

`$mutable on` is allowed only at the top level (finding F6, fixed: C# `VisitDirective` rejects it
inside a block, because it takes effect at compile time and so would enable writes even in a
branch that never runs). When mutability cannot be enabled at all (`Immutable`), the directive is
rejected by `tcStmt` instead, with C#'s "Cannot enable mutable state" error (G3). UNVERIFIED
order: C# reports the nested directive at its position, so a compile error earlier in the text
would be reported first; the model checks the nesting first. Both are `Err.compile`. -/
def typecheck (h : Host) (S : Schema) (o : Opts) : Program → Except Err (List (String × Ty))
  | .expr e => do
    let _ ← tcExpr h S [] e
    pure []
  | .block ss => do
    let ao := ActiveOpts.ofOpts o
    if ao.canEnableMutable && ss.any Stmt.nestedMutOn then
      throw (.compile "The '$mutable on' directive is allowed only at the top level of a script, not inside a block")
    let (_, ts) ← tcBlock h S ss ⟨ao.isMutable, ao.canEnableMutable, []⟩
    -- F10: checked once the block typechecks. The final variables decide "local": a name cannot be
    -- redeclared or shadow a model property, and using it before its `let` already failed. UNVERIFIED
    -- order: C# reports the write at its statement, before later compile errors.
    if Stmt.badListWriteList h S ts.vars ss then throw (modelListWrite "list")
    pure ts.vars

/-! ### Conformance (assumed by the soundness theorems of Task 4b) -/

/-- A property type that the schema may declare. It excludes `rbool` (a `bool` property reads
as SimpraBool) and lists of lists (rejected, see `Ty.isNestedList`). UNVERIFIED: a dictionary's
values are not converted to lists (`convertLists = false`, cs:600), so list-valued
dictionaries are excluded as well. -/
def Ty.propOk : Ty → Bool
  | .num | .str | .bool | .date | .obj _ => true
  | .rbool => false
  | .list t => (match t with | .list _ => false | _ => true) && t.propOk
  | .dict v _ => (match v with | .list _ => false | _ => true) && v.propOk

/-- Schema well-formedness: every declared property type is `propOk`. The root class's
existence is part of `Heap.conforms`: object 0 has class `S.root` and exactly its properties. -/
def Schema.wf (S : Schema) : Prop :=
  ∀ c p t, S.props c p = some t → t.propOk = true

/-- A value whose list reference, if it has one, is below `n`. -/
def Value.refBelow (n : Ref) : Value → Prop
  | .list (some r) => r < n
  | _ => True

/-- Allocation freshness: every list reference reachable from object properties, or from the
contents of an allocated list (`r < next`), is below `next`. So `next` is always fresh. -/
def Heap.fresh (hp : Heap) : Prop :=
  (∀ o p v, hp.objs o p = some v → v.refBelow hp.next) ∧
  (∀ r, r < hp.next → ∀ x, x ∈ hp.lists r → x.refBelow hp.next)

/-- `Heap.fresh` extended to the local variables. -/
def State.fresh (st : State) : Prop :=
  st.heap.fresh ∧ ∀ x v, (x, v) ∈ st.env → v.refBelow st.heap.next

/-- The heap matches the schema. It has three parts:
* the schema is well formed;
* references are fresh;
* there is a `kind` giving every typed heap object its static type (`obj c` or `dict v`). The
  root object 0 has the root class. An object of class `c` has exactly the properties
  `S.props c` declares, each holding a value of the declared type. A dictionary's entries
  have its value type. -/
def Heap.conforms (S : Schema) (hp : Heap) : Prop :=
  S.wf ∧ hp.fresh ∧
  ∃ kind : ObjId → Option Ty, kind 0 = some (.obj S.root) ∧
    ∀ o, match kind o with
      | some (.obj c) =>
        ∀ p, match S.props c p with
          | some t => ∃ v, hp.objs o p = some v ∧ t.admits kind hp.lists v
          | none => hp.objs o p = none
      | some (.dict t _) => ∀ k v, hp.objs o k = some v → t.admits kind hp.lists v
      | _ => True

/-- Host behaviour that the soundness theorems assume, relative to a heap typing (`kind`,
`lists`) and the allocation frontier `next`:
* results have the declared result type, and their list reference is not fresh;
* a host function fails only with `hostThrew` (any other C# exception is wrapped or out of
  scope);
* the regex fails only with `regexTimeout` or a run-time `SimpraException` (`script`) for an
  invalid pattern (`'abc' matches '['`; F21 fixed: it was `RegexParseException`). -/
def Host.fnConforms (h : Host) (kind : ObjId → Option Ty) (lists : Ref → List Value) (next : Ref) : Prop :=
  (∀ f tys t args v, h.fnSig f tys = some t → h.fn f args = .ok v → t.admits kind lists v) ∧
  (∀ f args v, h.fn f args = .ok v → v.refBelow next) ∧
  (∀ f args e, h.fn f args = .error e → ∃ n, e = .hostThrew n) ∧
  (∀ s p ic e, h.regex s p ic = .error e → e = .regexTimeout ∨ ∃ m, e = .script m)

theorem Host.sample_fnConforms (kind : ObjId → Option Ty) (lists : Ref → List Value) (next : Ref) :
    Host.sample.fnConforms kind lists next := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro f tys t args v _ hfn
    simp [Host.sample] at hfn
  · intro f args v hfn
    simp [Host.sample] at hfn
  · intro f args e hfn
    simp [Host.sample] at hfn
    exact ⟨f, hfn.symm⟩
  · intro s p ic e hr
    simp [Host.sample] at hr

theorem Heap.sample_conforms : Heap.sample.conforms Schema.sample := by
  refine ⟨?_, ?_, ?_⟩
  · intro c p t hp
    simp only [Schema.sample] at hp
    split at hp
    · cases hp; rfl
    · split at hp
      · cases hp; rfl
      · cases hp
  · refine ⟨?_, ?_⟩
    · intro o p v hv
      simp only [Heap.sample] at hv
      split at hv
      · cases hv; trivial
      · split at hv
        · cases hv; simp [Value.refBelow, Heap.sample]
        · cases hv
    · intro r hr x hx
      simp [Heap.sample] at hr
      subst hr
      simp [Heap.sample] at hx
      rcases hx with rfl | rfl | rfl <;> trivial
  · refine ⟨fun o => if o = 0 then some (.obj "Model") else none, by simp [Schema.sample], ?_⟩
    intro o
    by_cases h0 : o = 0
    · subst h0
      simp only [if_true]
      intro p
      by_cases ha : p = "Amount"
      · subst ha
        simp [Schema.sample, Heap.sample, Ty.admits]
      · by_cases hv : p = "Values"
        · subst hv
          simp [Schema.sample, Heap.sample, Ty.admits]
        · simp [Schema.sample, Heap.sample, ha, hv]
    · simp [h0]

end Simpra
