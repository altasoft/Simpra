import Simpra.Host
/-!
Primitive operations used by the evaluator (`Simpra.Eval`): evaluator state, heap updates,
missing-value defaults, equality, `like`, number/string conversions, `substring`.

C# citations are `file:line` relative to `src/AltaSoft.Simpra/`. `UNVERIFIED:` marks a choice
made without being able to confirm the C# behaviour by reading; Tasks 6/7 check these.
`Err.unlisted` marks a C# exception outside the error whitelist (a G17 finding).
-/
namespace Simpra

/-- Mirrors `ActiveCompilerOptions` (SimpraCompilerOptions.cs:80-94). -/
structure ActiveOpts where
  caseSensitive : Bool
  isMutable : Bool
  canEnableMutable : Bool
  deriving DecidableEq, BEq, Repr

/-- SimpraCompilerOptions.cs:91-93. -/
def ActiveOpts.ofOpts (o : Opts) : ActiveOpts where
  caseSensitive := o.caseSensitive
  isMutable := o.mutability == .defaultMutable
  canEnableMutable := o.mutability != .immutable

/-- Evaluator state. `env` holds local variables (newest first); fresh list references come
from `heap.next`. `trace` is chronological (oldest first).

`schema` and `tys` are the static typing that `run` established with `typecheck`: the model
schema and the declared variables' types. They are read-only. The evaluator uses them where C#
uses a static type and the run-time value does not determine it:
* the value of a read with no underlying value (a member of a null object, a missing dictionary
  key or null dictionary, an out-of-range index), which depends on the static type and on .NET
  nullability (`staticNullRead`);
* built-in versus host dispatch of a call.

`evalProgram` leaves them empty, and the evaluator then falls back to its run-time guesses. -/
structure State where
  env : List (String × Value)
  heap : Heap
  opts : ActiveOpts
  trace : Trace
  schema : Schema := { root := "", props := fun _ _ => none }
  tys : List (String × Ty) := []

def Heap.setList (hp : Heap) (r : Ref) (l : List Value) : Heap :=
  { hp with lists := fun r' => if r' = r then l else hp.lists r' }

def Heap.setProp (hp : Heap) (o : ObjId) (p : String) (v : Value) : Heap :=
  { hp with objs := fun o' p' => if o' = o && p' = p then some v else hp.objs o' p' }

namespace State

def emit (st : State) (e : Effect) : State := { st with trace := st.trace ++ [e] }

def lookup (st : State) (x : String) : Option Value := st.env.lookup x

def bind (st : State) (x : String) (v : Value) : State :=
  { st with env := (x, v) :: st.env.filter (fun p => p.1 != x) }

/-- Allocate a fresh list (no effect: a new list is not model data). -/
def alloc (st : State) (l : List Value) : Ref × State :=
  (st.heap.next, { st with heap := { st.heap.setList st.heap.next l with next := st.heap.next + 1 } })

/-- In-place mutation of an existing list, recorded as `writeList`. -/
def writeList (st : State) (r : Ref) (l : List Value) : State :=
  { st with heap := st.heap.setList r l }.emit (.writeList r)

def setMutable (st : State) (m : Bool) : State := { st with opts := { st.opts with isMutable := m } }

/-- Contents of a list value; a missing list has `Value = []` (Types/SimpraList.cs:15). -/
def elems (st : State) : Option Ref → List Value
  | some r => st.heap.lists r
  | none => []

end State

namespace Value

def hasValue : Value → Bool
  | .num v => v.isSome
  | .str v => v.isSome
  | .bool v => v.isSome
  | .date v => v.isSome
  | .list v => v.isSome
  | .obj v => v.isSome

/-- The "no value" of the same Simpra type (`T.NoValue`). -/
def missingLike : Value → Value
  | .num _ => .num none
  | .str _ => .str none
  | .bool _ => .bool none
  | .date _ => .date none
  | .list _ => .list none
  | .obj _ => .obj none

def sameCtor : Value → Value → Bool
  | .num _, .num _ | .str _, .str _ | .bool _, .bool _ | .date _, .date _
  | .list _, .list _ | .obj _, .obj _ => true
  | _, _ => false

/-- `.obj none` doubles as the *untyped* missing value: without static types (`evalProgram`) a
missing parent object's property, an unassigned `let` variable, and an out-of-range read on an
empty list all yield it. Under `run` these reads are typed (`staticNullRead`), and a
non-nullable .NET value type reads as its present default (`Ty.nullRead`; confirmed by C#, Task 7:
`Guarantee_G16_NullParentValueTypeMember_IsDefault`, Task 7b spike). -/
def isUntyped : Value → Bool
  | .obj none => true
  | _ => false

def isScalar : Value → Bool
  | .num _ | .str _ | .bool _ | .date _ => true
  | _ => false

/-- Binary operators: an untyped missing operand takes the other operand's type, when that
type is a scalar. Next to a list, `.obj none` is a null object element (`Items + NullChild`)
and stays as it is. Under `run` every value is typed (`State.schema`/`tys`), so this only
matters for `evalProgram`. -/
def unify (l r : Value) : Value × Value :=
  if l.isUntyped && r.isScalar then (r.missingLike, r)
  else if r.isUntyped && l.isScalar then (l, l.missingLike)
  else (l, r)

end Value

/-- Missing payloads read as the .NET default (`Value ?? 0m`, `?? ""`, `?? false`,
`?? DateTime.MinValue`): Types/SimpraNumber.cs:20, SimpraString.cs:21, SimpraBool.cs:21,
SimpraDate.cs:19. Dates are ticks; `MinValue` = 0. -/
def numD (v : Option Dec) : Dec := v.getD 0
def strD (v : Option String) : String := v.getD ""
def boolD (v : Option Bool) : Bool := v.getD false
def dateD (v : Option Int) : Int := v.getD 0

/-- `DateTime.MaxValue.Ticks`. -/
def maxTicks : Int := 3155378975999999999

/-- `SimpraCompilerOptions.MaxValueSize` at its default: the largest string (characters) or list
(elements) a script may build (findings F2, F3, fixed). The model fixes the default; C# lets the
host configure it. -/
def maxValueSize : Nat := 1048576

/-- `ValueSizeLimit.Check`: a value of `n` characters or elements may be built. Checked before the
value is built. -/
def checkSize (n : Nat) : Except Err Unit :=
  if n ≤ maxValueSize then .ok () else .error (.script "value size limit (SimpraCompilerOptions.MaxValueSize)")

/-- `DateTime.AddTicks` out of range is reported as an `OverflowException` (`SimpraDate.AddTicks`;
F18 fixed: it was `ArgumentOutOfRangeException`). -/
def checkTicks (t : Int) : Except Err Int :=
  if 0 ≤ t && t ≤ maxTicks then .ok t
  else .error Err.overflow

/-- `(int)decimal`: truncation toward zero, `OverflowException` outside Int32. -/
def toInt32 (d : Dec) : Except Err Int :=
  let t := d.num.tdiv (d.den : Int)
  if -2147483648 ≤ t && t ≤ 2147483647 then .ok t else .error .overflow

/-- Unchecked Int32 arithmetic wrap-around (C# default `unchecked` context). -/
def wrap32 (n : Int) : Int :=
  let m := (n + 2147483648) % 4294967296
  m - 2147483648

/-- Truncate a non-negative `Dec` to a `Nat` index. -/
def Dec.truncNat (d : Dec) : Nat := (d.num.tdiv (d.den : Int)).toNat

def checkedNum (q : Dec) : Except Err Value := do
  let q ← q.checked
  pure (.num (some q))

/-! ### Strings -/

/-- UNVERIFIED: .NET `OrdinalIgnoreCase` upper-cases with invariant culture; Lean's
`Char.toUpper` only maps ASCII. -/
def foldCase (cs : Bool) (s : String) : String := if cs then s else s.toUpper

/-- `SimpraString ==` (Types/SimpraString.cs:48) honours `$case_sensitive`. -/
def strEq (cs : Bool) (a b : String) : Bool := foldCase cs a == foldCase cs b

/-- `string.Compare(_, _, Ordinal[IgnoreCase])` (SimpraString.cs:60-61). UNVERIFIED: .NET
compares UTF-16 code units, Lean compares code points (differs only for surrogates). -/
def strCmp (cs : Bool) (a b : String) : Ordering := compare (foldCase cs a) (foldCase cs b)

/-- Default element equality (`Equals(object)` of the Simpra structs, also `SimpraList.Contains`,
Types/SimpraList.cs:90): by `.Value`, missing = default, strings ordinal (case-sensitive,
independent of `$case_sensitive`). UNVERIFIED: nested lists/objects compared by reference. -/
def elemEq : Value → Value → Bool
  | .num a, .num b => numD a == numD b
  | .str a, .str b => strD a == strD b
  | .bool a, .bool b => boolD a == boolD b
  | .date a, .date b => dateD a == dateD b
  | .list a, .list b => a == b
  | .obj a, .obj b => a == b
  | _, _ => false

def containsEq (l : List Value) (v : Value) : Bool := l.any (elemEq · v)

/-- `Enumerable.Except` keeps distinct elements of `a` not in `b` (Types/SimpraList.cs:40). -/
def distinctBy (l : List Value) : List Value :=
  l.foldl (fun acc x => if containsEq acc x then acc else acc ++ [x]) []

def listExcept (a b : List Value) : List Value := distinctBy (a.filter (fun x => !containsEq b x))
def listIntersect (a b : List Value) : List Value := distinctBy (a.filter (fun x => containsEq b x))

/-- `List.Remove`: first occurrence only (Types/SimpraList.cs:53). -/
def removeFirst (v : Value) : List Value → List Value
  | [] => []
  | x :: xs => if elemEq x v then xs else x :: removeFirst v xs
termination_by structural l => l

/-- `SequenceEqual` (Types/SimpraList.cs:47). -/
def seqEq : List Value → List Value → Bool
  | [], [] => true
  | x :: xs, y :: ys => elemEq x y && seqEq xs ys
  | _, _ => false
termination_by structural a _ => a

/-! ### `like` (Types/SimpraString.cs:92-105)
`^` + `Regex.Escape(p)` with `%` → `.*`, `_` → `.`, + `$`. `.` does not match `\n`, and `$`
also matches before a final `\n`. Matching is over the set of reachable string suffixes, by
structural recursion on the pattern. -/

def charEqCI (cs : Bool) (a b : Char) : Bool := if cs then a == b else a.toUpper == b.toUpper

/-- Suffixes reachable by `.*` (stops at the first `\n`). -/
def starSuffixes : List Char → List (List Char)
  | [] => [[]]
  | c :: cs => (c :: cs) :: (if c = '\n' then [] else starSuffixes cs)
termination_by structural s => s

def likeStep (cs : Bool) (pc : Char) (s : List Char) : List (List Char) :=
  if pc = '%' then starSuffixes s
  else match s with
    | [] => []
    | c :: rest =>
      if pc = '_' then (if c = '\n' then [] else [rest])
      else if charEqCI cs c pc then [rest] else []

def likeRun (cs : Bool) : List Char → List (List Char) → List (List Char)
  | [], states => states
  | pc :: ps, states => likeRun cs ps (states.flatMap (likeStep cs pc)).eraseDups
termination_by structural p _ => p

def likeMatch (cs : Bool) (input pattern : String) : Bool :=
  (likeRun cs pattern.toList [input.toList]).any (fun r => r == [] || r == ['\n'])

/-! ### Number / date conversions -/

/-- `decimal.ToString(InvariantCulture)`. UNVERIFIED: .NET keeps the decimal scale (`1.50`);
the model prints the shortest exact expansion, truncated at 28 fractional digits.
The 28 bound limits formatter output only; it is not evaluator fuel. -/
def fracDigits : Nat → Nat → Nat → List Char
  | 0, _, _ => []
  | k + 1, r, d =>
    if r = 0 then []
    else Char.ofNat (48 + (r * 10) / d) :: fracDigits k ((r * 10) % d) d
termination_by structural k _ _ => k

def fmtDec (q : Dec) : String :=
  let n := q.num.natAbs
  let ip := toString (n / q.den)
  let fd := fracDigits 28 (n % q.den) q.den
  let body := if fd.isEmpty then ip else ip ++ "." ++ String.ofList fd
  if q.num < 0 then "-" ++ body else body

/-- `bool.ToString()` (Types/SimpraBool.cs:91). -/
def fmtBool (b : Bool) : String := if b then "True" else "False"

/-- UNVERIFIED (not modelled): `DateTime.ToString(InvariantCulture)`; the model prints ticks. -/
def fmtDate (t : Int) : String := toString t

def isNetWs (c : Char) : Bool := c = ' ' || (9 ≤ c.toNat && c.toNat ≤ 13)

def trimWs (cs : List Char) : List Char :=
  ((cs.dropWhile isNetWs).reverse.dropWhile isNetWs).reverse

def digitsVal (cs : List Char) : Nat := cs.foldl (fun a c => a * 10 + (c.toNat - 48)) 0

/-- `decimal.Parse(s, InvariantCulture)` with `NumberStyles.Number`: surrounding white space,
leading or trailing sign, thousands separators, one decimal point.
UNVERIFIED: separator placement rules (the model accepts `,` anywhere after the first digit of
the integer part); excess-precision rounding is not modelled. -/
def parseNumber (s : String) : Option Dec := do
  let cs := trimWs s.toList
  let (neg, cs) : Bool × List Char := match cs with
    | '-' :: r => (true, r)
    | '+' :: r => (false, r)
    | _ => match cs.reverse with
      | '-' :: r => (true, r.reverse)
      | '+' :: r => (false, r.reverse)
      | _ => (false, cs)
  let intPart := cs.takeWhile (fun c => c.isDigit || c == ',')
  let rest := cs.drop intPart.length
  let (fracPart, rest2) : List Char × List Char := match rest with
    | '.' :: r => (r.takeWhile Char.isDigit, r.drop (r.takeWhile Char.isDigit).length)
    | r => ([], r)
  if !rest2.isEmpty then none
  let intDigits := intPart.filter Char.isDigit
  if intDigits.length + fracPart.length = 0 then none
  if intPart.head? == some ',' then none
  let q := Dec.ofFrac (digitsVal (intDigits ++ fracPart) : Int) (10 ^ fracPart.length)
  pure (if neg then q.neg else q)

def isLeap (y : Nat) : Bool := (y % 4 == 0 && y % 100 != 0) || y % 400 == 0

def daysInMonth (y m : Nat) : Nat :=
  match m with
  | 1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
  | 4 | 6 | 9 | 11 => 30
  | 2 => if isLeap y then 29 else 28
  | _ => 0

/-- Days from 0001-01-01 to `y-m-d` (proleptic Gregorian, as `DateTime`). -/
def daysFromCivil (y m d : Nat) : Nat :=
  let y1 := y - 1
  let before := y1 * 365 + y1 / 4 - y1 / 100 + y1 / 400
  let monthDays := ((List.range (m - 1)).map (fun i => daysInMonth y (i + 1))).foldl (· + ·) 0
  before + monthDays + (d - 1)

def ticksPerSecond : Nat := 10000000

/-- `DateTime.Parse(s, InvariantCulture)` (InternalLanguageFunctions.cs:37, SimpraDate.cs:33),
restricted to `yyyy-MM-dd` optionally followed by `T`/space and `HH:mm:ss`; result in ticks.
Confirmed shape: OperatorTests.cs:359-416, BuiltInFunctionsTests.cs:285-286.
UNVERIFIED: every other format .NET accepts is a `FormatException` (`.unlisted "FormatException"`)
in the model. -/
def parseDate (s : String) : Option Int :=
  let num (cs : List Char) : Option Nat :=
    if !cs.isEmpty && cs.all Char.isDigit then some (digitsVal cs) else none
  let cs := trimWs s.toList
  let datePart := cs.take 10
  let timePart := cs.drop 10
  match datePart with
  | [y1, y2, y3, y4, '-', m1, m2, '-', d1, d2] => do
    let y ← num [y1, y2, y3, y4]
    let m ← num [m1, m2]
    let d ← num [d1, d2]
    if y < 1 || m < 1 || m > 12 || d < 1 || d > daysInMonth y m then none
    let secs ← match timePart with
      | [] => some 0
      | [sep, h1, h2, ':', n1, n2, ':', s1, s2] => do
        if sep != 'T' && sep != ' ' then none
        let hh ← num [h1, h2]
        let mm ← num [n1, n2]
        let ss ← num [s1, s2]
        if hh > 23 || mm > 59 || ss > 59 then none
        some (hh * 3600 + mm * 60 + ss)
      | _ => none
    some (((daysFromCivil y m d * 86400 + secs) * ticksPerSecond : Nat) : Int)
  | _ => none

/-! ### `substring` (Types/SimpraString.cs:66-88), Int32 arithmetic unchecked -/

def substringImpl (s : String) (index count : Dec) : Except Err String := do
  let l : Int := s.length
  let i ← toInt32 index
  let n ← toInt32 count
  -- 64-bit arithmetic in C# (F17 fixed): `start + len` no longer wraps, so the result is clamped.
  let start0 := i - 1
  let start := if start0 < 0 then 0 else start0
  let len0 := if n < 0 then 0 else n
  if start ≥ l || len0 = 0 then return ""
  let len := if start + len0 ≥ l then l - start else len0
  pure (String.ofList ((s.toList.drop start.toNat).take len.toNat))

end Simpra
