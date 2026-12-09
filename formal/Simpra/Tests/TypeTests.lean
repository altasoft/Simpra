import Simpra.Eval

open Simpra

/-!
Guards for the static typecheck (`Simpra/Eval/Typecheck.lean`). "Ground truth" lines were
obtained by running the real C# library; "by reading" lines follow the C# source and are
listed in the Task 4a report.
-/
namespace Simpra.TypeTests

abbrev Res := Except Err (Option Value × State)

def immut : Opts := { caseSensitive := true, mutability := .immutable }
def defMut : Opts := { caseSensitive := true, mutability := .defaultMutable }

/-- Root class `Model`: Amount num, Values list num, Name str, Flag bool, Child (class Item),
Items list Item, D Dictionary<string, string>. Class `Item`: Name str. -/
def tSchema : Schema where
  root := "Model"
  props := fun c p =>
    if c = "Model" then
      if p = "Amount" then some .num
      else if p = "Values" then some (.list .num)
      else if p = "Name" then some .str
      else if p = "Flag" then some .bool
      else if p = "Child" then some (.obj "Item")
      else if p = "NullChild" then some (.obj "Item")
      else if p = "Items" then some (.list (.obj "Item"))
      else if p = "D" then some (.dict .str false)
      else if p = "NullStr" then some .str
      else none
    else if c = "Item" then
      if p = "Name" then some .str else none
    else none

def tHeap : Heap where
  lists := fun r => if r = 0 then [.num (some 1), .num (some 2), .num (some 3)]
    else if r = 1 then [.obj (some 1)] else []
  objs := fun o p =>
    if o = 0 then
      if p = "Amount" then some (.num (some 50))
      else if p = "Values" then some (.list (some 0))
      else if p = "Name" then some (.str (some "n"))
      else if p = "Flag" then some (.bool (some true))
      else if p = "Child" then some (.obj (some 1))
      else if p = "NullChild" then some (.obj none)
      else if p = "Items" then some (.list (some 1))
      else if p = "D" then some (.obj (some 2))
      else if p = "NullStr" then some (.str none)
      else none
    else if o = 1 then (if p = "Name" then some (.str (some "c")) else none)
    else if o = 2 then (if p = "a" then some (.str (some "x")) else none)
    else none
  next := 2

/-- Host with no functions at all: every call that is not a built-in is unresolved. -/
def noFns : Host := { Host.sample with fnSig := fun _ _ => none }

def go (o : Opts) (ss : List Stmt) : Res := run noFns tSchema o tHeap (.block ss)
def goI (ss : List Stmt) : Res := go immut ss
def goE (e : Expr) : Res := run noFns tSchema immut tHeap (.expr e)
def tc (ss : List Stmt) : Except Err (List (String × Ty)) := typecheck noFns tSchema immut (.block ss)
def tcE (e : Expr) : Except Err (List (String × Ty)) := typecheck noFns tSchema immut (.expr e)
/-- The evaluator alone (no static phase), as Task 3 left it. -/
def evI (ss : List Stmt) : Res := evalProgram noFns immut tHeap (.block ss)

def errOf (r : Res) : Option Err :=
  match r with
  | .error e => some e
  | .ok _ => none
def tcErr {α} (r : Except Err α) : Option Err :=
  match r with
  | .error e => some e
  | .ok _ => none
def tcOk {α} (r : Except Err α) : Bool :=
  match r with
  | .ok _ => true
  | .error _ => false
def isCompile (e : Option Err) : Bool :=
  match e with
  | some (.compile _) => true
  | _ => false
def retVal (r : Res) : Option Value :=
  match r with
  | .ok (v, _) => v
  | .error _ => none

def ioe : Option Err := some (.reject "InvalidOperationException")
def argEx : Option Err := some (.reject "ArgumentException")
def num (n : Nat) : Value := .num (some (Dec.ofNat n))
def bool (b : Bool) : Value := .bool (some b)
def str (s : String) : Value := .str (some s)
/-- `1 is 1`: a raw .NET `bool`. -/
def rtrue : Expr := .binary .is (.num 1) (.num 1)

-- ── Ground truth: whole program rejected at compile time, even when unreached ──
-- if false then let y = not 5 end; return 1  →  InvalidOperationException
#guard errOf (goI [.ifElse [(.bool false, [.letDecl "y" (.unary .not (.num 5))])] none, .ret (.num 1)]) == ioe
-- …while the evaluator alone (no static phase) never reaches it and returns 1
#guard retVal (evI [.ifElse [(.bool false, [.letDecl "y" (.unary .not (.num 5))])] none, .ret (.num 1)])
  == some (num 1)
-- not 5, -'a', 'a' and true, if 'a' then, [1,'a']: InvalidOperationException, reached or not
#guard errOf (goI [.ret (.unary .not (.num 5))]) == ioe
#guard errOf (goI [.ret (.num 1), .ret (.unary .not (.num 5))]) == ioe
#guard errOf (goI [.ret (.unary .neg (.str "a"))]) == ioe
#guard errOf (goI [.ret (.num 1), .ret (.unary .neg (.str "a"))]) == ioe
#guard errOf (goI [.ret (.and (.str "a") (.bool true))]) == ioe
#guard errOf (goI [.ret (.num 1), .ret (.and (.str "a") (.bool true))]) == ioe
#guard errOf (goI [.ifElse [(.str "a", [.ret (.num 1)])] none]) == ioe
#guard errOf (goI [.ret (.num 1), .ifElse [(.str "a", [.ret (.num 1)])] none]) == ioe
#guard errOf (goI [.ret (.list [.num 1, .str "a"])]) == ioe
#guard errOf (goI [.ret (.num 1), .ret (.list [.num 1, .str "a"])]) == ioe
-- let x = 'a'; return x > 'b' and < 'c'  →  InvalidOperationException
#guard errOf (goI [.letDecl "x" (.str "a"), .ret (.chained (.var "x") .gt (.str "b") .and .lt (.str "c"))]) == ioe
#guard errOf (goI [.letDecl "x" (.str "a"), .ifElse [(.bool false,
  [.ret (.chained (.var "x") .gt (.str "b") .and .lt (.str "c"))])] none, .ret (.num 1)]) == ioe
-- let x = 1; x = 'a'  →  InvalidOperationException (also inside an untaken branch)
#guard errOf (goI [.letDecl "x" (.num 1), .assign (.var "x") (.str "a")]) == ioe
#guard errOf (goI [.letDecl "x" (.num 1), .ifElse [(.bool false, [.assign (.var "x") (.str "a")])] none,
  .ret (.var "x")]) == ioe
-- 'a' < 1  →  SimpraException
#guard isCompile (errOf (goI [.ret (.cmp .lt (.str "a") (.num 1))]))
#guard isCompile (errOf (goI [.ret (.num 1), .ret (.cmp .lt (.str "a") (.num 1))]))
-- Upper(1) = 2 with no function `Upper`  →  SimpraException (the call is resolved first)
#guard isCompile (errOf (goI [.assign (.call "Upper" [.num 1]) (.num 2)]))
-- when true then 1 else 'a' end  →  ArgumentException ("Argument types do not match")
#guard errOf (goE (.when [(.bool true, .num 1)] (.str "a"))) == argEx
#guard errOf (goI [.ret (.num 1), .ret (.when [(.bool true, .num 1)] (.str "a"))]) == argEx
#guard errOf (goI [.ifElse [(.bool false, [.ret (.when [(.bool true, .num 1)] (.str "a"))])] none,
  .ret (.num 1)]) == argEx
-- D['a'] = 'x' on a Dictionary property  →  ArgumentException
#guard errOf (go defMut [.assign (.index (.var "D") (.str "a")) (.str "x")]) == argEx
-- empty blocks are fine: if true then else end; return 1
#guard retVal (goI [.ifElse [(.bool true, [])] (some []), .ret (.num 1)]) == some (num 1)
-- typecheck alone reports the same errors
#guard tcErr (tc [.ifElse [(.bool false, [.letDecl "y" (.unary .not (.num 5))])] none, .ret (.num 1)]) == ioe
#guard tcErr (tcE (.when [(.bool true, .num 1)] (.str "a"))) == argEx

-- ── Same Err as the evaluator when the reject is reached ──
#guard errOf (goI [.ret (.unary .not (.num 5))]) == errOf (evI [.ret (.unary .not (.num 5))])
#guard errOf (goI [.ret (.list [.num 1, .str "a"])]) == errOf (evI [.ret (.list [.num 1, .str "a"])])
#guard errOf (goI [.letDecl "x" (.num 1), .assign (.var "x") (.str "a")])
  == errOf (evI [.letDecl "x" (.num 1), .assign (.var "x") (.str "a")])
#guard isCompile (errOf (evI [.ret (.cmp .lt (.str "a") (.num 1))]))

-- ── One pass in C# visit order: the first reject wins ──
-- let y = not 5; return nope  →  InvalidOperationException (not "identifier not found")
#guard errOf (goI [.letDecl "y" (.unary .not (.num 5)), .ret (.var "nope")]) == ioe
-- return nope; let y = not 5  →  SimpraException
#guard isCompile (errOf (goI [.ret (.var "nope"), .letDecl "y" (.unary .not (.num 5))]))
-- `when c0 then t0 when c1 then t1 else e end` visits c0, t0, e, then c1, t1 (by reading,
-- SimpraParserVisitor.cs:334-366): the reject in `e` wins over the one in t1.
#guard isCompile (errOf (goE (.when [(.bool true, .num 1), (.bool true, .unary .not (.num 5))] (.var "nope"))))
-- a bad first condition is converted after the whole `if` was visited (cs:410): the later
-- SimpraException in the else-block wins
#guard isCompile (errOf (goI [.ifElse [(.str "a", [.ret (.num 1)])] (some [.ret (.var "nope")])]))
-- mutability is still checked in visit order
#guard isCompile (errOf (goI [.assign (.var "Amount") (.num 1)]))
#guard isCompile (errOf (goI [.ifElse [(.bool false, [.assign (.var "Amount") (.num 1)])] none]))

-- ── Raw `bool` vs `SimpraBool` (by reading) ──
-- `is` has type raw bool; System.Boolean has no op_Equality → SimpraException
#guard isCompile (errOf (goE (.binary .is rtrue (.bool true))))
-- SimpraBool == bool exists (SimpraBool.cs:188)
#guard retVal (goE (.binary .is (.bool true) rtrue)) == some (bool true)
-- `in` returns SimpraBool, `is` returns raw bool: `when` arms must agree → ArgumentException
#guard errOf (goE (.when [(.bool true, rtrue)] (.bool false))) == argEx
#guard retVal (goE (.when [(.bool true, .binary .in_ (.num 1) (.var "Values"))] (.bool false))) == some (bool true)
-- raw bool has no op_Addition → SimpraException; SimpraBool + raw bool also has none
#guard isCompile (errOf (goE (.binary .add rtrue (.bool true))))
#guard isCompile (errOf (goE (.binary .add (.bool true) rtrue)))
-- `not` keeps the kind of bool
#guard retVal (goE (.when [(.bool true, .unary .not rtrue)] (.binary .is (.num 1) (.num 2)))) == some (bool false)
-- [true, 1 is 1]: the raw bool element is converted to SimpraBool; [1 is 1, true] is rejected
#guard tcOk (tcE (.list [.bool true, rtrue]))
#guard tcErr (tcE (.list [rtrue, .bool true])) == ioe

-- ── Operators look up the LEFT operand's type ──
#guard retVal (goE (.binary .add (.str "a") (.num 1))) == some (str "a1")
#guard isCompile (errOf (goE (.binary .add (.num 1) (.str "a"))))
#guard isCompile (errOf (goE (.binary .sub (.str "a") (.str "b"))))
#guard isCompile (errOf (goE (.binary .idiv (.str "a") (.str "b"))))
#guard isCompile (errOf (goE (.binary .in_ (.str "a") (.var "Values"))))
#guard isCompile (errOf (goE (.binary .min (.var "Values") (.var "Values"))))
#guard isCompile (errOf (goE (.cmp .lt (.var "Child") (.var "Child"))))

-- ── Block / if result types (by reading: Expression.Condition, cs:379-411) ──
-- then-block ends with an assignment (num), else-block with return (void) → ArgumentException
#guard errOf (goI [.letDecl "x" (.num 1), .ifElse [(.bool true, [.assign (.var "x") (.num 2)])]
  (some [.ret (.num 3)])]) == argEx
-- both arms end with return: fine
#guard retVal (goI [.ifElse [(.bool true, [.ret (.num 2)])] (some [.ret (.num 3)])]) == some (num 2)
-- no else: `Expression.Default(blockTrue.Type)`, any then-block type is fine
#guard retVal (goI [.letDecl "x" (.num 1), .ifElse [(.bool true, [.assign (.var "x") (.num 2)])] none,
  .ret (.var "x")]) == some (num 2)
-- `else if` arm must match the first block's type even without `else`
#guard errOf (goI [.letDecl "x" (.num 1), .ifElse [(.bool false, [.assign (.var "x") (.num 2)]),
  (.bool true, [.ret (.num 5)])] none]) == argEx
-- a model-property assignment has the raw .NET property type, not SimpraNumber
#guard errOf (go defMut [.letDecl "x" (.num 1), .ifElse [(.bool true, [.assign (.var "Amount") (.num 2)])]
  (some [.assign (.var "x") (.num 3)])]) == argEx
#guard tcOk (typecheck noFns tSchema defMut (.block [.ifElse [(.bool true, [.assign (.var "Amount") (.num 2)])]
  (some [.assign (.var "Amount") (.num 3)])]))
-- `$case_sensitive` assigns a raw bool; `$mutable` is void
#guard errOf (goI [.ifElse [(.bool true, [.directive .caseSensitive true])] (some [.ret (.num 1)])]) == argEx

-- ── Members, indexing, calls ──
#guard retVal (goE (.member (.var "Child") "Name")) == some (str "c")
#guard errOf (goE (.member (.var "Child") "Nope")) == argEx
#guard errOf (goE (.member (.var "Amount") "Nope")) == argEx
#guard retVal (goE (.member (.index (.var "Items") (.num 1)) "Name")) == some (str "c")
#guard isCompile (errOf (goE (.index (.str "abc") (.num 1))))
#guard errOf (goE (.index (.var "Values") (.str "a"))) == ioe
#guard errOf (goE (.index (.var "Child") (.num 1))) == ioe
#guard tcOk (tcE (.index (.var "D") (.str "a")))
#guard errOf (goE (.index (.var "D") (.num 1))) == ioe
#guard retVal (goE (.call "length" [.var "Values"])) == some (num 3)
-- a built-in name without a matching overload goes to the host functions → unresolved here
#guard isCompile (errOf (goE (.call "length" [.num 1])))
#guard isCompile (errOf (goE (.call "Upper" [.str "a"])))
-- …and resolves when the host declares it
#guard tcOk (typecheck { Host.sample with fnSig := fun f ts => if f = "Upper" && ts == [Ty.str] then some .str else none }
  tSchema immut (.expr (.call "Upper" [.str "a"])))

-- ── Well-typed programs run ──
#guard retVal (goI [.letDecl "x" (.num 10), .compound (.var "x") .add (.num 5), .ret (.var "x")]) == some (num 15)
#guard retVal (goI [.letDecl "l" (.var "Values"), .compound (.var "l") .add (.num 4),
  .ret (.call "length" [.var "l"])]) == some (num 4)
#guard retVal (goI [.ret (.when [(.cmp .gt (.var "Amount") (.num 10), .str "big")] (.str "small"))])
  == some (str "big")
#guard retVal (goI [.ret (.and (.var "Flag") (.binary .like (.var "Name") (.str "n%")))]) == some (bool true)
#guard retVal (go defMut [.assign (.member (.var "Child") "Name") (.str "z"), .ret (.member (.var "Child") "Name")])
  == some (str "z")
#guard retVal (goI [.ifElse [(.bool false, [.ret (.num 1)]), (.bool true, [.ret (.num 2)])] (some [.ret (.num 3)])])
  == some (num 2)
#guard (match tc [.letDecl "x" (.num 1), .letDecl "s" (.str "a"), .letDecl "b" rtrue] with
  | .ok vs => vs == [("b", .rbool), ("s", .str), ("x", .num)]
  | .error _ => false)

-- ── Declared variables start as their type's missing value (C# `default(T)`) ──
-- `if false then let a = 1 end; return a + a` → 0 (the evaluator alone gives a type error on
-- the untyped `.obj none`)
#guard retVal (goI [.ifElse [(.bool false, [.letDecl "a" (.num 1)])] none,
  .ret (.binary .add (.var "a") (.var "a"))]) == some (num 0)
#guard isCompile (errOf (evI [.ifElse [(.bool false, [.letDecl "a" (.num 1)])] none,
  .ret (.binary .add (.var "a") (.var "a"))]))

-- ── Controller runs of the real library (DefaultMutable) and evaluator agreement ──
-- Every program below that typechecks runs without a type error (`exprErr`/`typeErr`).
def goD (ss : List Stmt) : Res := go defMut ss
/-- True when `run` does not fail with a compile-time error (`.compile` or `.reject`);
run-time errors, `.unlisted` included, are fine. -/
def noTypeErr (r : Res) : Bool :=
  match r with
  | .error (.compile _) => false
  | .error (.reject _) => false
  | _ => true
-- `(1 is 1) < 5` → ArgumentException at compile time (`Boolean.CompareTo(Object)`)
#guard errOf (goD [.ret (.cmp .lt rtrue (.num 5))]) == argEx
#guard errOf (goD [.ret (.cmp .lt rtrue (.bool true))]) == argEx
#guard errOf (goD [.ret (.num 1), .ret (.cmp .lt rtrue (.num 5))]) == argEx
-- raw bool vs raw bool uses `CompareTo(Boolean)`: accepted (by reading)
#guard retVal (goE (.cmp .lt (.binary .is (.num 1) (.num 2)) rtrue)) == some (bool true)
-- `NullChild.Name is NullChild.Name` → True (typed missing string through a null object)
#guard retVal (goD [.ret (.binary .is (.member (.var "NullChild") "Name") (.member (.var "NullChild") "Name"))])
  == some (bool true)
#guard retVal (goE (.member (.var "NullChild") "Name")) == some (.str none)
-- `NullChild is NullChild` → SimpraException (no op_Equality on an interop object)
#guard isCompile (errOf (goD [.ret (.binary .is (.var "NullChild") (.var "NullChild"))]))
-- `Amount = true` (decimal) and `let x = 1; x = true` → InvalidOperationException
#guard errOf (goD [.assign (.var "Amount") (.bool true)]) == ioe
#guard errOf (goD [.letDecl "x" (.num 1), .assign (.var "x") (.bool true)]) == ioe
-- no number/bool conversion in either direction (UNVERIFIED for raw bool; see `convVar`)
#guard errOf (goD [.letDecl "b" rtrue, .assign (.var "b") (.num 5)]) == ioe
#guard errOf (goD [.assign (.var "Flag") (.num 1)]) == ioe
-- raw bool ↔ SimpraBool still converts (by reading), and the evaluator agrees
#guard retVal (goD [.letDecl "b" rtrue, .assign (.var "b") (.bool false), .ret (.var "b")]) == some (bool false)
#guard retVal (goD [.assign (.var "Flag") rtrue, .ret (.var "Flag")]) == some (bool true)
-- `l[true]` → InvalidOperationException; a raw-bool index is rejected the same way
#guard errOf (goD [.letDecl "l" (.list [.num 1]), .ret (.index (.var "l") (.bool true))]) == ioe
#guard errOf (goD [.ret (.index (.var "Values") rtrue)]) == ioe
-- Dictionary<string,string> D = {a: 'x'}: `D['a']` → 'x', `D['zz']` → missing string,
-- `D['a'] is 'x'` → True
#guard retVal (goD [.ret (.index (.var "D") (.str "a"))]) == some (str "x")
#guard retVal (goD [.ret (.index (.var "D") (.str "zz"))]) == some (.str none)
#guard retVal (goD [.ret (.binary .is (.index (.var "D") (.str "a")) (.str "x"))]) == some (bool true)
#guard retVal (goD [.ret (.call "length" [.index (.var "D") (.str "zz")])]) == some (num 0)
-- `[[1],[2]] + [[3]]` and `length([[1],[2]] + [[3]])` → SimpraException
def nested (ns : List Nat) : Expr := .list (ns.map fun n => .list [.num (Dec.ofNat n)])
#guard isCompile (errOf (goD [.ret (.binary .add (nested [1, 2]) (nested [3]))]))
#guard isCompile (errOf (goD [.ret (.call "length" [.binary .add (nested [1, 2]) (nested [3])])]))
-- `length(true)`, `round('a')` → SimpraException (no built-in overload, no host function)
#guard isCompile (errOf (goD [.ret (.call "length" [.bool true])]))
#guard isCompile (errOf (goD [.ret (.call "round" [.str "a"])]))
-- `length(NullChild.Name)` → 0
#guard retVal (goD [.ret (.call "length" [.member (.var "NullChild") "Name"])]) == some (num 0)
-- built-in vs host is decided by static types: `string(1 is 1)` is not the built-in
-- `string(SimpraBool)`; with a host declaring `string(bool)` the host is called
def strHost : Host := { Host.sample with fnSig := fun f ts => if f = "string" && ts == [Ty.rbool] then some .str else none }
#guard errOf (run strHost tSchema immut tHeap (.expr (.call "string" [rtrue]))) == some (.hostThrew "string")
#guard retVal (run strHost tSchema immut tHeap (.expr (.call "string" [.bool true]))) == some (str "True")
-- a null object next to a list stays a null element: `Items + NullChild` has 2 elements
def listOut (r : Res) : Option (List Value) :=
  match r with
  | .ok (some (.list (some ref)), st) => some (st.heap.lists ref)
  | _ => none
#guard listOut (goD [.ret (.binary .add (.var "Items") (.var "NullChild"))]) == some [.obj (some 1), .obj none]
#guard listOut (goD [.letDecl "l" (.var "Items"), .compound (.var "l") .add (.var "NullChild"), .ret (.var "l")])
  == some [.obj (some 1), .obj none]
#guard noTypeErr (goD [.letDecl "l" (.binary .add (.var "Items") (.var "NullChild")),
  .compound (.var "l") .add (.var "NullChild")])
-- out-of-range read on an empty list has the element type's missing value
#guard retVal (goD [.ret (.member (.index (.binary .sub (.var "Items") (.var "Items")) (.num 1)) "Name")])
  == some (.str none)
-- a variable declared in an unreached branch reads as its typed default
#guard retVal (goD [.ifElse [(.bool false, [.letDecl "s" (.str "a")])] none,
  .ret (.binary .is (.var "s") (.var "s"))]) == some (bool true)

-- ── Run-time errors (controller runs; F15–F21 fixed: they were raw .NET exceptions) ──
def scr (m : String) : Option Err := some (.script m)
-- `let a = [1]; let b = a / a; return 1` → run-time SimpraException; unreached → 1
#guard errOf (goI [.letDecl "a" (.list [.num 1]), .letDecl "b" (.binary .div (.var "a") (.var "a")), .ret (.num 1)])
  == scr "Lists cannot be divided"
#guard retVal (goI [.ifElse [(.bool false, [.letDecl "a" (.list [.num 1]),
  .letDecl "b" (.binary .div (.var "a") (.var "a"))])] none, .ret (.num 1)]) == some (num 1)
#guard noTypeErr (goI [.ret (.binary .div (.var "Values") (.var "Values"))])
#guard errOf (goI [.ret (.binary .div (.var "Values") (.var "Values"))]) == scr "Lists cannot be divided"
-- round(1.5, 100), round(1.5, -1) → SimpraException
#guard errOf (goE (.call "round" [.num (Dec.ofFrac 3 2), .num 100])) == scr "round: the number of decimal places must be between 0 and 28"
#guard errOf (goE (.call "round" [.num (Dec.ofFrac 3 2), .unary .neg (.num 1)])) == scr "round: the number of decimal places must be between 0 and 28"
-- number('abc'), date('x') → SimpraException
#guard errOf (goE (.call "number" [.str "abc"])) == scr "number: 'abc' is not a number"
#guard errOf (goE (.call "date" [.str "x"])) == scr "date: 'x' is not a date"
-- D[NullStr] → missing value
#guard errOf (goE (.index (.var "D") (.var "NullStr"))) == none
-- 'abc' matches '[' → SimpraException (the host regex reports it); null operand → False
def rxHost : Host := { noFns with regex := fun _ p _ => if p = "[" then .error (.script "invalid pattern") else .ok true }
#guard errOf (run rxHost tSchema immut tHeap (.expr (.binary .matches (.str "abc") (.str "[")))) == scr "invalid pattern"
#guard retVal (run rxHost tSchema immut tHeap (.expr (.binary .matches (.var "NullStr") (.str "a")))) == some (bool false)
#guard retVal (run rxHost tSchema immut tHeap (.expr (.binary .matches (.str "a") (.var "NullStr")))) == some (bool false)
#guard retVal (goE (.binary .like (.var "NullStr") (.str "%"))) == some (bool false)
#guard retVal (goE (.binary .like (.str "a") (.var "NullStr"))) == some (bool false)
-- substring('abc',0) → 'a'; ('abc',5) → ''; ('abc',2,99) → 'bc'; ('abc',-1,1) → 'a'
#guard retVal (goE (.call "substring" [.str "abc", .num 0])) == some (str "a")
#guard retVal (goE (.call "substring" [.str "abc", .num 5])) == some (str "")
#guard retVal (goE (.call "substring" [.str "abc", .num 2, .num 99])) == some (str "bc")
#guard retVal (goE (.call "substring" [.str "abc", .unary .neg (.num 1), .num 1])) == some (str "a")
-- a = [10, 20]: a[0.5] → out of range (missing, reads as 0); a[1.9] → 10; a[-0.5] → out of range
def a1020 : Expr := .list [.num 10, .num 20]
#guard retVal (goE (.index a1020 (.num (Dec.ofFrac 1 2)))) == some (.num none)
#guard retVal (goE (.index a1020 (.num (Dec.ofFrac 19 10)))) == some (num 10)
#guard retVal (goE (.index a1020 (.unary .neg (.num (Dec.ofFrac 1 2))))) == some (.num none)
-- `1 += 2; return 1` → 1
#guard retVal (goI [.compound (.num 1) .add (.num 2), .ret (.num 1)]) == some (num 1)

end Simpra.TypeTests
