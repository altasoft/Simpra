import Simpra.Theorems.Resources
import Simpra.Theorems.Capability
import Simpra.Conformance
/-!
# Counterexamples (G1, G2, G5, G6) and Task 7 findings

Concrete programs that refute a bound one might expect. Each one typechecks, so it is a program
the C# library accepts and runs.
-/
namespace Simpra

/-! ## G5: nested chained comparisons take exponential time -/

/-- `chainNest 0 = 1`, `chainNest (n+1) = when chainNest n < 5 and > 0 then 1 else 1 end`.
Each level evaluates the level below twice (the chained comparison reuses its left operand). -/
def chainNest : Nat → Expr
  | 0 => .num 1
  | n + 1 => .when [(.chained (chainNest n) .lt (.num 5) .and .gt (.num 0), .num 1)] (.num 1)

theorem chainNest_size : ∀ n, (chainNest n).size = 6 * n + 1
  | 0 => rfl
  | n + 1 => by
    simp only [chainNest, Expr.size, Expr.sizeArms, chainNest_size n]
    omega

theorem chainNest_tc (h : Host) (S : Schema) (vars : List (String × Ty)) :
    ∀ n, tcExpr h S vars (chainNest n) = .ok .num
  | 0 => rfl
  | n + 1 => by
    simp only [chainNest, tcExpr, chainNest_tc h S vars n]
    rfl

theorem chainNest_eval (h : Host) : ∀ n st, evalExpr h (chainNest n) st = .ok (.num (some 1), st)
  | 0, _ => rfl
  | n + 1, st => by
    simp only [chainNest, evalExpr, evalArms, chainNest_eval h n, Except.ok_bind']
    rfl

theorem chainNest_steps (h : Host) : ∀ n st, 2 ^ n ≤ measE h (· + ·) (chainNest n) st
  | 0, _ => by simp [chainNest, measE]
  | n + 1, st => by
    have ih := chainNest_steps h n st
    have h5 : evalExpr h (.num 5) st = .ok (.num (some 5), st) := rfl
    have hc : chainCmp .lt (.num (some 1)) (.num (some 5)) = .ok true := rfl
    simp only [chainNest, measE, measA, thenN, chainNest_eval h n, h5, hc, Nat.pow_succ]
    omega

/-- **G5 counterexample.** The brief's bound "number of evaluation steps ≤ `p.size`" is false:
`chainNest n` has size `6n + 1` and typechecks, but running it takes at least `2^n` steps,
whatever the host, schema, options and heap. The cause is that a chained comparison
`e < a and > b` evaluates `e` twice, as C# does (the expression node is reused in
`AndAlso(e < a, e > b)`). Nesting one inside the left operand of another doubles the work at
each level. Every effect inside `e` (property reads, host calls) is repeated as well. -/
theorem G5_cex_chained (h : Host) (S : Schema) (o : Opts) (heap : Heap) (n : Nat) :
    (Program.expr (chainNest n)).size = 6 * n + 1 ∧
      2 ^ n ≤ runSteps h S o heap (.expr (chainNest n)) := by
  refine ⟨chainNest_size n, ?_⟩
  unfold runSteps measRun
  simp only [typecheck, chainNest_tc, Except.ok_bind']
  exact chainNest_steps h n _

/-! ## G6: values can grow exponentially -/

/-- `a = a + a`. -/
def dbl : Stmt := .assign (.var "a") (.binary .add (.var "a") (.var "a"))

/-- `let a = 'xx'; a = a + a; …(n times)…; return a`. -/
def dblProg (n : Nat) : Program :=
  .block (.letDecl "a" (.str "xx") :: (List.replicate n dbl ++ [.ret (.var "a")]))

theorem sizeList_append (l1 l2 : List Stmt) :
    Stmt.sizeList (l1 ++ l2) = Stmt.sizeList l1 + Stmt.sizeList l2 := by
  induction l1 with
  | nil => simp [Stmt.sizeList]
  | cons s ss ih => simp only [List.cons_append, Stmt.sizeList, ih]; omega

theorem sizeList_dbl (n : Nat) : Stmt.sizeList (List.replicate n dbl) = 5 * n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [List.replicate_succ, Stmt.sizeList, ih]
    simp only [dbl, Stmt.size, Expr.size]
    omega

theorem dblProg_size (n : Nat) : (dblProg n).size = 5 * n + 5 := by
  simp only [dblProg, Program.size, Stmt.sizeList, sizeList_append, sizeList_dbl]
  simp only [Stmt.size, Expr.size]
  omega

theorem tcBlock_cons_of_ne (h : Host) (S : Schema) (s : Stmt) (rest : List Stmt) (ts : TState)
    (hne : rest ≠ []) :
    tcBlock h S (s :: rest) ts = (do let (_, ts') ← tcStmt h S s ts; tcBlock h S rest ts') := by
  cases rest with
  | nil => exact absurd rfl hne
  | cons _ _ => rfl

/-- The compile-time state after `let a = 'xx'` under `Opts.defImm`. -/
def dblTs : TState := ⟨false, true, [("a", .str)]⟩

theorem dbl_tc : tcStmt Host.sample Schema.sample dbl dblTs = .ok (.val .str, dblTs) := rfl

theorem dbl_tcBlock : ∀ n, tcBlock Host.sample Schema.sample
    (List.replicate n dbl ++ [.ret (.var "a")]) dblTs = .ok (.void, dblTs)
  | 0 => rfl
  | n + 1 => by
    rw [List.replicate_succ, List.cons_append,
      tcBlock_cons_of_ne _ _ _ _ _ (by simp), dbl_tc, Except.ok_bind']
    exact dbl_tcBlock n

theorem dblProg_tc (n : Nat) :
    typecheck Host.sample Schema.sample Opts.defImm (dblProg n) = .ok [("a", .str)] := by
  simp only [typecheck, dblProg]
  rw [tcBlock_cons_of_ne _ _ _ _ _ (by simp)]
  have : tcStmt Host.sample Schema.sample (.letDecl "a" (.str "xx"))
      ⟨(ActiveOpts.ofOpts Opts.defImm).isMutable, (ActiveOpts.ofOpts Opts.defImm).canEnableMutable, []⟩ =
      .ok (.val .str, dblTs) := rfl
  simp only [this, Except.ok_bind', dbl_tcBlock]
  rfl

theorem binOp_addStr (h : Host) (a b : String) (st : State) :
    binOp h .add (.str (some a)) (.str (some b)) st = .ok (.str (some (a ++ b)), st) := by
  simp [binOp, Value.unify, Value.isUntyped, ret, strD]

theorem dbl_exec (h : Host) : ∀ (n : Nat) (st : State) (s : String),
    st.heap.objs 0 "a" = none → st.lookup "a" = some (.str (some s)) →
    ∃ s' st', execBlock h (List.replicate n dbl ++ [.ret (.var "a")]) st =
      .ok (some (.str (some s')), st') ∧ s'.length = 2 ^ n * s.length
  | 0, st, s, hroot, ha => by
    refine ⟨s, st, ?_, by simp⟩
    simp [execBlock, execStmt, evalExpr, hroot, ha, ret]
    rfl
  | n + 1, st, s, hroot, ha => by
    have ha0 : st.env.lookup "a" = some (.str (some s)) := ha
    have hexec : execStmt h dbl st = .ok (none, st.bind "a" (.str (some (s ++ s)))) := by
      simp [execStmt, dbl, execAssign, isMemberLhs, hroot, evalExpr, binOp_addStr, ha0,
        State.lookup, Value.sameCtor, ret]
    have hroot' : (st.bind "a" (.str (some (s ++ s)))).heap.objs 0 "a" = none := hroot
    have ha' : (st.bind "a" (.str (some (s ++ s)))).lookup "a" = some (.str (some (s ++ s))) := by
      simp [State.lookup, State.bind_lookup]
    obtain ⟨s', st', he, hl⟩ := dbl_exec h n _ (s ++ s) hroot' ha'
    refine ⟨s', st', ?_, ?_⟩
    · rw [List.replicate_succ, List.cons_append]
      simp only [execBlock, hexec, Except.ok_bind']
      exact he
    · rw [hl, String.length_append, Nat.pow_succ, Nat.mul_assoc, Nat.two_mul]

/-- **G6 counterexample (exponential growth).** `dblProg n` (`let a = 'xx'` followed by `n`
copies of `a = a + a`, then `return a`) has size `5n + 5` and typechecks, and it returns a
string of length `2^(n+1)`. A script's memory use is therefore not bounded by any polynomial
in its length: each self-concatenation doubles the value. This holds under every mutability
mode (`a` is a local variable). -/
theorem G6_cex_exponential (n : Nat) :
    (dblProg n).size ≤ 10 * n + 10 ∧
      2 ^ n ≤ resultSize (run Host.sample Schema.sample Opts.defImm Heap.sample (dblProg n)) := by
  refine ⟨by rw [dblProg_size]; omega, ?_⟩
  let st0 : State :=
    { env := [("a", Ty.str.missing)], heap := Heap.sample, opts := ActiveOpts.ofOpts Opts.defImm,
      trace := [], schema := Schema.sample, tys := [("a", .str)] }
  let st1 := st0.bind "a" (.str (some "xx"))
  have hroot : st1.heap.objs 0 "a" = none := rfl
  have ha : st1.lookup "a" = some (.str (some "xx")) := by simp [st1, State.lookup, State.bind_lookup]
  obtain ⟨s', st', he, hl⟩ := dbl_exec Host.sample n st1 "xx" hroot ha
  have hlet : execStmt Host.sample (.letDecl "a" (.str "xx")) st0 = .ok (none, st1) := rfl
  have hrun : run Host.sample Schema.sample Opts.defImm Heap.sample (dblProg n) =
      execBlock Host.sample (.letDecl "a" (.str "xx") :: (List.replicate n dbl ++ [.ret (.var "a")])) st0 := by
    unfold run
    simp only [dblProg_tc, Except.ok_bind']
    rfl
  rw [hrun, execBlock, hlet, Except.ok_bind']
  simp only [he, resultSize, Value.size]
  have h2 : "xx".length = 2 := rfl
  rw [hl, h2]
  omega

/-- `'x' * k`. -/
def repeatProg (k : Nat) : Program := .expr (.binary .mul (.str "x") (.num (Dec.ofNat k)))

theorem length_foldl_replicate (x : String) : ∀ (k : Nat) (acc : String),
    (List.foldl (· ++ ·) acc (List.replicate k x)).length = acc.length + k * x.length
  | 0, acc => by simp
  | k + 1, acc => by
    rw [List.replicate_succ, List.foldl_cons, length_foldl_replicate x k, String.length_append,
      Nat.succ_mul]
    omega

theorem length_join_replicate (x : String) (k : Nat) :
    (String.join (List.replicate k x)).length = k * x.length := by
  rw [String.join, length_foldl_replicate]
  simp

/-- **G6 counterexample (repetition).** `'x' * k` has size 3 for every `k`, typechecks, and
returns a string of length `k`, for any `k` up to `Int32.MaxValue` (`Enumerable.Repeat`,
Types/SimpraString.cs:37-39). So even without self-concatenation, the size of a result is not
bounded by the size of the program: one literal sets it. -/
theorem G6_cex_repeat (h : Host) (S : Schema) (o : Opts) (heap : Heap) (k : Nat)
    (hk : k ≤ 2147483647) :
    (repeatProg k).size = 3 ∧ resultSize (run h S o heap (repeatProg k)) = k := by
  refine ⟨rfl, ?_⟩
  have hnum : checkedNum (Dec.ofNat k) = .ok (.num (some (Dec.ofNat k))) := by
    rw [checkedNum_eq, if_pos (by simp [Dec.ofNat, Dec.maxAbs]; omega)]
  have hint : toInt32 (Dec.ofNat k) = .ok (k : Int) := by
    rw [toInt32_eq, if_pos (by simp [Dec.ofNat]; omega)]
    simp [Dec.ofNat]
  unfold run
  simp only [repeatProg, typecheck, tcExpr]
  simp only [binTy, arithSig, bind, Except.bind, pure, Except.pure]
  simp only [evalExpr, hnum, Except.ok_bind']
  have hk0 : ¬ ((k : Int) < 0) := by omega
  have hx : "x".length = 1 := rfl
  simp [binOp, Value.unify, Value.isUntyped, hint, ret, resultSize, Value.size, hk0,
    length_join_replicate, hx]

/-! ## G1: host functions widen the reachable set -/

/-- A host whose function `f()` returns object 7 (declared as a `Model`). -/
def hostObj : Host where
  fn := fun f _ => if f = "f" then .ok (.obj (some 7)) else .error (.hostThrew f)
  regex := fun _ _ _ => .ok false
  culture := ⟨"invariant"⟩
  fnSig := fun f ts => if f = "f" && ts == [] then some (.obj "Model") else none

/-- Two `Model` objects, the root 0 and object 7, each with `Amount = 50` and `Values = list 0`
(`[1]`). Nothing links the root to object 7. -/
def g1Heap : Heap where
  lists := fun r => if r = 0 then [.num (some 1)] else []
  objs := fun o p =>
    if (o = 0 || o = 7) && p = "Amount" then some (.num (some 50))
    else if (o = 0 || o = 7) && p = "Values" then some (.list (some 0))
    else none
  next := 1

/-- Object kinds of `g1Heap`: objects 0 and 7 are `Model`s. -/
def g1Kind (o : ObjId) : Option Ty := if o = 0 || o = 7 then some (.obj "Model") else none

/-- `f().Amount`. -/
def g1Prog : Program := .expr (.member (.call "f" []) "Amount")

theorem g1Heap_conforms : g1Heap.conformsVia Schema.sample g1Kind := by
  refine ⟨?_, ⟨?_, ?_⟩, by simp [g1Kind, Schema.sample], ?_⟩
  · exact Heap.sample_conforms.1
  · intro o p v hv
    simp only [g1Heap] at hv
    split at hv
    · cases hv; trivial
    · split at hv
      · cases hv; simp [Value.refBelow, g1Heap]
      · cases hv
  · intro r hr x hx
    simp [g1Heap] at hr
    subst hr
    simp [g1Heap] at hx
    subst hx; trivial
  · intro o
    by_cases h07 : (o = 0 || o = 7) = true
    · simp only [g1Kind, h07, if_true]
      intro p
      by_cases ha : p = "Amount"
      · subst ha
        simp only [Schema.sample, g1Heap]
        simp only [if_true, h07, decide_true, Bool.true_and]
        exact ⟨_, rfl, trivial⟩
      · by_cases hv : p = "Values"
        · subst hv
          simp only [Schema.sample, g1Heap]
          simp only [if_true, h07, decide_true, Bool.true_and, Bool.and_true]
          refine ⟨_, rfl, ?_⟩
          intro x hx
          simp at hx
          subst hx; trivial
        · simp [Schema.sample, g1Heap, ha, hv]
    · simp only [g1Kind, h07]
      simp

theorem hostObj_conforms : hostObj.fnConforms g1Kind g1Heap.lists g1Heap.next ∧ hostObj.sigWf := by
  refine ⟨⟨?_, ?_, ?_, ?_⟩, ?_⟩
  · intro f tys t args v hs hf
    simp only [hostObj] at hs hf
    split at hf
    · cases hf
      split at hs
      · cases hs; simp [Ty.admits, g1Kind]
      · cases hs
    · cases hf
  · intro f args v hf
    simp only [hostObj] at hf
    split at hf
    · cases hf; trivial
    · cases hf
  · intro f args e hf
    simp only [hostObj] at hf
    split at hf
    · cases hf
    · cases hf; exact ⟨f, rfl⟩
  · intro s p ic e hr
    simp [hostObj] at hr
  · intro f ts t hs
    simp only [hostObj] at hs
    split at hs
    · cases hs; rfl
    · cases hs

theorem g1Heap_reach : ∀ {n : Node}, Reach modelRoot g1Heap n → n = .obj 0 ∨ n = .ref 0 := by
  intro n hn
  induction hn with
  | root hr => exact Or.inl hr
  | @prop o p v n _ hv hnode ih =>
    rcases ih with h0 | h0 <;> cases h0
    simp only [g1Heap] at hv
    split at hv
    · cases hv; simp [Value.node] at hnode
    · split at hv
      · cases hv; simp [Value.node] at hnode; exact Or.inr hnode.symm
      · cases hv
  | @elem r x n _ hx hnode ih =>
    rcases ih with h0 | h0 <;> cases h0
    simp [g1Heap] at hx
    subst hx; simp [Value.node] at hnode

/-- **G1 counterexample (host objects).** The literal ruling "property reads only on objects
reachable from the root" is false when a host function returns an object, even under all the
hypotheses of G10: the heap conforms to `Schema.sample` (objects 0 and 7 are both `Model`s), the
host conforms to its signatures, and `f() : Model` is well formed. Yet `f().Amount` typechecks
and reads `Amount` of object 7, which is not reachable from the model root. This is why
`G1_capability` counts host results as roots; `G1_capability_rootOnly` recovers the ruling for
hosts that return no objects or lists. -/
theorem G1_cex_hostObject :
    g1Heap.conformsVia Schema.sample g1Kind ∧
    hostObj.fnConforms g1Kind g1Heap.lists g1Heap.next ∧ hostObj.sigWf ∧
    (∃ v st, run hostObj Schema.sample Opts.defImm g1Heap g1Prog = .ok (v, st) ∧
      Effect.readProp 7 "Amount" ∈ st.trace) ∧ ¬ Reach modelRoot g1Heap (.obj 7) := by
  refine ⟨g1Heap_conforms, hostObj_conforms.1, hostObj_conforms.2,
    ⟨_, _, rfl, by simp [State.emit]⟩, fun h7 => ?_⟩
  rcases g1Heap_reach h7 with h | h <;> cases h

/-! ## G2: without conformance, a model list can be written -/

/-- Root `Model` with one dictionary property `D : dict num` (`Dictionary<string, decimal>`). -/
def g2Schema : Schema where
  root := "Model"
  props := fun c p => if c = "Model" && p = "D" then some (.dict .num true) else none

/-- `D` is object 1, whose key `"k"` holds **list 0** (`[1]`) although the schema says the
dictionary holds numbers: the heap does not conform. -/
def g2Heap : Heap where
  lists := fun r => if r = 0 then [.num (some 1)] else []
  objs := fun o p =>
    if o = 0 && p = "D" then some (.obj (some 1))
    else if o = 1 && p = "k" then some (.list (some 0))
    else none
  next := 1

/-- `D['k'] += 4`. -/
def g2Prog : Program := .block [.compound (.index (.var "D") (.str "k")) .add (.num 4)]

def g2Opts : Opts := { caseSensitive := true, mutability := .immutable }

/-- The trace of a run (empty after an error). -/
def traceOf : Except Err (Option Value × State) → Trace
  | .ok (_, st) => st.trace
  | .error _ => []

/-- **G2 counterexample (non-conforming heap).** The list half of G2 needs the conformance
hypotheses of G10. On a heap whose dictionary holds a list where the schema says `num`,
`D['k'] += 4` under `Immutable` typechecks, and the dictionary read returns the model's list
uncopied, so `+=` writes list 0 in place. List 0 is reachable from the model root
(root → `D` → `"k"`). This is a model artifact: in C# a `Dictionary<string, decimal>` cannot hold
a list, which is exactly what conformance states; `G2_immutable` holds for every conforming
heap. -/
theorem G2_cex_nonConforming :
    ImmutableMode g2Opts g2Prog ∧
    traceOf (run Host.sample g2Schema g2Opts g2Heap g2Prog) =
      [.readProp 0 "D", .readProp 1 "k", .writeList 0] ∧
    listAfter 0 (run Host.sample g2Schema g2Opts g2Heap g2Prog) = [.num (some 1), .num (some 4)] ∧
    Reach modelRoot g2Heap (.ref 0) := by
  refine ⟨Or.inl rfl, by decide, by decide, ?_⟩
  have h1 : Reach modelRoot g2Heap (.obj 1) :=
    Reach.prop (p := "D") (v := .obj (some 1)) (Reach.root rfl) rfl rfl
  exact Reach.prop (p := "k") (v := .list (some 0)) h1 rfl rfl

/-! ## Task 7 findings reproduced by the model (findings table in formal/GUARANTEES.md) -/

/-- **G2 finding (silent drop).** On the corpus heap under `Immutable`, an index write to the
model list property `Values` is accepted, goes to a fresh copy and is lost: `Values[1] = 9;
return Values[1]` returns 1. C#: `ImmutabilityTests.Finding_G2_ModelListWriteSilentlyDropped`. -/
theorem G2_finding_modelListIndexWriteDropped :
    retOf (Conformance.go (.block [.assign (.index (.var "Values") (Conformance.n 1)) (Conformance.n 9),
      .ret (.index (.var "Values") (Conformance.n 1))])) = some (some (.num (some 1))) := by
  decide

/-- **G2 finding (silent drop).** `Values += 4; return length(Values)` returns 3 under
`Immutable`: the append goes to a copy. -/
theorem G2_finding_modelListAppendDropped :
    retOf (Conformance.go (.block [.compound (.var "Values") .add (Conformance.n 4),
      .ret (.call "length" [.var "Values"])])) = some (some (.num (some 3))) := by
  decide

/-- **G16 (value-type default, matches C#).** On the corpus heap `Transfer.Customer` is null.
`Customer2.Id` is a non-nullable `int`, so `Transfer.Customer.Id` reads as a present
`default(int)` = 0 and `has value` is true, as in C#
(`ErrorWhitelistTests.Finding_G16_NullParentValueTypeMember_IsPresentDefault`). It replaces
Task 7's `G16_model_nullParentValueMember_missing`, which recorded the model's old (wrong) side
of this disagreement. -/
theorem G16_corpus_nullParentValueMember_present :
    retOf (Conformance.go (.expr (.hasValue (.member (.member (.var "Transfer") "Customer") "Id")))) =
      some (some (.bool (some true))) ∧
    retOf (Conformance.go (.expr (.member (.member (.var "Transfer") "Customer") "Id"))) =
      some (some (.num (some 0))) ∧
    retOf (Conformance.go (.expr (.hasValue (.member (.member (.var "Transfer") "Customer") "Name")))) =
      some (some (.bool (some false))) := by
  decide

/-- **G15 (value-type dictionary default, matches C#).** On the corpus heap `Rates` is a
`Dictionary<string, decimal>`; the missing key `'zz'` reads as a present 0 (`has value` true), as
in C# (`ErrorWhitelistTests.Finding_G15_MissingKeyOfValueTypeDictionary_IsPresentDefault`). -/
theorem G15_corpus_valueDictMissingKey_present :
    retOf (Conformance.go (.expr (.hasValue (.index (.var "Rates") (.str "zz"))))) =
      some (some (.bool (some true))) ∧
    retOf (Conformance.go (.expr (.index (.var "Rates") (.str "zz")))) = some (some (.num (some 0))) := by
  decide

end Simpra
