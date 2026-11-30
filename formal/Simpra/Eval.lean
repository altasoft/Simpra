import Simpra.Eval.Prims
import Simpra.Eval.Static
import Simpra.Eval.Typecheck
/-!
Big-step evaluator mirroring the C# runtime (the expression tree built by
`Visitor/SimpraParserVisitor*.cs` and the operators in `Types/*.cs`).

* Defined by structural recursion only (`termination_by structural`), which gives G4.
* Static phase: `run` first runs `typecheck` (Eval/Typecheck.lean). That is the C#
  compile-time pass, a single pass in visit order over static types. It rejects type errors
  even in unreached code (confirmed: `if false then let y = not 5 end; return 1` throws
  InvalidOperationException), and `when`/`if` arms of different types
  (`when true then 1 else 'a' end` → ArgumentException). It also performs every reject of
  `check`, so `run` does not call `check`. Declared variables start as the typed missing value
  of their static type (`Ty.missing`, C# `default(T)`).
* The evaluator dispatches on run-time values, but reads the static typing that `run` stores in
  the state (`State.schema`/`tys`) in the two places where C# uses a static type that the
  value does not determine:
  - the value of a read with no underlying value (`staticNullRead`): a member of a null
    object and a missing dictionary key or null dictionary give the present `default(T)` of a
    non-nullable .NET value type and the typed missing value otherwise (`Ty.nullRead`); an
    out-of-range list index gives the element type's missing value;
  - built-in versus host dispatch (`callFn`'s `builtin?`).

  Its own type rejects are kept, with the C# exception kind:
  - a `CallBuiltin*Method` miss is a `SimpraException` → `.compile` (`typeErr`);
  - an `Expression` factory failure (`Convert`, `Negate`, `Not`, `GreaterThan`,
    `NewArrayInit`, …) is a compile-time `InvalidOperationException`/`ArgumentException` →
    `.reject` (`exprErr`).

  Under `run`, on a conforming heap and host (`Heap.conforms`, `Host.fnConforms`,
  `Host.sigWf`), a program that typechecks never reaches any of them: this is proved as
  `G10_typeSound` (Theorems/Soundness.lean). Tests/TypeTests.lean has the agreement guards. `evalProgram` (the Task 3 pipeline, `check` + evaluation, with no static types and an
  untyped initial environment) can reach them when evaluation reaches a type error. In that
  case it reports the same `.compile`/`.reject` that C# would have raised at compile time.
* Run-time C# exceptions outside the whitelist are `.unlisted` (list `/`, out-of-range index
  write, a null member write, a null dictionary key, `FormatException` from `number`/`date`, …).
  `KnownUnlisted` (Theorems/Basic.lean) lists all of them (`G17_errorWhitelist`).
* A host function's result goes through `ConvertToSimpraType(result, true)` (tools.cs:224), so
  a list result is copied exactly like a property read (`copyList`).
* Missing values ("no value") do not propagate through operators: operators read `.Value`,
  i.e. the type default (0, "", false, MinValue) and return a present result
  (Types/SimpraNumber.cs:85-88, SimpraString.cs:36, SimpraBool.cs:38-41).
* Lists live in the heap; `+=`/`-=`/index assignment mutate the referenced list in place and
  record `writeList r`; operators producing a new list allocate a fresh `Ref`.
-/
namespace Simpra

abbrev EvalM := Except Err (Value × State)

def ret (v : Value) (st : State) : EvalM := .ok (v, st)
def retBool (b : Bool) (st : State) : EvalM := .ok (.bool (some b), st)
/-- `CallBuiltinStaticMethod`/`CallBuiltinInstanceMethod` miss: `SimpraException` (tools.cs:122-140). -/
def typeErr {α} (what : String) : Except Err α := .error (.compile s!"Method/operator not found: {what}")
/-- An `Expression` factory rejecting operand types at compile time. -/
def exprErr {α} (exn : String := "InvalidOperationException") : Except Err α := .error (.reject exn)

/-- The static type of `e` under the typing `run` recorded in the state (`typecheck`'s
`tcExpr`), if there is one. -/
def staticTy (h : Host) (e : Expr) (st : State) : Option Ty :=
  match tcExpr h st.schema st.tys e with
  | .ok t => some t
  | .error _ => none

/-- The value of a read that has no underlying value, from the static type of the *parent*
expression (C# decides it from the .NET type of the property or of the dictionary values):
* a member `o.p` of a null object: `o : obj c` and `c.p : t` give `t.nullRead (valueType c p)`
  (`Condition(notNull, prop, default(P))`, SimpraParserVisitor.cs:227-253);
* `o[i]` with `o : dict v vt` (missing key or null dictionary): `v.nullRead vt`
  (`TryGetValue` / `default(V)`, cs:579-601);
* `o[i]` with `o : list t` (out of range): `t.missing`, the element type's `NoValue`
  (SimpraList.cs:24-30; C# spike: `List<decimal>` out of range is missing too);
* no static typing (`evalProgram`): the untyped `.obj none`.
C# spike (Task 7b) for the value-type defaults: 0, false, `DateTime.MinValue` (`Ty.dflt`). -/
def staticNullRead (h : Host) (e : Expr) (st : State) : Value :=
  match e with
  | .member o p =>
    match staticTy h o st with
    | some (.obj c) =>
      match st.schema.props c p with
      | some t => t.nullRead (st.schema.valueType c p)
      | none => .obj none
    | _ => .obj none
  | .index o _ =>
    match staticTy h o st with
    | some (.dict v vt) => v.nullRead vt
    | some (.list t) => t.missing
    | _ => .obj none
  | _ => .obj none

/-- `ConvertToSimpraType(_, convertLists := true)` of a .NET value (tools.cs:106-108, 518-569):
a list goes through `NewSimpraList`, so a null list becomes a present empty list
(tools.cs:556-563) and any other list becomes a fresh **copy** (`Select` + `ToList()`,
Types/SimpraList.cs:19). Other values are returned as they are. -/
def copyList (v : Value) (st : State) : Value × State :=
  match v with
  | .list none =>
    let (r, st) := st.alloc []
    (.list (some r), st)
  | .list (some r) =>
    let (r', st) := st.alloc (st.heap.lists r)
    (.list (some r'), st)
  | _ => (v, st)

/-- Read a model property, recording `readProp`. A list property goes through
`ConvertToSimpraType(_, convertLists := true)` → `NewSimpraList` (tools.cs:106-108, 518-569):
a null list becomes a present empty list (tools.cs:556-563); otherwise the script gets a fresh
**copy** (`Select` + `ToList()`, Types/SimpraList.cs:19). Confirmed against the real library by
the controller: `let l = Values; l += 4`, `Values += 4` and `Values[1] = 9` leave the model's
list unchanged and throw nothing. -/
def readProp (o : ObjId) (p : String) (st : State) : EvalM :=
  match st.heap.objs o p with
  | none => .error (.compile s!"Property '{p}' not found")
  | some v =>
    let st := st.emit (.readProp o p)
    let (v, st) := copyList v st
    ret v st

/-- Write a model property, recording `writeProp`. A list is converted with `ConvertAll`
(tools.cs:457-476), so the model receives a copy. -/
def writeProp (o : ObjId) (p : String) (v : Value) (st : State) : Except Err State :=
  match st.heap.objs o p with
  | none => .error (.compile s!"Property '{p}' not found")
  | some old =>
    -- ConvertToType → Expression.Convert (tools.cs:424-448): InvalidOperationException
    if !(old.sameCtor v || v.isUntyped) then exprErr
    else
      let (v, st) : Value × State := match v with
        | .list rf =>
          let (r, st) := st.alloc (st.elems rf)
          (.list (some r), st)
        | _ => (v, st)
      let st := { st with heap := st.heap.setProp o p v }
      .ok (st.emit (.writeProp o p))

/-- `ConvertToBool` (tools.cs:411-422): `SimpraBool` → `.Value`; `SimpraNumber` → `Value != 0`
(implicit operator, Types/SimpraNumber.cs:41). No conversion from string etc.:
`Expression.Convert` throws InvalidOperationException (controller run: `'a' and true`, `if 'a'`). -/
def toBool : Value → Except Err Bool
  | .bool b => .ok (boolD b)
  | .num n => .ok (!(numD n).isZero)
  | .obj none => .ok false -- UNVERIFIED: untyped missing
  | _ => exprErr

def allSame (v : Value) (l : List Value) : Bool := l.all (fun x => x.sameCtor v)

/-- A new list `xs` of the scalar's type (UNVERIFIED: element-type check is dynamic). -/
def newList (xs : List Value) (st : State) : EvalM :=
  let (r, st) := st.alloc xs
  ret (.list (some r)) st

/-- `scalar + list` appends the scalar at the END (`b.Value.Concat([a])`,
Types/SimpraNumber.cs:90, SimpraString.cs:46, SimpraBool.cs:51, SimpraDate.cs:61). -/
def appendScalar (a : Value) (b : Option Ref) (st : State) : EvalM :=
  let xs := st.elems b
  if allSame a xs then do checkSize (xs.length + 1); newList (xs ++ [a]) st else typeErr "scalar + list"

/-- `in` (`T.In`, e.g. Types/SimpraNumber.cs:101): ordinal `Contains`, ignores `$case_sensitive`. -/
def inList (a : Value) (b : Value) (st : State) : Except Err Bool :=
  match a, b with
  -- Untyped missing left operand (e.g. `Child.Name` with a null `Child`) is a missing element
  -- of the list's type: false unless the list holds that type's default (controller run:
  -- `Child.Name in ['USD']` → false).
  | .obj none, .list rb =>
    let xs := st.elems rb
    .ok (match xs with
      | x :: _ => containsEq xs x.missingLike
      | [] => false)
  | .list _, _ | .obj _, _ => typeErr "In"
  | _, .list rb => .ok (containsEq (st.elems rb) a)
  | _, _ => typeErr "In"

/-- `any in` / `all in` (Types/SimpraList.cs:60, 66). -/
def anyAll (all : Bool) (a b : Value) (st : State) : Except Err Bool :=
  match a, b with
  | .list ra, .list rb =>
    let xs := st.elems ra
    let ys := st.elems rb
    .ok (if all then xs.all (containsEq ys) else xs.any (containsEq ys))
  | _, _ => typeErr (if all then "All" else "Any")

/-- `is` (`op_Equality` of the left type, Visitor/SimpraParserVisitor.binary.cs:10-13). -/
def isEq (a b : Value) (st : State) : Except Err Bool :=
  match a, b with
  | .num x, .num y => .ok (numD x == numD y)
  | .str x, .str y => .ok (strEq st.opts.caseSensitive (strD x) (strD y))
  | .bool x, .bool y => .ok (boolD x == boolD y)
  | .date x, .date y => .ok (dateD x == dateD y)
  | .list x, .list y => .ok (seqEq (st.elems x) (st.elems y))
  | _, _ => typeErr "op_Equality"

/-- Binary operators (Visitor/SimpraParserVisitor.cs:82-113). Operands already evaluated. -/
def binOp (h : Host) (op : BinOp) (l r : Value) (st : State) : EvalM :=
  -- `in`/`not in` handle an untyped left operand themselves (see `inList`).
  let (l, r) := if op == .in_ || op == .notIn then (l, r) else Value.unify l r
  let cs := st.opts.caseSensitive
  match op with
  | .is => do retBool (← isEq l r st) st
  | .isNot => do retBool (!(← isEq l r st)) st
  | .in_ => do retBool (← inList l r st) st
  | .notIn => do retBool (!(← inList l r st)) st
  | .anyIn => do retBool (← anyAll false l r st) st
  | .allIn => do retBool (← anyAll true l r st) st
  | .anyNotIn => do retBool (!(← anyAll false l r st)) st
  | .allNotIn => do retBool (!(← anyAll true l r st)) st
  | .like =>
    -- Types/SimpraString.cs:92-105: missing operand → false; pure (no host regex).
    match l, r with
    | .str (some a), .str (some p) => retBool (likeMatch cs a p) st
    | .str _, .str _ => retBool false st
    | _, _ => typeErr "Like"
  | .matches =>
    -- Types/SimpraString.cs:107-114: missing operand → false without calling Regex.
    match l, r with
    | .str (some a), .str (some p) => do
      let st := st.emit .regexCall
      retBool (← h.regex a p (!cs)) st
    | .str _, .str _ => retBool false st
    | _, _ => typeErr "Matches"
  | .min | .max =>
    let isMin := op == .min
    match l, r with
    -- Types/SimpraNumber.cs:103-104 (Math.Min/Max of .Value: present result)
    | .num a, .num b =>
      let x := numD a
      let y := numD b
      ret (.num (some (if isMin then x.min y else x.max y))) st
    -- Types/SimpraString.cs:60-61 (ties pick b)
    | .str a, .str b =>
      let x := strD a
      let y := strD b
      let o := strCmp cs x y
      ret (.str (some (if isMin then (if o == .lt then x else y) else (if o == .gt then x else y)))) st
    -- Types/SimpraBool.cs:65-66: min = AND, max = OR
    | .bool a, .bool b => ret (.bool (some (if isMin then boolD a && boolD b else boolD a || boolD b))) st
    -- Types/SimpraDate.cs:74-75
    | .date a, .date b =>
      let x := dateD a
      let y := dateD b
      ret (.date (some (if isMin then (if x < y then x else y) else (if x > y then x else y)))) st
    | _, _ => typeErr "Min/Max"
  | .add | .sub | .mul | .div | .idiv =>
    match l, r with
    | .num a, .num b =>
      let x := numD a
      let y := numD b
      match op with
      | .add => do ret (← checkedNum (x.add y)) st
      | .sub => do ret (← checkedNum (x.sub y)) st
      | .mul => do ret (← checkedNum (x.mul y)) st
      | .div =>
        -- decimal division by zero: DivideByZeroException (Types/SimpraNumber.cs:88)
        match x.div y with
        | none => .error .divByZero
        | some q => do ret (← checkedNum q) st
      | _ =>
        -- `//` = round(a / b) (SimpraParserVisitor.cs:94, InternalLanguageFunctions.cs:24)
        match x.idiv y with
        | none => .error .divByZero
        | some q => do ret (← checkedNum q) st
    | .num _, .list b | .bool _, .list b | .date _, .list b | .str _, .list b =>
      if op == .add then appendScalar l b st else typeErr "operator on scalar and list"
    | .str a, .str b =>
      match op with
      | .add => do checkSize ((strD a).length + (strD b).length); ret (.str (some (strD a ++ strD b))) st
      | .div =>
        -- Types/SimpraString.cs:40-42: Split; missing operand → missing list
        match a, b with
        | some x, some sep =>
          let parts := if sep.isEmpty then [x] else x.splitOn sep
          newList (parts.map fun p => .str (some p)) st
        | _, _ => ret (.list none) st
      | _ => typeErr "string operator"
    -- Types/SimpraString.cs:44-45: concatenation with invariant formatting
    | .str a, .bool b =>
      if op == .add then do
        checkSize ((strD a).length + (fmtBool (boolD b)).length)
        ret (.str (some (strD a ++ fmtBool (boolD b)))) st
      else typeErr "string operator"
    | .str a, .num b =>
      match op with
      | .add => do
        checkSize ((strD a).length + (fmtDec (numD b)).length)
        ret (.str (some (strD a ++ fmtDec (numD b)))) st
      | .mul =>
        -- Types/SimpraString.cs:37-39: Enumerable.Repeat(a, (int)b)
        match a, b with
        | some x, some n => do
          let k ← toInt32 n
          -- a negative count repeats zero times (`Math.Max(0, n)`; F18 fixed); size checked first (F3)
          checkSize (x.length * k.toNat)
          ret (.str (some (String.join (List.replicate k.toNat x)))) st
        | _, _ => ret l st
      | _ => typeErr "string operator"
    -- Types/SimpraBool.cs:38-41: + OR, - AND NOT, * AND, / NAND
    | .bool a, .bool b =>
      let x := boolD a
      let y := boolD b
      match op with
      | .add => retBool (x || y) st
      | .sub => retBool (x && !y) st
      | .mul => retBool (x && y) st
      | .div => retBool (!(x && y)) st
      | _ => typeErr "bool //"
    -- Types/SimpraDate.cs:59-60: AddTicks
    | .date a, .date b =>
      match op with
      | .add => do ret (.date (some (← checkTicks (dateD a + dateD b)))) st
      | .sub => do ret (.date (some (← checkTicks (dateD a - dateD b)))) st
      | _ => typeErr "date operator"
    -- Types/SimpraList.cs:38-45
    | .list a, .list b =>
      let xs := st.elems a
      let ys := st.elems b
      match op with
      | .add => do checkSize (xs.length + ys.length); newList (xs ++ ys) st
      | .sub => newList (listExcept xs ys) st
      | .mul => newList (listIntersect xs ys) st
      | .div => .error (Err.script "Lists cannot be divided") -- F18 fixed (run time, as before)
      | _ => typeErr "list //"
    | .list a, x =>
      if op == .add && allSame x (st.elems a) then do
        checkSize ((st.elems a).length + 1)
        newList (st.elems a ++ [x]) st
      else typeErr "list operator"
    | _, _ => typeErr "binary operator"

/-- `CompareTo` (binary.cs:47-52): instance method on number, date, bool. -/
def compareVals (op : CmpOp) (l r : Value) : Except Err Bool := do
  let (l, r) := Value.unify l r
  let o ← match l, r with
    | .num a, .num b => pure (Dec.cmp (numD a) (numD b))
    | .date a, .date b => pure (compare (dateD a) (dateD b))
    | .bool a, .bool b => pure (compare (boolD a) (boolD b))
    | _, _ => typeErr "CompareTo"
  pure <| match op with
    | .lt => o == .lt
    | .gt => o == .gt
    | .le => o != .gt
    | .ge => o != .lt

/-- Chained comparisons use the operator directly (`op_LessThan` …): number and date only
(binary.cs:35-45, 54-60). -/
def chainCmp (op : CmpOp) (l r : Value) : Except Err Bool :=
  match Value.unify l r with
  | (.num _, .num _) | (.date _, .date _) => compareVals op l r
  -- Expression.GreaterThan etc. on other types: InvalidOperationException (controller run:
  -- `x > 'b' and < 'c'`).
  | _ => exprErr

/-- Unary operators (SimpraParserVisitor.cs:138-151). -/
def unOp (op : UnOp) (v : Value) : Except Err Value :=
  let v := if v.isUntyped then (if op == .not then Value.bool none else Value.num none) else v
  match op, v with
  | .neg, .num a => checkedNum (numD a).neg -- Types/SimpraNumber.cs:82: present result
  | .pos, .num a => .ok (.num a) -- Types/SimpraNumber.cs:83: identity (missing stays missing)
  | .not, .bool b => .ok (.bool (some (!boolD b))) -- Types/SimpraBool.cs:37
  -- Expression.Negate/Not/UnaryPlus: InvalidOperationException (controller run: `not 5`, `-'a'`)
  | _, _ => exprErr

/-- Index read (SimpraParserVisitor.cs:258-305). `miss` is the value of a read with no
underlying value (`staticNullRead`): the element type's missing value for a list, `default(V)`
for a dictionary.
* List element `this[SimpraNumber]` (Types/SimpraList.cs:24-30): `i = index - 1`; in range →
  `Value[(int)i]`, else the element type's `NoValue`.
* Dictionary (`HandleDictionaryIndexAccess`, cs:579-601): `TryGetValue`, else `default(V)`.
  Controller run: `D['a']` → 'x', `D['zz']` → missing string; `Dictionary<string, decimal>`:
  `DN['zz']` → present 0. -/
def indexRead (v iv : Value) (miss : Value) (st : State) : EvalM :=
  match v, iv with
  | .list rf, .num ix => do
    let xs := st.elems rf
    let i ← (numD ix).sub 1 |>.checked
    if Dec.cmp i 0 != .lt && Dec.cmp i (Dec.ofNat xs.length) == .lt then
      ret (xs.getD i.truncNat (.obj none)) st
    else if !miss.isUntyped then ret miss st
    else
      ret (match xs with
        | x :: _ => x.missingLike
        | [] => .obj none) st -- no static typing: element type unknown for an empty list
  -- a null dictionary reads as `default(V)` (the `notNull` test, cs:591)
  | .obj none, _ => ret miss st
  -- a missing key reads as a missing value (null-key check before `TryGetValue`; F17 fixed)
  | .obj (some _), .str none => ret miss st
  | .obj (some o), .str (some k) =>
    match st.heap.objs o k with
    | some x => ret x (st.emit (.readProp o k))
    | none => ret miss st
  -- `"abc"[1]`: `CallBuiltinInstanceMethod(_, "Substring")` finds only the *static*
  -- `SimpraString.Substring` (SimpraParserVisitor.cs:269-273, tools.cs:132-140) → compile error.
  | .str _, _ => typeErr "SimpraString.Substring (instance)"
  -- VisitIndexAccess throws InvalidOperationException for a non-indexable type
  -- (SimpraParserVisitor.cs:304); a non-number list index fails `Expression.Convert` (same kind).
  | _, _ => exprErr

/-- Built-in functions (InternalLanguageFunctions.cs), else the host (`CallFunction`,
tools.cs:177-226) which records `hostCall`. A built-in name with no matching overload also
goes to the host (`IsSimpraBuiltinMethod`, tools.cs:16-25). C# decides this by the arguments'
*static* types; `builtin? = some b` is that decision (`builtinSig` on the static argument types,
from `run`'s typing). With `none` (no static typing) the run-time values decide. Controller run:
`length(true)`, `round('a')` → SimpraException (function not found). -/
def callFn (h : Host) (f : String) (args : List Value) (builtin? : Option Bool) (st : State) : EvalM :=
  -- The host result goes through `ConvertToSimpraType(result, true)` (tools.cs:224), so a
  -- list result is copied like a property read (`copyList`).
  let host : EvalM := do
    let st := st.emit (.hostCall f)
    let v ← h.fn f args
    let (v, st) := copyList v st
    ret v st
  if builtin? == some false then host else
  match f, args with
  -- InternalLanguageFunctions.cs:15-22; missing string/list has Value "" / [] → 0.
  -- UNVERIFIED: C# has no `length` overload for lists of objects/lists (would go to the host).
  | "length", [.str s] => ret (.num (some (Dec.ofNat (strD s).length))) st
  | "length", [.list l] => ret (.num (some (Dec.ofNat (st.elems l).length))) st
  -- :24-25 Math.Round (banker's); missing input passes through
  | "round", [.num none] => ret (.num none) st
  | "round", [.num (some a)] => ret (.num (some a.round)) st
  | "round", [.num none, .num _] => ret (.num none) st
  | "round", [.num (some a), .num d] => do
    let k ← toInt32 (numD d)
    if k < 0 || k > 28 then throw (Err.script "round: the number of decimal places must be between 0 and 28")
    ret (.num (some (a.roundTo k.toNat))) st
  -- :27
  | "abs", [.num a] => ret (.num (a.map Dec.abs)) st
  -- :28 sum of .Value; OverflowException on overflow; missing list → missing
  | "sum", [.list none] => ret (.num none) st
  | "sum", [.list (some r)] =>
    let xs := st.heap.lists r
    if xs.all (fun x => x.sameCtor (.num none)) then do
      let total ← xs.foldlM (fun (acc : Dec) x => match x with
        | .num n => (acc.add (numD n)).checked
        | _ => pure acc) (0 : Dec)
      ret (.num (some total)) st
    else host
  -- :30-32 ToString(InvariantCulture); missing → null → missing string
  | "string", [.num a] => ret (.str (a.map fmtDec)) st
  | "string", [.bool b] => ret (.str (b.map fmtBool)) st
  | "string", [.date d] => ret (.str (d.map fmtDate)) st
  -- :49-62 decimal.Parse(InvariantCulture); not a number: SimpraException (F19 fixed: it was
  -- FormatException)
  | "number", [.str none] => ret (.num none) st
  | "number", [.str (some s)] =>
    match parseNumber s with
    | none => .error (Err.script s!"number: '{s}' is not a number")
    | some q => do ret (← checkedNum q) st
  | "number", [.bool b] => ret (.num (b.map fun x => if x then 1 else 0)) st
  -- :69-82 DateTime.Parse(InvariantCulture); not a date: SimpraException (F19 fixed)
  | "date", [.str none] => ret (.date none) st
  | "date", [.str (some s)] =>
    match parseDate s with
    | none => .error (Err.script s!"date: '{s}' is not a date")
    | some t => ret (.date (some t)) st
  -- :13-14 / Types/SimpraString.cs:66-90; missing input passes through
  | "substring", [.str none, .num _] | "substring", [.str none, .num _, .num _] => ret (.str none) st
  | "substring", [.str (some s), .num i] => do
    ret (.str (some (← substringImpl s (numD i) 1))) st
  | "substring", [.str (some s), .num i, .num n] => do
    ret (.str (some (← substringImpl s (numD i) (numD n)))) st
  | _, _ => host

mutual
def evalExpr (h : Host) : Expr → State → EvalM
  | .bool b, st => retBool b st
  -- decimal.Parse of the literal at compile time (SimpraParserVisitor.cs:551-555)
  | .num q, st => do ret (← checkedNum q) st
  | .str s, st => ret (.str (some s)) st
  | .list es, st => do
    -- NewSimpraList (tools.cs:496-516): element type of the first element.
    let (vs, st) ← evalList h es st
    match vs with
    | [] => .error (Err.reject "InvalidOperationException")
    | v :: _ =>
      if allSame v vs then newList vs st
      -- Expression.NewArrayInit: InvalidOperationException (controller run: `[1, 'a']`)
      else exprErr
  | .var x, st =>
    -- Model property first, then local variable (SimpraParserVisitor.cs:518-548).
    if (st.heap.objs 0 x).isSome then readProp 0 x st
    else match st.lookup x with
      | some v => ret v st
      | none => .error (.compile s!"Identifier '{x}' not found")
  | .call f args, st => do
    let (vs, st) ← evalList h args st
    let builtin? := match tcExprs h st.schema st.tys args with
      | .ok ts => some (builtinSig f ts).isSome
      | .error _ => none
    callFn h f vs builtin? st
  | .member e p, st => do
    -- Null parent → default (SimpraParserVisitor.cs:227-253, NullSafetyTests.cs:540-590).
    let (v, st) ← evalExpr h e st
    match v with
    | .obj (some o) => readProp o p st
    -- `Condition(notNull, prop, default(P))` (cs:227-253): `default(P)` of the property's .NET
    -- type: the missing value of a nullable type, the present default of a value type.
    -- Controller runs: `NullChild.Name is NullChild.Name` → true, `length(NullChild.Name)` → 0;
    -- `NullValueChild.Amount has value` → true (a `decimal`).
    | .obj none => ret (staticNullRead h (.member e p) st) st
    -- Expression.Property on a type without that property: ArgumentException.
    -- UNVERIFIED (not run): exception kind.
    | _ => exprErr "ArgumentException"
  | .index e i, st => do
    let (v, st) ← evalExpr h e st
    let (iv, st) ← evalExpr h i st
    indexRead v iv (staticNullRead h (.index e i) st) st
  | .hasValue e, st => do
    -- ISimpraType.HasValue (SimpraParserVisitor.cs:172-191)
    let (v, st) ← evalExpr h e st
    retBool v.hasValue st
  | .unary op e, st => do
    let (v, st) ← evalExpr h e st
    ret (← unOp op v) st
  | .percent e, st => do
    -- `x * 0.01` (SimpraParserVisitor.cs:148)
    let (v, st) ← evalExpr h e st
    let v := if v.isUntyped then Value.num none else v
    match v with
    | .num a => do ret (← checkedNum ((numD a).mul (Dec.ofFrac 1 100))) st
    | _ => exprErr -- Expression.Multiply
  | .binary op l r, st => do
    let (lv, st) ← evalExpr h l st
    let (rv, st) ← evalExpr h r st
    binOp h op lv rv st
  | .chained e lo a conj ro b, st => do
    -- HandleChainedComparison (binary.cs): `t = e; (t lo a) AndAlso (t ro b)` for `and`,
    -- `(t lo a) OrElse (t ro b)` for `or`. `e` is evaluated once into a temporary (finding F5,
    -- fixed), and the connective is honoured (finding F27, fixed: `or` used to mean AND).
    -- Short circuit: `and` stops on a false first comparison, `or` on a true one.
    let (m, st) ← evalExpr h e st
    let (av, st) ← evalExpr h a st
    let first ← chainCmp lo m av
    if first = (conj == .or) then retBool first st
    else
      let (bv, st) ← evalExpr h b st
      retBool (← chainCmp ro m bv) st
  | .cmp op l r, st => do
    let (lv, st) ← evalExpr h l st
    let (rv, st) ← evalExpr h r st
    retBool (← compareVals op lv rv) st
  | .and l r, st => do
    -- AndAlso: short-circuit (SimpraParserVisitor.cs:154-160)
    let (lv, st) ← evalExpr h l st
    if !(← toBool lv) then retBool false st
    else
      let (rv, st) ← evalExpr h r st
      retBool (← toBool rv) st
  | .or l r, st => do
    let (lv, st) ← evalExpr h l st
    if (← toBool lv) then retBool true st
    else
      let (rv, st) ← evalExpr h r st
      retBool (← toBool rv) st
  | .when arms els, st => do
    -- Nested conditionals (SimpraParserVisitor.cs:334-366)
    let (r, st) ← evalArms h arms st
    match r with
    | some v => ret v st
    | none => evalExpr h els st
termination_by structural e => e
def evalList (h : Host) : List Expr → State → Except Err (List Value × State)
  | [], st => .ok ([], st)
  | e :: es, st => do
    let (v, st) ← evalExpr h e st
    let (vs, st) ← evalList h es st
    pure (v :: vs, st)
termination_by structural es => es
/-- `none` = no arm's condition held. -/
def evalArms (h : Host) : List (Expr × Expr) → State → Except Err (Option Value × State)
  | [], st => .ok (none, st)
  | (c, t) :: rest, st => do
    let (cv, st) ← evalExpr h c st
    if (← toBool cv) then
      let (v, st) ← evalExpr h t st
      pure (some v, st)
    else evalArms h rest st
termination_by structural as => as
end

abbrev ExecM := Except Err (Option Value × State)

/-- Assignment (SimpraParserVisitor.cs:463-469, assign.cs:8-22). Only `MemberExpression`
targets (root properties, `a.b`) are checked for mutability; index targets are not.
Evaluation order of `Expression.Assign`: target object (and index), then right side. -/
def execAssign (h : Host) (lhs rhs : Expr) (st : State) : Except Err State :=
  let isRoot (x : String) : Bool := (st.heap.objs 0 x).isSome
  if !st.opts.isMutable && isMemberLhs isRoot lhs then
    .error (.compile "Cannot mutate state when it's in immutable state")
  else match lhs with
  | .var x =>
    if isRoot x then do
      let (v, st) ← evalExpr h rhs st
      writeProp 0 x v st
    else do
      let (v, st) ← evalExpr h rhs st
      match st.lookup x with
      | none => .error (.compile s!"Identifier '{x}' not found")
      | some old =>
        if old.sameCtor v || old.isUntyped || v.isUntyped then .ok (st.bind x v)
        -- ConvertToType → Expression.Convert: InvalidOperationException (controller run:
        -- `let x = 1; x = 'a'`)
        else exprErr
  | .member e p => do
    let (ov, st) ← evalExpr h e st
    let (v, st) ← evalExpr h rhs st
    match ov with
    | .obj (some o) => writeProp o p v st
    -- A write through a missing object is a SimpraException (HandleAssignment null check; F16 fixed).
    | .obj none => .error (Err.script "Cannot set a property: the object it belongs to is missing")
    -- Expression.Property on a type without that property: ArgumentException.
    -- UNVERIFIED (not run): exception kind.
    | _ => exprErr "ArgumentException"
  | .index e i => do
    let (lv, st) ← evalExpr h e st
    let (iv, st) ← evalExpr h i st
    let (v, st) ← evalExpr h rhs st
    match lv, iv with
    | .list rf, .num ix => do
      -- setter `Value[index - 1] = value` (Types/SimpraList.cs:31): implicit (int) conversion,
      -- List<T> indexer throws ArgumentOutOfRangeException when out of range.
      let xs := st.elems rf
      let k ← toInt32 (← ((numD ix).sub 1).checked)
      if !(allSame v xs) then exprErr -- ConvertToType → Expression.Convert
      else match rf with
        | some r =>
          if 0 ≤ k && k < xs.length then .ok (st.writeList r (xs.set k.toNat v))
          else .error (Err.script "List index is outside the list")
        | none => .error (Err.script "List index is outside the list")
    | .obj none, _ => .error (Err.script "List index is outside the list")
    -- Dictionary (interop object) indexer target: `Expression.Assign` on the
    -- `TryGetValue` block throws ArgumentException "Expression must be writeable" at compile
    -- time (confirmed against the real library by the controller).
    | .obj (some _), _ => .error (.reject "ArgumentException")
    | _, _ => exprErr -- VisitIndexAccess / Expression.Convert (SimpraParserVisitor.cs:296-304)
  -- e.g. `f(x) = 1`: `Expression.Assign` on a call → ArgumentException (not writeable).
  | _ => .error (.reject "ArgumentException")

/-- `+=` / `-=` (binary.cs:94-104): `left.AddAndAssign(right)` with no mutability check. The
struct method mutates the variable in place only when `left` is a local variable (an
addressable `ParameterExpression`); a property read is a temporary, so a scalar result is
dropped. A list shares its `List<T>`, so the list is always mutated in place. -/
def execCompound (h : Host) (lhs : Expr) (op : AddSub) (rhs : Expr) (st : State) : Except Err State := do
  let (lv, st) ← evalExpr h lhs st
  let (rv, st) ← evalExpr h rhs st
  let local? : Option String := match lhs with
    | .var x => if (st.heap.objs 0 x).isSome then none else some x
    | _ => none
  let store (v : Value) (st : State) : State := match local? with
    | some x => st.bind x v
    | none => st
  let (lv, rv) := Value.unify lv rv
  match lv, rv with
  -- Types/SimpraNumber.cs:106-107
  | .num a, .num b => do
    let q ← (if op == .add then (numD a).add (numD b) else (numD a).sub (numD b)).checked
    pure (store (.num (some q)) st)
  -- Types/SimpraString.cs:63-64 (no SubtractAndAssign)
  | .str a, .str b =>
    if op == .add then do
      checkSize ((strD a).length + (strD b).length)
      pure (store (.str (some (strD a ++ strD b))) st)
    else typeErr "SubtractAndAssign"
  -- Types/SimpraBool.cs:68-69: += is AND, -= is OR
  | .bool a, .bool b =>
    pure (store (.bool (some (if op == .add then boolD a && boolD b else boolD a || boolD b))) st)
  -- Types/SimpraDate.cs:77-78
  | .date a, .date b => do
    let t ← checkTicks (if op == .add then dateD a + dateD b else dateD a - dateD b)
    pure (store (.date (some t)) st)
  -- Types/SimpraList.cs:50-54
  | .list (some r), x =>
    let xs := st.heap.lists r
    let ys : List Value := match x with
      | .list rb =>
        let other := st.elems rb
        if op == .add then xs ++ other else xs.filter (fun e => !containsEq other e)
      | _ => if op == .add then xs ++ [x] else removeFirst x xs
    match x with
    | .list _ => do checkSize ys.length; .ok (st.writeList r ys)
    | _ => if allSame x xs then do checkSize ys.length; .ok (st.writeList r ys) else typeErr "AddAndAssign element type"
  -- Missing list: `SimpraList(null)` still owns an empty `List<T>` (Types/SimpraList.cs:15),
  -- which `AddAndAssign` fills (controller run: `let l = NullList; l += 4; return length(l)` → 1).
  -- Model boundary: the result is a present list here; C# keeps HasValue = false.
  | .list none, x =>
    let ys : List Value := match x with
      | .list rb => if op == .add then st.elems rb else []
      | _ => if op == .add then [x] else []
    let (r, st) := st.alloc ys
    pure (store (.list (some r)) st)
  | _, _ => typeErr "AddAndAssign/SubtractAndAssign"

mutual
def execStmt (h : Host) : Stmt → State → ExecM
  | .letDecl x e, st => do
    let (v, st) ← evalExpr h e st
    pure (none, st.bind x v)
  | .assign lhs e, st => do
    pure (none, ← execAssign h lhs e st)
  | .ret e, st => do
    -- Expression.Return to the end label (SimpraParserVisitor.cs:472-477)
    let (v, st) ← evalExpr h e st
    pure (some v, st)
  | .compound lhs op e, st => do
    pure (none, ← execCompound h lhs op e st)
  | .directive d on, st =>
    match d with
    | .caseSensitive =>
      -- Runtime assignment of StringComparisonContext.IsCaseSensitive (cs:499-503, tools.cs:572-577)
      .ok (none, { st with opts := { st.opts with caseSensitive := on } })
    | .mutable =>
      -- Compile-time flag (SimpraParserVisitor.cs:505-510)
      if on && !st.opts.canEnableMutable then .error (.compile "Cannot enable mutable state in this context")
      else .ok (none, st.setMutable on)
  | .ifElse arms els, st =>
    -- `isMutable` follows the compile-time visit order (see Eval/Static.lean): each block
    -- starts with the flag the compiler had when visiting it; afterwards the flag is the
    -- compiler's flag after the whole statement.
    let ce := st.opts.canEnableMutable
    let m0 := st.opts.isMutable
    let mEnd := Stmt.mutAfter ce (.ifElse arms els) m0
    match arms with
    | [] => do
      let (r, st) ← execOpt h els st
      pure (r, if r.isSome then st else st.setMutable mEnd)
    | (c0, b0) :: rest => do
      let mAfterEls := Stmt.mutAfterOpt ce els (Stmt.mutAfterBlock ce b0 m0)
      let (cv, st) ← evalExpr h c0 st
      let (r, st) ← if (← toBool cv) then execBlock h b0 st
        else do
          let (hit, st) ← execArms h rest mAfterEls st
          match hit with
          | some r => pure (r, st)
          | none => execOpt h els (st.setMutable (Stmt.mutAfterBlock ce b0 m0))
      pure (r, if r.isSome then st else st.setMutable mEnd)
termination_by structural s => s
def execBlock (h : Host) : List Stmt → State → ExecM
  | [], st => .ok (none, st)
  | s :: ss, st => do
    let (r, st) ← execStmt h s st
    match r with
    | some v => pure (some v, st)
    | none => execBlock h ss st
termination_by structural ss => ss
/-- `else if` arms; `mBase` is the compile-time flag after the else-block. Arm `k` is visited
after arms `k+1..` (reverse order), so it starts with `mutAfterArmsRev (arms after k) mBase`.
Result `none` = no condition held. -/
def execArms (h : Host) : List (Expr × List Stmt) → Bool → State → Except Err (Option (Option Value) × State)
  | [], _, st => .ok (none, st)
  | (c, b) :: rest, mBase, st => do
    let (cv, st) ← evalExpr h c st
    if (← toBool cv) then
      let ce := st.opts.canEnableMutable
      let (r, st) ← execBlock h b (st.setMutable (Stmt.mutAfterArmsRev ce rest mBase))
      pure (some r, st)
    else execArms h rest mBase st
termination_by structural as => as
def execOpt (h : Host) : Option (List Stmt) → State → ExecM
  | none, st => .ok (none, st)
  | some b, st => execBlock h b st
termination_by structural o => o
end

/-- Evaluate a program on an initial heap (root model object = `ObjId 0`) **without the static
phase**: only the scoping/mutability pass `check`, then evaluation. Declared variables start as
the untyped missing value. A block without `return` yields `none` (`default(TResult)`, cs:61).
This is the Task 3 pipeline, kept so that Task 4b can relate it to `typecheck`. The evaluator it
calls has changed since Task 3:
* the error kinds (`.reject` for compile-time Expression-factory rejects; `FormatException`);
* dictionary reads;
* `Value.unify` only unifies with a scalar;
* `State.schema`/`tys` are empty here, so `staticNullRead` and built-in dispatch fall back to
  the run-time values (the untyped `.obj none`);
* host list results are copied (`copyList`, Task 4b). -/
def evalProgram (h : Host) (o : Opts) (heap : Heap) (p : Program) : Except Err (Option Value × State) := do
  let opts := ActiveOpts.ofOpts o
  let vars ← check (fun x => (heap.objs 0 x).isSome) opts p
  let st : State := { env := vars.map (fun x => (x, .obj none)), heap, opts, trace := [] }
  match p with
  | .block ss => execBlock h ss st
  | .expr e => do
    let (v, st) ← evalExpr h e st
    pure (some v, st)

/-- Run a program as the C# library does: compile (`typecheck` against the model schema `S`
and the host signatures, in C# visit order), then evaluate. C# declares every block variable up
front with its type's default (SimpraParserVisitor.cs:63-65), so each starts as `Ty.missing`
of its static type. A block without `return` yields `none` (`default(TResult)`, cs:61). -/
def run (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program) : Except Err (Option Value × State) := do
  let vars ← typecheck h S o p
  let opts := ActiveOpts.ofOpts o
  let st : State :=
    { env := vars.map (fun (x, t) => (x, t.missing)), heap, opts, trace := [], schema := S, tys := vars }
  match p with
  | .block ss => execBlock h ss st
  | .expr e => do
    let (v, st) ← evalExpr h e st
    pure (some v, st)

end Simpra
