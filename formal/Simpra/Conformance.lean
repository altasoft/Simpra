import Simpra.Eval
/-!
Conformance corpus (Lean ↔ C#). Each entry is one program of `formal/corpus/<file>.simpra`,
written here by hand as an AST (there is no parser in the model), with the result the model
gives. `#guard`s pin those results, and `expectedJson` renders them as
`formal/corpus/expected.json`, which the C# test
`tests/AltaSoft.Simpra.tests/Safety/ConformanceTests.cs` checks against the real library
(sync and async).

The model is `TestModelFactory.GetTestModel()` (tests/AltaSoft.Simpra.tests/Models), restricted
to the properties the corpus reads. It is a separate heap/schema (`Heap.corpus`,
`Schema.corpus`) rather than an extension of `Heap.sample`: `Heap.sample`'s `Amount` is not a
`TestModel` property, and the existing proofs (`Heap.sample_conforms`, `g1Heap_conforms`)
enumerate the sample's properties. The host is `Host.sample`; the corpus calls no host
function (C# runs it without `TFunctions`), and its only `matches` case does not match in .NET.

Parentheses and comments are not in the AST (Syntax.lean); the corpus files still contain them,
so the C# parser covers those grammar alternatives.
-/
namespace Simpra.Conformance

open Simpra

/-- `TestModelFactory.GetTestModel()`: object 0 is the `TestModel`, object 1 its `Transfer`
(`Amount = 100`, `Currency = "USD"`, `Customer = null`), object 2 its `Customer`
(`Id = 1`, `Status = 1`), object 3 its `Rates` dictionary (`["USD"] = 2.5`). List 0 is
`Values = [1, 2, 3]`. Defaults: `Ccy = "GEL"`, `Nint1 = null`, `Nint2 = 20`,
`Remittance = "Test"`, `Rates = { ["USD"] = 2.5 }`. -/
def Heap.corpus : Heap where
  lists := fun r => if r = 0 then [.num (some 1), .num (some 2), .num (some 3)] else []
  objs := fun o p =>
    if o = 0 then
      if p = "Values" then some (.list (some 0))
      else if p = "Remittance" then some (.str (some "Test"))
      else if p = "Ccy" then some (.str (some "GEL"))
      else if p = "Nint1" then some (.num none)
      else if p = "Nint2" then some (.num (some 20))
      else if p = "Transfer" then some (.obj (some 1))
      else if p = "Customer" then some (.obj (some 2))
      else if p = "Rates" then some (.obj (some 3))
      else none
    else if o = 1 then
      if p = "Amount" then some (.num (some 100))
      else if p = "Currency" then some (.str (some "USD"))
      else if p = "Customer" then some (.obj none)
      else none
    else if o = 2 then
      if p = "Id" then some (.num (some 1))
      else if p = "Status" then some (.num (some 1))
      else none
    else if o = 3 then
      if p = "USD" then some (.num (some (Dec.ofFrac 5 2)))
      else none
    else none
  next := 1

/-- The static types of `Heap.corpus` (TestModel.cs, Transfer.cs, Customer.cs). `Values` is
`IEnumerable<short>`, read as a list of numbers; `Nint1`/`Nint2` are `int?`/`short`; `Rates` is
`Dictionary<string, decimal>`. The non-nullable .NET value types (`valueType`) are `Nint2`
(`short`), `Transfer.Amount` (`decimal`), `Customer.Id`/`Status` and `Customer2.Id` (`int`). -/
def Schema.corpus : Schema where
  root := "TestModel"
  props := fun c p =>
    if c = "TestModel" then
      if p = "Values" then some (.list .num)
      else if p = "Remittance" || p = "Ccy" then some .str
      else if p = "Nint1" || p = "Nint2" then some .num
      else if p = "Transfer" then some (.obj "Transfer")
      else if p = "Customer" then some (.obj "Customer")
      else if p = "Rates" then some (.dict .num true)
      else none
    else if c = "Transfer" then
      if p = "Amount" then some .num
      else if p = "Currency" then some .str
      else if p = "Customer" then some (.obj "Customer2")
      else none
    else if c = "Customer" then
      if p = "Id" || p = "Status" then some .num else none
    else if c = "Customer2" then
      if p = "Id" then some .num else if p = "Name" then some .str else none
    else none
  valueType := fun c p =>
    (c = "TestModel" && p = "Nint2") || (c = "Transfer" && p = "Amount") ||
    (c = "Customer" && (p = "Id" || p = "Status")) || (c = "Customer2" && p = "Id")

/-- Default options of `Simpra.Execute` with `null` options: case sensitive, `Immutable`. -/
def opts : Opts := { caseSensitive := true, mutability := .immutable }

def go (p : Program) : Except Err (Option Value × State) :=
  run Host.sample Schema.corpus opts Heap.corpus p

/-- What a corpus program yields. `missing k` is a Simpra value of kind `k` (`"number"`,
`"string"` or `"bool"`) with `HasValue = false`;
`noValue` is a block without `return` (`default(TResult)`). -/
inductive Expect where
  | num (q : Dec)
  | str (s : String)
  | bool (b : Bool)
  | missing (kind : String)
  | noValue
  | err (e : Err)
  deriving Repr

/-- The error constructor name used in `expected.json`. -/
def errName : Err → String
  | .overflow => "overflow"
  | .divByZero => "divByZero"
  | .badConversion _ => "badConversion"
  | .hostThrew _ => "hostThrew"
  | .regexTimeout => "regexTimeout"
  | .compile _ => "compile"
  | .reject _ => "reject"
  | .unlisted _ => "unlisted"
  | .script _ => "script"

/-- The model's result, classified. A list, date or object result is not in the corpus (C#
`Execute<object, _>` cannot return a list), so it yields `none`. -/
def observe (r : Except Err (Option Value × State)) : Option Expect :=
  match r with
  | .error e => some (.err e)
  | .ok (none, _) => some .noValue
  | .ok (some (.num (some q)), _) => some (.num q)
  | .ok (some (.str (some s)), _) => some (.str s)
  | .ok (some (.bool (some b)), _) => some (.bool b)
  | .ok (some (.num none), _) => some (.missing "number")
  | .ok (some (.str none), _) => some (.missing "string")
  | .ok (some (.bool none), _) => some (.missing "bool")
  | .ok _ => none

/-- Agreement with an expectation. A `compile` error matches on the constructor only (the
message text is the model's, not C#'s); every other error matches exactly. -/
def Expect.matches : Expect → Option Expect → Bool
  | .num a, some (.num b) => a == b
  | .str a, some (.str b) => a == b
  | .bool a, some (.bool b) => a == b
  | .missing a, some (.missing b) => a == b
  | .noValue, some .noValue => true
  | .err (.compile _), some (.err (.compile _)) => true
  | .err (.script _), some (.err (.script _)) => true
  | .err a, some (.err b) => a == b
  | _, _ => false

/-! ### AST helpers -/

def n (k : Nat) : Expr := .num (Dec.ofNat k)
def nums (ks : List Nat) : Expr := .list (ks.map n)
def strs (xs : List String) : Expr := .list (xs.map .str)
def v (x : String) : Expr := .var x
def mem (e : Expr) (p : String) : Expr := .member e p
def bin (op : BinOp) (l r : Expr) : Expr := .binary op l r
def call (f : String) (args : List Expr) : Expr := .call f args

/-! ### The corpus -/

structure Entry where
  file : String
  prog : Program
  expect : Expect

def corpus : List Entry := [
  -- (1 + 2) * 3 - 4
  ⟨"arith_expr", .expr (bin .sub (bin .mul (bin .add (n 1) (n 2)) (n 3)) (n 4)), .num 5⟩,
  -- Task 3: let x = 10; x += 5; return x
  ⟨"let_compound", .block [.letDecl "x" (n 10), .compound (v "x") .add (n 5), .ret (v "x")], .num 15⟩,
  -- Task 3: list index is 1-based; 0 and past-the-end give a missing number
  ⟨"index_first", .block [.letDecl "l" (nums [10, 20, 30]), .ret (.index (v "l") (n 1))], .num 10⟩,
  ⟨"index_zero", .block [.letDecl "l" (nums [10, 20, 30]), .ret (.index (v "l") (n 0))], .missing "number"⟩,
  ⟨"index_past_end", .block [.letDecl "l" (nums [10, 20, 30]), .ret (.index (v "l") (n 4))], .missing "number"⟩,
  -- Task 3: model list reads are copies
  ⟨"model_list_copy", .block [.letDecl "l" (v "Values"), .compound (v "l") .add (n 4),
    .ret (call "length" [v "Values"])], .num 3⟩,
  -- Task 3: a model write under Immutable is a compile error
  ⟨"immutable_member_assign", .block [.assign (mem (v "Transfer") "Amount") (n 1), .ret (n 1)],
    .err (.compile "")⟩,
  -- Task 3: when false then 1 else 2 end
  ⟨"when_false", .expr (.when [(.bool false, n 1)] (n 2)), .num 2⟩,
  ⟨"when_extra", .expr (.when [(.cmp .gt (v "Nint2") (n 100), n 1), (.cmp .gt (v "Nint2") (n 10), n 2)] (n 0)),
    .num 2⟩,
  -- Task 3: 10 // 3; `//` rounds half to even: 9 // 2 = 4
  ⟨"idiv", .expr (bin .idiv (n 10) (n 3)), .num 3⟩,
  ⟨"idiv_bankers", .expr (bin .idiv (n 9) (n 2)), .num 4⟩,
  ⟨"div_exact", .expr (bin .div (n 5) (n 2)), .num (Dec.ofFrac 5 2)⟩,
  -- Task 3: 50%
  ⟨"percent", .expr (.percent (n 50)), .num (Dec.ofFrac 1 2)⟩,
  -- -(3) + +5
  ⟨"unary_numeric", .expr (bin .add (.unary .neg (n 3)) (.unary .pos (n 5))), .num 2⟩,
  -- "ab" + 'cd'
  ⟨"strings", .expr (bin .add (.str "ab") (.str "cd")), .str "abcd"⟩,
  ⟨"min_max", .expr (bin .add (bin .min (n 3) (n 2)) (bin .max (n 3) (n 2))), .num 5⟩,
  -- 1 < 2 and 2 > 1 and 2 <= 2 and not (3 >= 4) and (false or true)
  ⟨"comparisons", .expr (.and (.and (.and (.and (.cmp .lt (n 1) (n 2)) (.cmp .gt (n 2) (n 1)))
      (.cmp .le (n 2) (n 2))) (.unary .not (.cmp .ge (n 3) (n 4)))) (.or (.bool false) (.bool true))),
    .bool true⟩,
  ⟨"chained_and", .expr (.chained (mem (v "Transfer") "Amount") .gt (n 50) .and .lt (n 150)), .bool true⟩,
  -- `or` is a disjunction (finding F27, fixed; it used to combine with AND and give false):
  -- 100 > 100 is false, 100 < 1000 is true
  ⟨"chained_or", .expr (.chained (mem (v "Transfer") "Amount") .gt (n 100) .or .lt (n 1000)), .bool true⟩,
  ⟨"is_is_not", .expr (.and (bin .is (.str "abc") (.str "abc")) (bin .isNot (.str "abc") (.str "ABC"))),
    .bool true⟩,
  ⟨"case_insensitive_directive", .block [.directive .caseSensitive false,
    .ret (bin .is (.str "abc") (.str "ABC"))], .bool true⟩,
  ⟨"case_sensitive_directive_on", .block [.directive .caseSensitive false, .directive .caseSensitive true,
    .ret (bin .like (.str "abc") (.str "A%"))], .bool false⟩,
  ⟨"in_not_in", .expr (.and (bin .in_ (n 2) (v "Values")) (bin .notIn (n 5) (v "Values"))), .bool true⟩,
  -- [5, 3] any in Values and not ([5, 3] all in Values) and [1, 2] all in Values
  ⟨"any_all_in", .expr (.and (.and (bin .anyIn (nums [5, 3]) (v "Values"))
      (.unary .not (bin .allIn (nums [5, 3]) (v "Values")))) (bin .allIn (nums [1, 2]) (v "Values"))),
    .bool true⟩,
  -- `any not in` is ¬(any in), `all not in` is ¬(all in)
  ⟨"any_all_not_in", .expr (.and (.and (.unary .not (bin .anyNotIn (nums [5, 3]) (v "Values")))
      (bin .allNotIn (nums [5, 6]) (v "Values"))) (bin .allNotIn (nums [1, 5]) (v "Values"))),
    .bool true⟩,
  ⟨"like", .expr (bin .like (.str "hello") (.str "h%l_o")), .bool true⟩,
  ⟨"matches_no_match", .expr (bin .matches (.str "abc") (.str "^x")), .bool false⟩,
  ⟨"has_value", .expr (.and (.hasValue (v "Remittance")) (.unary .not (.hasValue (v "Nint1")))), .bool true⟩,
  ⟨"missing_arith", .expr (bin .add (v "Nint1") (n 1)), .num 1⟩,
  ⟨"if_else_if", .block [.letDecl "x" (v "Nint2"),
    .ifElse [(.cmp .lt (v "x") (n 10), [.ret (n 1)]), (.cmp .lt (v "x") (n 15), [.ret (n 2)]),
      (.cmp .lt (v "x") (n 25), [.ret (n 3)])] (some [.ret (n 4)])], .num 3⟩,
  -- `extraIf` without `else`: the second `if` is an arm of the first statement
  ⟨"if_bare_extra_if", .block [.ifElse [(.cmp .lt (v "Nint2") (n 10), [.ret (n 1)]),
    (.cmp .lt (v "Nint2") (n 25), [.ret (n 3)])] none, .ret (n 5)], .num 3⟩,
  ⟨"if_no_else", .block [.ifElse [(.bool false, [.ret (n 1)])] none, .ret (n 2)], .num 2⟩,
  -- empty blocks (the async entry point differs, see `asyncDivergences`)
  ⟨"if_empty_blocks", .block [.ifElse [(.bool true, [])] (some []), .ret (n 1)], .num 1⟩,
  -- comments are skipped by the lexer
  ⟨"comments", .block [.ret (bin .add (n 1) (n 1))], .num 2⟩,
  ⟨"list_compound_sub", .block [.letDecl "l" (nums [1, 2, 3]), .compound (v "l") .sub (n 2),
    .ret (bin .add (bin .mul (call "length" [v "l"]) (n 10)) (.index (v "l") (n 2)))], .num 23⟩,
  ⟨"local_list_alias", .block [.letDecl "a" (nums [1]), .letDecl "b" (v "a"), .compound (v "b") .add (n 2),
    .ret (call "length" [v "a"])], .num 2⟩,
  ⟨"assign_local", .block [.letDecl "s" (.str "a"), .assign (v "s") (bin .add (v "s") (.str "b")), .ret (v "s")],
    .str "ab"⟩,
  ⟨"index_assign_local", .block [.letDecl "l" (nums [1, 2]), .assign (.index (v "l") (n 1)) (n 9),
    .ret (.index (v "l") (n 1))], .num 9⟩,
  ⟨"member_read", .expr (bin .add (mem (v "Transfer") "Currency") (v "Ccy")), .str "USDGEL"⟩,
  -- Transfer.Customer is null
  ⟨"null_object_member", .expr (.and (.unary .not (.hasValue (mem (mem (v "Transfer") "Customer") "Name")))
      (.unary .not (bin .in_ (mem (mem (v "Transfer") "Customer") "Name") (strs ["x"])))), .bool true⟩,
  -- Task 7b: `Customer2.Id` is a non-nullable `int`; through the null `Transfer.Customer` it reads
  -- as a present 0, while the `string` `Name` is missing
  ⟨"null_object_value_member", .expr (.and (.hasValue (mem (mem (v "Transfer") "Customer") "Id"))
      (.unary .not (.hasValue (mem (mem (v "Transfer") "Customer") "Name")))), .bool true⟩,
  -- Task 7b: `Rates` is a `Dictionary<string, decimal>`; a missing key reads as a present 0
  ⟨"value_dict_missing_key", .expr (.index (v "Rates") (.str "zz")), .num 0⟩,
  ⟨"value_dict_key", .expr (bin .add (.index (v "Rates") (.str "USD")) (.index (v "Rates") (.str "zz"))),
    .num (Dec.ofFrac 5 2)⟩,
  -- length('abc') + sum(Values) + abs(-2) + round(2.5) + round(1.235, 2) = 3 + 6 + 2 + 2 + 1.24
  ⟨"builtins", .expr (bin .add (bin .add (bin .add (bin .add (call "length" [.str "abc"]) (call "sum" [v "Values"]))
      (call "abs" [.unary .neg (n 2)])) (call "round" [.num (Dec.ofFrac 5 2)]))
      (call "round" [.num (Dec.ofFrac 1235 1000), n 2])), .num (Dec.ofFrac 1424 100)⟩,
  ⟨"substring", .expr (call "substring" [.str "hello", n 2, n 3]), .str "ell"⟩,
  ⟨"list_set_ops", .expr (bin .add (call "length" [bin .sub (nums [1, 2, 3]) (nums [2, 3])])
      (bin .mul (call "length" [bin .mul (strs ["a", "b", "c"]) (strs ["b", "c", "b"])]) (n 10))), .num 21⟩,
  ⟨"string_ops", .expr (bin .add (call "length" [bin .mul (.str "ab") (n 3)])
      (call "length" [bin .div (.str "a,b,c") (.str ",")])), .num 9⟩,
  ⟨"customer_props", .expr (bin .add (mem (v "Customer") "Id") (mem (v "Customer") "Status")), .num 2⟩,
  ⟨"return_first", .block [.ret (n 10), .ret (n 20)], .num 10⟩,
  ⟨"block_no_return", .block [.letDecl "x" (n 1)], .noValue⟩,
  -- errors
  ⟨"err_div_by_zero", .expr (bin .div (n 1) (n 0)), .err .divByZero⟩,
  ⟨"err_idiv_by_zero", .expr (bin .idiv (n 1) (n 0)), .err .divByZero⟩,
  ⟨"err_overflow", .expr (bin .mul (.num (Dec.ofNat Dec.maxAbs)) (n 2)), .err .overflow⟩,
  ⟨"err_mutable_on_immutable", .block [.directive .mutable true, .ret (n 1)], .err (.compile "")⟩,
  ⟨"err_unknown_function", .expr (call "nope" []), .err (.compile "")⟩,
  ⟨"err_undeclared_identifier", .block [.ret (v "nope")], .err (.compile "")⟩,
  ⟨"err_redeclare", .block [.letDecl "x" (n 1), .letDecl "x" (n 2), .ret (v "x")], .err (.compile "")⟩,
  ⟨"err_not_number", .expr (.unary .not (n 5)), .err (.reject "InvalidOperationException")⟩,
  ⟨"err_when_type_mismatch", .expr (.when [(.bool true, n 1)] (.str "a")), .err (.reject "ArgumentException")⟩,
  ⟨"err_empty_list", .expr (call "length" [.list []]), .err (.reject "InvalidOperationException")⟩,
  -- list `/` is rejected at run time, not at compile time
  ⟨"err_list_divide_runtime", .block [.letDecl "a" (nums [1]), .ret (call "length" [bin .div (v "a") (v "a")])],
    .err (.script "Lists cannot be divided")⟩
]

/-- Results of C#'s **asynchronous** entry point (`ExecuteAsync`) that differ from the
synchronous one, by file. The model has no asynchronous path; it agrees with the synchronous
result. Every entry is a FINDING (sync/async divergence), recorded here with the real C#
result so that the C# test pins it. None is open.
* Fixed: `if_empty_blocks` (finding F14). The async compiler (`Async/Expressions/Optimizer.cs`)
  threw `ArgumentOutOfRangeException` at compile time on any empty `if`/`else`/`else if` block. -/
def asyncDivergences : List (String × Expect) :=
  []

#guard asyncDivergences.all fun (f, _) => corpus.any (·.file == f)

/-! ### Guards: the model gives the recorded result for every entry -/

/-- Entries whose model result differs from the recorded one (expected: none). -/
def mismatches : List String :=
  (corpus.filter fun e => !e.expect.matches (observe (go e.prog))).map (·.file)

#guard mismatches == []
#guard corpus.length == 61

-- Spot checks, one per kind of result.
#guard observe (go (.expr (bin .add (n 1) (n 2)))) matches some (.num _)
#guard (match go (.block [.letDecl "l" (nums [10, 20, 30]), .ret (.index (v "l") (n 0))]) with
  | .ok (some (.num none), _) => true | _ => false)
#guard (match go (.block [.letDecl "x" (n 1)]) with | .ok (none, _) => true | _ => false)
#guard (match go (.expr (bin .div (n 1) (n 0))) with | .error .divByZero => true | _ => false)

/-! ### `expected.json` -/

/-- Decimal rendering of a terminating rational (every corpus number is one). -/
def Dec.toDecimalString (q : Dec) : String :=
  let k := (List.range 30).find? (fun k => (10 ^ k) % q.den == 0) |>.getD 0
  let scaled : Int := q.num * ((10 ^ k / q.den : Nat) : Int)
  let sign := if scaled < 0 then "-" else ""
  let digits := toString scaled.natAbs
  if k = 0 then sign ++ digits
  else
    let padded := "".pushn '0' (k + 1 - min (k + 1) digits.length) ++ digits
    let intPart := padded.dropEnd k |>.toString
    let fracPart := padded.takeEnd k |>.toString
    sign ++ intPart ++ "." ++ fracPart

#guard Dec.toDecimalString (Dec.ofFrac 1424 100) == "14.24"
#guard Dec.toDecimalString (Dec.ofFrac 1 2) == "0.5"
#guard Dec.toDecimalString (Dec.ofInt (-3)) == "-3"
#guard Dec.toDecimalString (Dec.ofFrac (-1) 20) == "-0.05"

def jsonStr (s : String) : String := "\"" ++ s ++ "\""

/-- The `result` field. Numbers are decimal strings (parsed with the invariant culture in C#). -/
def Expect.toJson : Expect → String
  | .num q => "{ \"number\": " ++ jsonStr (Dec.toDecimalString q) ++ " }"
  | .str s => "{ \"string\": " ++ jsonStr s ++ " }"
  | .bool b => "{ \"bool\": " ++ toString b ++ " }"
  | .missing k => "{ \"missing\": " ++ jsonStr k ++ " }"
  | .noValue => "null"
  | .err e =>
    match e with
    | .reject x | .unlisted x => "{ \"error\": " ++ jsonStr (errName e) ++ ", \"exception\": " ++ jsonStr x ++ " }"
    | _ => "{ \"error\": " ++ jsonStr (errName e) ++ " }"

def expectedJson : String :=
  let rows := corpus.map fun e =>
    let async := match asyncDivergences.lookup e.file with
      | some a => ", \"async\": " ++ a.toJson
      | none => ""
    "  { \"file\": " ++ jsonStr (e.file ++ ".simpra") ++ ", \"result\": " ++ e.expect.toJson ++ async ++ " }"
  "[\n" ++ ",\n".intercalate rows ++ "\n]\n"

end Simpra.Conformance
