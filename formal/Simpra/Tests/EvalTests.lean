import Simpra.Eval

open Simpra

namespace Simpra.EvalTests

abbrev Res := Except Err (Option Value × State)

def immut : Opts := { caseSensitive := true, mutability := .immutable }
def defImmut : Opts := { caseSensitive := true, mutability := .defaultImmutable }
def defMut : Opts := { caseSensitive := true, mutability := .defaultMutable }
def ignoreCase : Opts := { caseSensitive := false, mutability := .immutable }

def go (o : Opts) (p : Program) : Res := run Host.sample o Heap.sample p
def goB (o : Opts) (ss : List Stmt) : Res := go o (.block ss)
def goE (e : Expr) : Res := go immut (.expr e)

def retVal (r : Res) : Option Value :=
  match r with
  | .ok (v, _) => v
  | .error _ => none

def traceOf (r : Res) : Trace :=
  match r with
  | .ok (_, st) => st.trace
  | .error _ => []

def isCompile (r : Res) : Bool :=
  match r with
  | .error (.compile _) => true
  | _ => false

def errOf (r : Res) : Option Err :=
  match r with
  | .error e => some e
  | .ok _ => none

def num (n : Nat) : Value := .num (some (Dec.ofNat n))
def bool (b : Bool) : Value := .bool (some b)
def str (s : String) : Value := .str (some s)
def nums (ns : List Nat) : Expr := .list (ns.map fun n => .num (Dec.ofNat n))

/-- The decimal a numeric result coerces to (missing → 0, as `SimpraNumber.Value`). -/
def numValue (r : Res) : Option Dec :=
  match retVal r with
  | some (.num v) => some (v.getD 0)
  | _ => none

-- ── Brief guards ──
-- let x = 10; x += 5; return x
#guard retVal (goB immut [.letDecl "x" (.num 10), .compound (.var "x") .add (.num 5), .ret (.var "x")])
  == some (num 15)
-- list index: 1-based; 0 and past-the-end give the element type's NoValue (SimpraList.cs:29),
-- which coerces to 0.
#guard retVal (goE (.index (nums [10, 20, 30]) (.num 1))) == some (num 10)
#guard retVal (goE (.index (nums [10, 20, 30]) (.num 0))) == some (.num none)
#guard numValue (goE (.index (nums [10, 20, 30]) (.num 0))) == some 0
#guard retVal (goE (.index (nums [10, 20, 30]) (.num 4))) == some (.num none)
#guard numValue (goE (.index (nums [10, 20, 30]) (.num 4))) == some 0
-- aliasing: let l = Values; l += 4; return length(Values)
def aliasProg : List Stmt :=
  [.letDecl "l" (.var "Values"), .compound (.var "l") .add (.num 4), .ret (.call "length" [.var "Values"])]
#guard retVal (goB immut aliasProg) == some (num 4)
#guard (traceOf (goB immut aliasProg)).contains (.writeList 0)
-- Amount = 1 under immutable
#guard isCompile (goB immut [.assign (.var "Amount") (.num 1)])
-- when false then 1 else 2 end
#guard retVal (goE (.when [(.bool false, .num 1)] (.num 2))) == some (num 2)
-- 10 // 3, 50%
#guard retVal (goE (.binary .idiv (.num 10) (.num 3))) == some (num 3)
#guard retVal (goE (.percent (.num 50))) == some (.num (some (Dec.ofFrac 1 2)))

-- ── Mutability / directives ──
#guard isCompile (goB immut [.directive .mutable true])
#guard retVal (goB defImmut [.directive .mutable true, .assign (.var "Amount") (.num 1), .ret (.var "Amount")])
  == some (num 1)
#guard (traceOf (goB defImmut [.directive .mutable true, .assign (.var "Amount") (.num 1)])).contains
  (.writeProp 0 "Amount")
#guard isCompile (goB defImmut [.assign (.var "Amount") (.num 1)])
#guard retVal (goB defMut [.assign (.var "Amount") (.num 7), .ret (.var "Amount")]) == some (num 7)
#guard isCompile (goB defMut [.directive .mutable false, .assign (.var "Amount") (.num 1)])
-- compile-time check ignores control flow: unreachable write after return still rejected
#guard isCompile (goB immut [.ret (.num 1), .assign (.var "Amount") (.num 2)])
#guard isCompile (goB immut [.ifElse [(.bool false, [.assign (.var "Amount") (.num 2)])] none])
-- $mutable on in an untaken branch still flips the compile-time flag (textual order)
#guard retVal (goB defImmut [.ifElse [(.bool false, [.directive .mutable true])] none,
  .assign (.var "Amount") (.num 3), .ret (.var "Amount")]) == some (num 3)
-- C# visits: then-block, else-block, then `else if` arms (reverse) — cs:379-411
#guard isCompile (goB defImmut [.ifElse [(.bool true, [.assign (.var "Amount") (.num 1)])]
  (some [.directive .mutable true])])
#guard retVal (goB defImmut [.ifElse [(.bool false, [.ret (.num 0)]),
  (.bool true, [.assign (.var "Amount") (.num 4), .ret (.var "Amount")])]
  (some [.directive .mutable true])]) == some (num 4)
-- index assignment is not checked (assign.cs:11): G2 hole, writes list 0
#guard retVal (goB immut [.assign (.index (.var "Values") (.num 1)) (.num 9), .ret (.index (.var "Values") (.num 1))])
  == some (num 9)
#guard (traceOf (goB immut [.assign (.index (.var "Values") (.num 1)) (.num 9)])).contains (.writeList 0)
-- compound on a scalar model property mutates a temporary: no heap write
#guard retVal (goB immut [.compound (.var "Amount") .add (.num 5), .ret (.var "Amount")]) == some (num 50)

-- ── Scoping ──
#guard isCompile (goB immut [.letDecl "x" (.num 1), .letDecl "x" (.num 2)])
#guard isCompile (goB immut [.letDecl "Amount" (.num 1)])
#guard isCompile (goB immut [.ret (.var "nope")])
#guard isCompile (goB immut [.letDecl "x" (.var "x")])
-- local list aliasing is real in C# (struct copies share one List<T>)
#guard retVal (goB immut [.letDecl "a" (nums [1, 2]), .letDecl "b" (.var "a"),
  .compound (.var "b") .add (.num 3), .ret (.call "length" [.var "a"])]) == some (num 3)
-- block without return yields no value
#guard retVal (goB immut [.letDecl "x" (.num 1)]) == none
#guard (match goB immut [.letDecl "x" (.num 1)] with | .ok (none, _) => true | _ => false)

-- ── Control flow ──
#guard retVal (goB immut [.ret (.num 1), .ret (.num 2)]) == some (num 1)
#guard retVal (goB immut [.ifElse [(.bool false, [.ret (.num 1)]), (.bool true, [.ret (.num 2)])]
  (some [.ret (.num 3)])]) == some (num 2)
#guard retVal (goB immut [.ifElse [(.bool false, [.ret (.num 1)])] (some [.ret (.num 3)])]) == some (num 3)
#guard retVal (goB immut [.ifElse [(.bool true, [.ret (.num 1)])] none, .ret (.num 5)]) == some (num 1)
#guard retVal (goE (.when [(.bool false, .num 1), (.num 2, .num 7)] (.num 2))) == some (num 7)

-- ── Operators ──
#guard retVal (goE (.binary .add (.num 1) (.num 2))) == some (num 3)
#guard errOf (goE (.binary .div (.num 1) (.num 0))) == some .divByZero
#guard errOf (goE (.binary .mul (.num (Dec.ofNat Dec.maxAbs)) (.num 2))) == some .overflow
#guard retVal (goE (.binary .is (.str "abc") (.str "ABC"))) == some (bool false)
#guard retVal (go ignoreCase (.expr (.binary .is (.str "abc") (.str "ABC")))) == some (bool true)
#guard retVal (goB immut [.directive .caseSensitive false, .ret (.binary .is (.str "abc") (.str "ABC"))])
  == some (bool true)
-- `in` is ordinal regardless of $case_sensitive (SimpraList.cs:90)
#guard retVal (go ignoreCase (.expr (.binary .in_ (.str "a") (.list [.str "A"])))) == some (bool false)
#guard retVal (goE (.binary .in_ (.num 2) (.var "Values"))) == some (bool true)
#guard retVal (goE (.binary .notIn (.num 5) (.var "Values"))) == some (bool true)
#guard retVal (goE (.binary .anyIn (nums [5, 3]) (.var "Values"))) == some (bool true)
#guard retVal (goE (.binary .allIn (nums [5, 3]) (.var "Values"))) == some (bool false)
#guard retVal (goE (.binary .allNotIn (nums [5, 3]) (.var "Values"))) == some (bool true)
#guard retVal (goE (.binary .like (.str "hello") (.str "h%l_o"))) == some (bool true)
#guard retVal (goE (.binary .like (.str "hello") (.str "h_o"))) == some (bool false)
#guard retVal (go ignoreCase (.expr (.binary .like (.str "HELLO") (.str "h%")))) == some (bool true)
#guard retVal (goE (.binary .matches (.str "a") (.str "a"))) == some (bool false)
#guard (traceOf (goE (.binary .matches (.str "a") (.str "a")))).contains .regexCall
#guard retVal (goE (.binary .min (.num 3) (.num 2))) == some (num 2)
#guard retVal (goE (.cmp .lt (.num 1) (.num 2))) == some (bool true)
-- chained: 5 > 1 and < 10 (connective ignored, always AND — binary.cs HandleChainedComparison)
#guard retVal (goE (.chained (.num 5) .gt (.num 1) .and .lt (.num 10))) == some (bool true)
#guard retVal (goE (.chained (.num 5) .gt (.num 1) .or .lt (.num 3))) == some (bool false)
#guard retVal (goE (.and (.bool true) (.unary .not (.bool false)))) == some (bool true)
#guard retVal (goE (.unary .neg (.num 4))) == some (.num (some (Dec.ofInt (-4))))
#guard retVal (goE (.binary .add (.str "a") (.num 1))) == some (str "a1")

-- ── Missing values ──
def missingHeap : Heap :=
  { Heap.sample with
    objs := fun o p =>
      if o = 0 && p = "Name" then some (.str none)
      else if o = 0 && p = "N" then some (.num none)
      else if o = 0 && p = "Transfer" then some (.obj none)
      else Heap.sample.objs o p }
def goM (e : Expr) : Res := run Host.sample immut missingHeap (.expr e)
#guard retVal (goM (.hasValue (.var "Name"))) == some (bool false)
#guard retVal (goM (.hasValue (.var "Amount"))) == some (bool true)
#guard retVal (goM (.binary .add (.var "N") (.num 1))) == some (num 1)
#guard retVal (goM (.binary .is (.var "Name") (.str "Test"))) == some (bool false)
#guard retVal (goM (.binary .is (.member (.var "Transfer") "Currency") (.str "USD"))) == some (bool false)
#guard retVal (goM (.hasValue (.var "Transfer"))) == some (bool false)
#guard retVal (goM (.binary .like (.var "Name") (.str "%"))) == some (bool false)
#guard retVal (goM (.call "round" [.var "N"])) == some (.num none)
#guard retVal (goM (.call "length" [.var "Name"])) == some (num 0)
#guard errOf (goM (.binary .div (.num 1) (.var "N"))) == some .divByZero

-- ── Built-ins ──
#guard retVal (goE (.call "length" [.str "abc"])) == some (num 3)
#guard retVal (goE (.call "sum" [.var "Values"])) == some (num 6)
#guard retVal (goE (.call "round" [.num (Dec.ofFrac 5 2)])) == some (num 2)
#guard retVal (goE (.call "round" [.num (Dec.ofFrac 1234 1000), .num 2])) == some (.num (some (Dec.ofFrac 123 100)))
#guard retVal (goE (.call "abs" [.unary .neg (.num 3)])) == some (num 3)
#guard retVal (goE (.call "substring" [.str "hello", .num 2, .num 3])) == some (str "ell")
#guard retVal (goE (.call "substring" [.str "hello", .num 0, .num 99])) == some (str "hello")
#guard retVal (goE (.call "number" [.str " 1,234.5 "])) == some (.num (some (Dec.ofFrac 2469 2)))
#guard errOf (goE (.call "number" [.str "abc"])) == some (.badConversion "number")
#guard retVal (goE (.call "string" [.num (Dec.ofFrac 3 2)])) == some (str "1.5")
#guard retVal (goE (.call "string" [.bool true])) == some (str "True")
-- unknown function goes to the host; Host.sample throws
#guard errOf (goE (.call "foo" [])) == some (.hostThrew "foo")

-- ── Findings / compile-time rejects ──
#guard (errOf (goE (.list []))).isSome
#guard isCompile (goE (.index (.str "abc") (.num 1)))
#guard (errOf (goB immut [.assign (.index (.var "Values") (.num 9)) (.num 1)])).isSome

end Simpra.EvalTests
