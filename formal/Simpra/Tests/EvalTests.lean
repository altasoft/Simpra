import Simpra.Eval

open Simpra

namespace Simpra.EvalTests

abbrev Res := Except Err (Option Value × State)

def immut : Opts := { caseSensitive := true, mutability := .immutable }
def defImmut : Opts := { caseSensitive := true, mutability := .defaultImmutable }
def defMut : Opts := { caseSensitive := true, mutability := .defaultMutable }
def ignoreCase : Opts := { caseSensitive := false, mutability := .immutable }

def go (o : Opts) (p : Program) : Res := run Host.sample Schema.sample o Heap.sample p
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
-- Model list reads are copies (controller ran the real library). A program leaves the
-- model's list 0 unchanged and records no write to it or to a model property.
def modelUntouched (r : Res) : Bool :=
  match r with
  | .ok (_, st) =>
    st.heap.lists 0 == [num 1, num 2, num 3] && !st.trace.contains (.writeList 0)
      && !st.trace.any (fun e => match e with | .writeProp _ _ => true | _ => false)
  | .error _ => false
-- let l = Values; l += 4; return length(Values)  →  3, model unchanged
def copyProg : List Stmt :=
  [.letDecl "l" (.var "Values"), .compound (.var "l") .add (.num 4), .ret (.call "length" [.var "Values"])]
#guard retVal (goB immut copyProg) == some (num 3)
#guard modelUntouched (goB immut copyProg)
-- Values[1] = 9 and Values += 4 → rejected at compile time (F10 fixed: the write hit a copy and
-- was lost; the script then read back 1 and 3)
#guard isCompile (goB immut [.assign (.index (.var "Values") (.num 1)) (.num 9), .ret (.index (.var "Values") (.num 1))])
#guard isCompile (goB immut [.compound (.var "Values") .add (.num 4), .ret (.call "length" [.var "Values"])])
-- local lists alias: let x = [1]; let y = x; y += 2; return length(x) → 2
#guard retVal (goB immut [.letDecl "x" (nums [1]), .letDecl "y" (.var "x"), .compound (.var "y") .add (.num 2),
  .ret (.call "length" [.var "x"])]) == some (num 2)
-- nested member assignment under immutable is a compile error:
-- `Items[1].Name = 'x'` (List<C>) and `let c = Child; c.Name = 'x'`
def nestHeap : Heap where
  lists := fun r => if r = 0 then [.obj (some 2)] else []
  objs := fun o p =>
    if o = 0 && p = "Items" then some (.list (some 0))
    else if o = 0 && p = "Child" then some (.obj (some 1))
    else if o = 0 && p = "D" then some (.obj (some 3))
    else if (o = 1 || o = 2) && p = "Name" then some (.str (some "n"))
    else none
  next := 1
/-- Schema of `nestHeap`: `Items : list Item`, `Child : Item`, `D : Dictionary<string,string>`;
class `Item` has `Name : str`. -/
def nestSchema : Schema where
  root := "Model"
  props := fun c p =>
    if c = "Model" && p = "Items" then some (.list (.obj "Item"))
    else if c = "Model" && p = "Child" then some (.obj "Item")
    else if c = "Model" && p = "D" then some (.dict .str false)
    else if c = "Item" && p = "Name" then some .str
    else none
def goN (ss : List Stmt) : Res := run Host.sample nestSchema immut nestHeap (.block ss)
#guard isCompile (goN [.assign (.member (.index (.var "Items") (.num 1)) "Name") (.str "x")])
#guard isCompile (goN [.letDecl "c" (.var "Child"), .assign (.member (.var "c") "Name") (.str "x")])
-- D['a'] = 'x' on a Dictionary property → ArgumentException at compile time ("not writeable")
#guard errOf (goN [.assign (.index (.var "D") (.str "a")) (.str "x")]) == some (.reject "ArgumentException")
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
-- $mutable on inside a branch is rejected (finding F6, fixed: it used to flip the compile-time
-- flag even in an untaken branch, so the write below succeeded and returned 3)
#guard isCompile (goB defImmut [.ifElse [(.bool false, [.directive .mutable true])] none,
  .assign (.var "Amount") (.num 3), .ret (.var "Amount")])
-- C# visits: then-block, else-block, then `else if` arms (reverse) — cs:379-411
#guard isCompile (goB defImmut [.ifElse [(.bool true, [.assign (.var "Amount") (.num 1)])]
  (some [.directive .mutable true])])
-- (before F6 was fixed, `$mutable on` in the else-block, visited before the `else if` arm,
-- let the arm's write compile and return 4; now the nested directive is rejected)
#guard isCompile (goB defImmut [.ifElse [(.bool false, [.ret (.num 0)]),
  (.bool true, [.assign (.var "Amount") (.num 4), .ret (.var "Amount")])]
  (some [.directive .mutable true])])
-- index assignment is not checked (assign.cs:11), but it writes a local list in place
#guard retVal (goB immut [.letDecl "l" (nums [1, 2]), .assign (.index (.var "l") (.num 1)) (.num 9),
  .ret (.index (.var "l") (.num 1))]) == some (num 9)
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
-- chained: 5 > 1 and < 10; `or` is a disjunction (binary.cs HandleChainedComparison, F27 fixed)
#guard retVal (goE (.chained (.num 5) .gt (.num 1) .and .lt (.num 10))) == some (bool true)
#guard retVal (goE (.chained (.num 5) .gt (.num 1) .or .lt (.num 3))) == some (bool true)
#guard retVal (goE (.chained (.num 5) .lt (.num 1) .or .gt (.num 9))) == some (bool false)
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
/-- Class `Transfer` (`Amount : num`, `Currency : str`), shared with `tmSchema`. -/
def transferProps (p : String) : Option Ty :=
  if p = "Amount" then some .num else if p = "Currency" then some .str else none
def missingSchema : Schema where
  root := "Model"
  props := fun c p =>
    if c = "Model" then
      if p = "Name" then some .str
      else if p = "N" then some .num
      else if p = "Transfer" then some (.obj "Transfer")
      else Schema.sample.props c p
    else if c = "Transfer" then transferProps p
    else none
def goM (e : Expr) : Res := run Host.sample missingSchema immut missingHeap (.expr e)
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
#guard errOf (goE (.call "number" [.str "abc"])) == some (.script "number: 'abc' is not a number") -- F19
#guard retVal (goE (.call "string" [.num (Dec.ofFrac 3 2)])) == some (str "1.5")
#guard retVal (goE (.call "string" [.bool true])) == some (str "True")
-- unknown function goes to the host; Host.sample throws
#guard errOf (goE (.call "foo" [])) == some (.hostThrew "foo")

-- ── Findings / compile-time rejects ──
#guard errOf (goE (.list [])) == some (.reject "InvalidOperationException")
#guard isCompile (goE (.index (.str "abc") (.num 1)))
#guard isCompile (goB immut [.assign (.index (.var "Values") (.num 9)) (.num 1)]) -- a model list: F10
#guard errOf (goB immut [.letDecl "l" (.var "Values"), .assign (.index (.var "l") (.num 9)) (.num 1)])
  == some (.script "List index is outside the list")

-- ── Cross-check against the C# test corpus (tests/AltaSoft.Simpra.tests/*.cs) ──
/-- A TestModel-like heap: root 0 has Ccy, NullableAmount (null), Values (list 0), CustomerId,
Transfer (object 1: Amount, Currency "USD"). -/
def tmHeap (amount : Nat := 100) : Heap where
  lists := fun r => if r = 0 then [num 1, num 2, num 3] else []
  objs := fun o p =>
    if o = 0 then
      if p = "Ccy" then some (str "USD")
      else if p = "NullableAmount" then some (.num none)
      else if p = "Values" then some (.list (some 0))
      else if p = "CustomerId" then some (num 5)
      else if p = "Transfer" then some (.obj (some 1))
      else none
    else if o = 1 then
      if p = "Amount" then some (num amount)
      else if p = "Currency" then some (str "USD")
      else none
    else none
  next := 1
def tmSchema : Schema where
  root := "Model"
  props := fun c p =>
    if c = "Model" then
      if p = "Ccy" then some .str
      else if p = "NullableAmount" then some .num
      else if p = "Values" then some (.list .num)
      else if p = "CustomerId" then some .num
      else if p = "Transfer" then some (.obj "Transfer")
      else none
    else if c = "Transfer" then transferProps p
    else none
def tm (o : Opts) (ss : List Stmt) (amount : Nat := 100) : Res :=
  run Host.sample tmSchema o (tmHeap amount) (.block ss)
def tmE (e : Expr) (amount : Nat := 100) : Res := tm immut [.ret e] amount
def intE (i : Int) : Expr := if i < 0 then .unary .neg (.num (Dec.ofNat i.natAbs)) else .num (Dec.ofNat i.toNat)
def amountE : Expr := .member (.var "Transfer") "Amount"
def strs (xs : List String) : Expr := .list (xs.map .str)
def listOut (r : Res) : Option (List Value) :=
  match r with
  | .ok (some (.list (some ref)), st) => some (st.heap.lists ref)
  | _ => none
def dateE (s : String) : Expr := .call "date" [.str s]

-- OperatorTests.cs:27-33 (missing number compares as 0)
#guard retVal (tmE (.cmp .lt (.var "NullableAmount") (.num 10))) == some (bool true)
-- OperatorTests.cs:62-70, 73-83, 88-97
#guard retVal (tmE (.and (.or (.bool false) (.bool false)) (.or (.bool true) (.bool true)))) == some (bool false)
#guard retVal (tmE (.binary .mul (.binary .add (.num 10) (.num 10)) (.num 10))) == some (num 200)
#guard retVal (tm immut [.letDecl "x" (.num 1), .letDecl "y" (intE (-1)), .ret (.binary .add (.var "x") (.var "y"))])
  == some (num 0)
-- OperatorTests.cs:100-147 (like, $case_sensitive)
#guard retVal (tm immut [.letDecl "str" (.str "abc"), .ret (.binary .like (.var "str") (.str "a%"))]) == some (bool true)
#guard retVal (tm immut [.letDecl "str" (.str "abc"), .directive .caseSensitive false,
  .ret (.binary .like (.var "str") (.str "A%"))]) == some (bool true)
#guard retVal (tm immut [.letDecl "str" (.str "abc"), .directive .caseSensitive true,
  .ret (.binary .like (.var "str") (.str "A%"))]) == some (bool false)
-- OperatorTests.cs:284-312 (concatenation, invariant number formatting)
#guard retVal (tmE (.binary .add (.binary .add (.str "Hello") (.str " ")) (.str "World!"))) == some (str "Hello World!")
#guard retVal (tmE (.binary .add (.binary .add (.member (.var "Transfer") "Currency") (.str " - Amount: ")) amountE))
  == some (str "USD - Amount: 100")
-- OperatorTests.cs:316-355 (list difference)
#guard retVal (tmE (.binary .in_ (.member (.var "Transfer") "Currency")
  (.binary .sub (strs ["USD", "EUR", "GEL"]) (strs ["GEL"])))) == some (bool true)
#guard listOut (tmE (.binary .sub (strs ["USD", "EUR"]) (strs ["USD", "EUR"]))) == some []
#guard listOut (tmE (.binary .sub (strs ["USD", "EUR"]) (strs ["GEL"]))) == some [str "USD", str "EUR"]
-- OperatorTests.cs:359-416 (dates)
#guard retVal (tmE (.cmp .gt (dateE "2024-01-01") (dateE "2023-01-01"))) == some (bool true)
#guard retVal (tmE (.cmp .gt (dateE "2023-01-01") (dateE "2024-01-01"))) == some (bool false)
#guard retVal (tmE (.cmp .gt (dateE "2024-01-01") (dateE "2024-01-01"))) == some (bool false)
#guard retVal (tmE (.binary .is (dateE "2024-01-01") (dateE "2024-01-01"))) == some (bool true)
#guard retVal (tmE (.binary .isNot (dateE "2024-01-01") (dateE "2024-01-02"))) == some (bool true)
#guard retVal (tmE (.binary .min (dateE "2024-01-01") (dateE "2023-01-01"))) == retVal (tmE (dateE "2023-01-01"))
#guard retVal (tmE (.binary .max (dateE "2024-01-01") (dateE "2023-01-01"))) == retVal (tmE (dateE "2024-01-01"))
#guard retVal (tmE (.binary .in_ (dateE "2024-01-01") (.list [dateE "2024-01-01", dateE "2024-06-01"]))) == some (bool true)
#guard retVal (tmE (.binary .in_ (dateE "2024-12-25") (.list [dateE "2024-01-01", dateE "2024-06-01"]))) == some (bool false)
-- OperatorTests.cs:419-469 (bool operators)
#guard [(true, false, true), (true, true, false), (false, true, false), (false, false, false)].all
  fun (a, b, e) => retVal (tmE (.binary .sub (.bool a) (.bool b))) == some (bool e)
#guard [(true, true, true), (true, false, false), (false, false, false)].all
  fun (a, b, e) => retVal (tmE (.binary .mul (.bool a) (.bool b))) == some (bool e)
#guard [(true, true, false), (true, false, true), (false, false, true)].all
  fun (a, b, e) => retVal (tmE (.binary .div (.bool a) (.bool b))) == some (bool e)
#guard retVal (tmE (.binary .min (.bool true) (.bool false))) == some (bool false)
#guard retVal (tmE (.binary .max (.bool true) (.bool false))) == some (bool true)
-- OperatorTests.cs:472-493 (`//` banker's rounding, divide by zero)
#guard [((10 : Int), (3 : Int), (3 : Int)), (7, 2, 4), (9, 2, 4), (-7, 2, -4)].all
  fun (a, b, e) => retVal (tmE (.binary .idiv (intE a) (intE b))) == some (.num (some (Dec.ofInt e)))
#guard errOf (tmE (.binary .idiv (.num 5) (.num 0))) == some .divByZero
-- OperatorTests.cs:496-519 (min/max)
#guard [((10 : Int), (3 : Int), (3 : Int), (10 : Int)), (3, 10, 3, 10), (-5, -2, -5, -2)].all
  fun (a, b, mn, mx) => retVal (tmE (.binary .min (intE a) (intE b))) == some (.num (some (Dec.ofInt mn)))
    && retVal (tmE (.binary .max (intE a) (intE b))) == some (.num (some (Dec.ofInt mx)))
-- OperatorTests.cs:522-551 (+5, %, percent within arithmetic)
#guard retVal (tmE (.unary .pos (.num 5))) == some (num 5)
#guard retVal (tmE (.binary .mul amountE (.percent (.num 5))) 200) == some (num 10)
-- OperatorTests.cs:553-585 (chained comparison; `or` is a disjunction, F27 fixed)
#guard [(150, true), (1000, false), (50, false), (100, false), (101, true)].all
  fun (a, e) => retVal (tmE (.chained amountE .gt (.num 100) .and .lt (.num 1000)) a) == some (bool e)
#guard [(50, true), (100, false), (150, false), (1000, false), (2000, true)].all
  fun (a, e) => retVal (tmE (.chained amountE .lt (.num 100) .or .gt (.num 1000)) a) == some (bool e)
-- OperatorTests.cs:586-640 (any/all in)
#guard retVal (tmE (.binary .anyIn (nums [1, 2, 3]) (nums [5, 6, 3]))) == some (bool true)
#guard retVal (tmE (.binary .anyIn (nums [1, 2, 3]) (nums [5, 6, 7]))) == some (bool false)
#guard retVal (tmE (.binary .allIn (nums [1, 2]) (nums [1, 2, 3]))) == some (bool true)
#guard retVal (tmE (.binary .allIn (nums [1, 2, 4]) (nums [1, 2, 3]))) == some (bool false)
#guard retVal (tmE (.binary .anyNotIn (nums [1, 2, 3]) (nums [5, 6, 7]))) == some (bool true)
#guard retVal (tmE (.binary .allNotIn (nums [1, 2]) (nums [1, 2, 3]))) == some (bool false)
-- OperatorTests.cs:643-697 (list -, * with dedup, / throws, string *, string /)
#guard listOut (tmE (.binary .sub (nums [1, 2, 3]) (nums [2, 3]))) == some [num 1]
#guard listOut (tmE (.binary .mul (strs ["USD", "EUR", "GEL"]) (strs ["EUR", "GEL", "EUR"])))
  == some [str "EUR", str "GEL"]
#guard errOf (tmE (.binary .div (strs ["USD", "EUR"]) (strs ["EUR"])))
  == some (.script "Lists cannot be divided")
#guard retVal (tmE (.binary .mul (.str "ab") (.num 3))) == some (str "ababab")
#guard listOut (tmE (.binary .div (.str "a,b,c") (.str ","))) == some [str "a", str "b", str "c"]

-- BuiltInFunctionsTests.cs:9-67 (substring(s, start, length) edge cases)
def subst (s : String) (i n : Int) : Option Value := retVal (tmE (.call "substring" [.str s, intE i, intE n]))
def cyr : String := "АБВГДЕЖ"
#guard [("USD", (1 : Int), (3 : Int), "USD"), ("USD", 1, 2, "US"), ("USD", 2, 2, "SD"), ("USD", 3, 1, "D"),
  ("USD", 1, 10003, "USD"), ("USD", 3, 10, "D"), ("USD", 1000, 1, ""), ("USD", 4, 1, ""), ("USD", 4, 0, ""),
  ("USD", 4, 10, ""), ("USD", 1, 0, ""), ("USD", 2, 0, ""), ("USD", 3, 0, ""), ("USD", 0, 1, "U"),
  ("USD", -5, 2, "US"), ("USD", -2, 100, "USD"), ("USD", 1, -1, ""), ("USD", 3, -10, ""), ("USD", -2, -10, ""),
  ("", 1, 5, ""), ("", 10, 1, ""), ("", -3, 2, ""), ("", 1, 0, ""), (" ", 1, 1, " "), ("   ", 2, 2, "  "),
  ("   ", 2, 100, "  "), (cyr, 1, 2, "АБ"), (cyr, 3, 3, "ВГД"), (cyr, 11, 5, ""),
  (cyr, -3, 100, cyr)].all
  fun (s, i, n, e) => subst s i n == some (str e)
-- BuiltInFunctionsTests.cs:93-133 (substring(s, start))
def subst1 (s : String) (i : Int) : Option Value := retVal (tmE (.call "substring" [.str s, intE i]))
#guard [("USD", (1 : Int), "U"), ("USD", 2, "S"), ("USD", 3, "D"), ("USD", 4, ""), ("USD", 1000, ""), ("U", 2, ""),
  ("", 1, ""), ("", 5, ""), ("USD", 0, "U"), ("USD", -1, "U"), ("USD", -5, "U"), ("", -3, ""),
  (" X ", 1, " "), (" X ", 2, "X"), (" X ", 3, " "), ("USD", 2147483647, "")].all
  fun (s, i, e) => subst1 s i == some (str e)
-- BuiltInFunctionsTests.cs:136-157 (null source → null)
#guard retVal (run Host.sample missingSchema immut missingHeap (.expr (.call "substring" [.var "Name", .num 1]))) == some (.str none)
#guard retVal (run Host.sample missingSchema immut missingHeap (.expr (.call "substring" [.var "Name", .num 0, .num 3])))
  == some (.str none)
-- BuiltInFunctionsTests.cs:173-222 (round, abs)
#guard retVal (tmE (.call "round" [.num (Dec.ofFrac 314159 100000), .num 2])) == some (.num (some (Dec.ofFrac 314 100)))
#guard retVal (tmE (.call "round" [.num (Dec.ofFrac 314159 100000), .num 3]))
  == some (.num (some (Dec.ofFrac 3142 1000)))
#guard retVal (tmE (.call "round" [.unary .neg (.num (Dec.ofFrac 314159 100000)), .num 2]))
  == some (.num (some (Dec.ofFrac (-314) 100)))
#guard retVal (tmE (.call "round" [.num (Dec.ofFrac 5 2)])) == some (num 2)
#guard retVal (tmE (.call "round" [.num (Dec.ofFrac 7 2)])) == some (num 4)
#guard [((-5 : Int), (5 : Nat)), (5, 5), (0, 0)].all fun (a, e) => retVal (tmE (.call "abs" [intE a])) == some (num e)
#guard retVal (tmE (.call "abs" [.unary .neg (.num (Dec.ofFrac 7 2))])) == some (.num (some (Dec.ofFrac 7 2)))
-- BuiltInFunctionsTests.cs:225-296 (string, number, date, length)
#guard retVal (tmE (.call "string" [.num (Dec.ofFrac 425 10)])) == some (str "42.5")
#guard retVal (tmE (.call "string" [.bool true])) == some (str "True")
#guard retVal (tmE (.call "number" [.str "123.45"])) == some (.num (some (Dec.ofFrac 12345 100)))
#guard retVal (tmE (.call "number" [.bool true])) == some (num 1)
#guard retVal (tmE (.call "number" [.bool false])) == some (num 0)
#guard retVal (run Host.sample missingSchema immut missingHeap (.expr (.call "number" [.var "Name"]))) == some (.num none)
#guard (match retVal (tmE (dateE "2024-03-15")) with | some (.date (some _)) => true | _ => false)
#guard retVal (tmE (.call "length" [.list [.bool true, .bool false, .bool true]])) == some (num 3)
-- BuiltInFunctionsTests.cs:300-313
#guard retVal (tm immut [.letDecl "X" (.str "50"),
  .ret (.and (.binary .isNot (.var "X") (.str "5")) (.binary .is (.call "length" [.var "X"]) (.num 2)))])
  == some (bool true)

-- ControlFlowTests.cs:8-43, 143-155, 173-222
#guard retVal (tm immut [.letDecl "amount" amountE,
  .letDecl "result" (.when [(.cmp .lt (.var "amount") (.num 50), .str "Low"),
    (.and (.cmp .ge (.var "amount") (.num 50)) (.cmp .lt (.var "amount") (.num 200)), .str "Medium")] (.str "High")),
  .ret (.var "result")] 150) == some (str "Medium")
#guard retVal (tm immut [.letDecl "str" (.str "foobar"),
  .ret (.when [(.binary .like (.var "str") (.str "f%"), .var "str")] (.str ""))]) == some (str "foobar")
#guard retVal (tm immut [.ret (.num 10), .ret (.num 20)]) == some (num 10)
#guard retVal (tm immut [.letDecl "X" (.binary .add (.num 50) (.num 10)),
  .letDecl "Y" (.when [(.cmp .gt (.var "X") (.num 100), .num 1), (.cmp .gt (.var "X") (.num 10), .num 2)] (.num 0)),
  .ret (.var "Y")]) == some (num 2)
#guard retVal (tm immut [.letDecl "X" (.str "50"),
  .ret (.when [(.binary .isNot (.var "X") (.str "5"), .num 1)] (.num 0))]) == some (num 1)

-- VariableAndMutabilityTests.cs:9-28 ($mutable on, model write, sum of locals)
def vm1 : Res := tm defImmut [.directive .mutable true, .letDecl "list" (.var "Values"),
  .letDecl "X" (.var "CustomerId"), .assign (.var "CustomerId") (.num 12), .ret (.binary .add (.var "X") (.num 26))]
#guard retVal vm1 == some (num 31)
#guard (match vm1 with | .ok (_, st) => st.heap.objs 0 "CustomerId" == some (num 12) | _ => false)
-- VariableAndMutabilityTests.cs:32-47 (local string reassignment)
#guard retVal (tm immut [.letDecl "X" (.str "50"), .ifElse [(.binary .isNot (.var "X") (.str "5"),
  [.assign (.var "X") (.str "60")])] none, .ret (.var "X")]) == some (str "60")
-- VariableAndMutabilityTests.cs:50-68 (object property writes)
def vm3 : Res := tm defImmut [.directive .mutable true, .assign amountE (.num 15),
  .assign (.member (.var "Transfer") "Currency") (.str "GBP"),
  .ret (.or (.cmp .gt amountE (.num 100)) (.binary .is (.member (.var "Transfer") "Currency") (.str "USD")))]
#guard retVal vm3 == some (bool false)
#guard (match vm3 with
  | .ok (_, st) => st.heap.objs 1 "Amount" == some (num 15) && st.heap.objs 1 "Currency" == some (str "GBP")
  | _ => false)
-- VariableAndMutabilityTests.cs:71-106 (list += / -=)
#guard listOut (tm defImmut [.directive .mutable true, .letDecl "list" (nums [1, 2, 3]),
  .compound (.var "list") .add (.num 4), .ret (.var "list")]) == some [num 1, num 2, num 3, num 4]
#guard listOut (tm defImmut [.directive .mutable true, .letDecl "list" (nums [1, 2, 3]),
  .compound (.var "list") .sub (.num 2), .ret (.var "list")]) == some [num 1, num 3]
-- VariableAndMutabilityTests.cs:109-139 (compile errors)
#guard isCompile (tm immut [.directive .mutable true, .ret (.num 1)])
#guard isCompile (tm immut [.assign amountE (.num 500), .ret amountE])

-- ── Controller runs of the real library (exception kinds, missing values) ──
def spikeHeap : Heap where
  lists := fun _ => []
  objs := fun o p =>
    if o = 0 && p = "Ccy" then some (.str none)
    else if o = 0 && p = "Child" then some (.obj none)
    else if o = 0 && p = "NullList" then some (.list none)
    else none
  next := 1
def spikeSchema : Schema where
  root := "Model"
  props := fun c p =>
    if c = "Model" && p = "Ccy" then some .str
    else if c = "Model" && p = "Child" then some (.obj "Item")
    else if c = "Model" && p = "NullList" then some (.list .num)
    else if c = "Item" && p = "Name" then some .str
    else none
def sp (ss : List Stmt) : Res := run Host.sample spikeSchema immut spikeHeap (.block ss)
def ioe : Option Err := some (.reject "InvalidOperationException")
-- `return not 5`, `return -'a'` → InvalidOperationException
#guard errOf (sp [.ret (.unary .not (.num 5))]) == ioe
#guard errOf (sp [.ret (.unary .neg (.str "a"))]) == ioe
-- `return 'a' and true`, `if 'a' then ...` → InvalidOperationException
#guard errOf (sp [.ret (.and (.str "a") (.bool true))]) == ioe
#guard errOf (sp [.ifElse [(.str "a", [.ret (.num 1)])] none]) == ioe
-- `return [1, 'a']` → InvalidOperationException
#guard errOf (sp [.ret (.list [.num 1, .str "a"])]) == ioe
-- chained comparison on strings → InvalidOperationException
#guard errOf (sp [.letDecl "x" (.str "a"), .ret (.chained (.var "x") .gt (.str "b") .and .lt (.str "c"))]) == ioe
-- `let x = 1; x = 'a'` → InvalidOperationException
#guard errOf (sp [.letDecl "x" (.num 1), .assign (.var "x") (.str "a")]) == ioe
-- `'a' < 1` → SimpraException (CompareTo lookup miss)
#guard isCompile (sp [.ret (.cmp .lt (.str "a") (.num 1))])
-- `Upper(1) = 2`: a call is not a writeable target → ArgumentException. `Host.sample` declares
-- `Upper(num) : num`; without it C# throws SimpraException first (guarded in TypeTests).
#guard errOf (sp [.assign (.call "Upper" [.num 1]) (.num 2)]) == some (.reject "ArgumentException")
-- `if true then else end; return 1` → 1
#guard retVal (sp [.ifElse [(.bool true, [])] (some []), .ret (.num 1)]) == some (num 1)
-- `Ccy in ['USD']` with null string → false; `Child.Name in ['USD']` with null Child → false
#guard retVal (sp [.ret (.binary .in_ (.var "Ccy") (strs ["USD"]))]) == some (bool false)
#guard retVal (sp [.ret (.binary .in_ (.member (.var "Child") "Name") (strs ["USD"]))]) == some (bool false)
#guard retVal (sp [.ret (.binary .notIn (.member (.var "Child") "Name") (strs ["USD"]))]) == some (bool true)
-- `let l = NullList; l += 4; return length(l)` → 1
#guard retVal (sp [.letDecl "l" (.var "NullList"), .compound (.var "l") .add (.num 4),
  .ret (.call "length" [.var "l"])]) == some (num 1)
-- a missing local list (string split with a missing operand) also takes the element
#guard retVal (sp [.letDecl "l" (.binary .div (.var "Ccy") (.str ",")), .compound (.var "l") .add (.str "x"),
  .ret (.call "length" [.var "l"])]) == some (num 1)

end Simpra.EvalTests
