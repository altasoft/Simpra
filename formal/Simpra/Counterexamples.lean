import Simpra.Theorems.Resources
import Simpra.Theorems.Capability
import Simpra.Conformance
/-!
# Counterexamples (G1, G2, G5, G6) and Task 7 findings

Concrete programs that refute a bound one might expect. Each one typechecks, so it is a program
the C# library accepts and runs.
-/
namespace Simpra

/-! ## G5: nested chained comparisons (finding F5, fixed)

Before the fix, a chained comparison `e < a and > b` evaluated `e` twice (C# reused the node in
`AndAlso(e < a, e > b)`, and the model copied that). Nesting one inside the left operand of
another doubled the work at each level, and the former theorem `G5_cex_chained` proved
`2 ^ n ≤ runSteps (chainNest n)` for programs of size `6n + 1`. C# now evaluates `e` once into a
temporary (`HandleChainedComparison`), so does the model, and the same programs run in linear
time: `G5_chained_linear`. -/

/-- `chainNest 0 = 1`, `chainNest (n+1) = when chainNest n < 5 and > 0 then 1 else 1 end`. -/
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

/-- **G5, the former counterexample, fixed (F5).** `chainNest n` has size `6n + 1`, typechecks, and
now runs in at most `6n + 1` steps, whatever the host, schema, options and heap. Before the fix it
took at least `2 ^ n` steps (`G5_cex_chained`), and every host call inside the operand was
repeated as often (C# test `EvaluationCountTests.Guarantee_G5_ChainedComparison_EvaluatesLeftOperandOnce`). -/
theorem G5_chained_linear (h : Host) (S : Schema) (o : Opts) (heap : Heap) (n : Nat) :
    (Program.expr (chainNest n)).size = 6 * n + 1 ∧
      runSteps h S o heap (.expr (chainNest n)) ≤ 6 * n + 1 := by
  have hs : (Program.expr (chainNest n)).size = 6 * n + 1 := by
    simp only [Program.size, chainNest_size]
  exact ⟨hs, hs ▸ G5_steps_size h S o heap _⟩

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

theorem badListWrite_dbls (vars : List (String × Ty)) : ∀ n,
    Stmt.badListWriteList Host.sample Schema.sample vars (List.replicate n dbl ++ [.ret (.var "a")]) = false
  | 0 => rfl
  | n + 1 => by
    rw [List.replicate_succ, List.cons_append]
    simp only [Stmt.badListWriteList, badListWrite_dbls vars n, Bool.or_false]
    rfl

theorem dblProg_tc (n : Nat) :
    typecheck Host.sample Schema.sample Opts.defImm (dblProg n) = .ok [("a", .str)] := by
  -- no `$mutable on` in a nested block (the check of finding F6)
  have hnm : (Stmt.letDecl "a" (.str "xx") :: (List.replicate n dbl ++ [.ret (.var "a")])).any
      Stmt.nestedMutOn = false := by
    simp [List.any_append, Stmt.nestedMutOn, dbl]
  -- no in-place write to a non-local list (the check of finding F10)
  have hlw : Stmt.badListWriteList Host.sample Schema.sample dblTs.vars
      (Stmt.letDecl "a" (.str "xx") :: (List.replicate n dbl ++ [.ret (.var "a")])) = false := by
    simp only [Stmt.badListWriteList, badListWrite_dbls, Bool.or_false]
    rfl
  simp only [typecheck, dblProg, hnm, Bool.and_false]
  rw [tcBlock_cons_of_ne _ _ _ _ _ (by simp)]
  have : tcStmt Host.sample Schema.sample (.letDecl "a" (.str "xx"))
      ⟨(ActiveOpts.ofOpts Opts.defImm).isMutable, (ActiveOpts.ofOpts Opts.defImm).canEnableMutable, []⟩ =
      .ok (.val .str, dblTs) := rfl
  simp only [this, Except.ok_bind', dbl_tcBlock]
  simp only [bind, Except.bind, pure, Except.pure, hlw]
  rfl

/-- **G6 (concatenation is bounded).** A string concatenation that succeeds returns a string of at
most `maxValueSize` characters, whatever its operands (findings F2, F3, fixed: the size is checked
before the string is built; C# `ValueSizeLimit.Check`). -/
theorem G6_concat_bounded (h : Host) (a b : Option String) (st st' : State) (v : Value)
    (he : binOp h .add (.str a) (.str b) st = .ok (v, st')) :
    ∃ c, v = .str (some c) ∧ c.length ≤ maxValueSize := by
  simp only [binOp, Value.unify, Value.isUntyped, ret, strD] at he
  cases hcs : checkSize ((a.getD "").length + (b.getD "").length) with
  | error e => simp [hcs] at he
  | ok u =>
    simp [hcs] at he
    obtain ⟨rfl, rfl⟩ := he
    refine ⟨_, rfl, ?_⟩
    simp only [checkSize] at hcs
    split at hcs
    · simp only [String.length_append]; assumption
    · cases hcs

theorem binOp_addStr (h : Host) (a b : String) (st : State) (hs : a.length + b.length ≤ maxValueSize) :
    binOp h .add (.str (some a)) (.str (some b)) st = .ok (.str (some (a ++ b)), st) := by
  simp [binOp, Value.unify, Value.isUntyped, ret, strD, checkSize, hs]

theorem dbl_exec (h : Host) : ∀ (n : Nat) (st : State) (s : String),
    st.heap.objs 0 "a" = none → st.lookup "a" = some (.str (some s)) → 2 ^ n * s.length ≤ maxValueSize →
    ∃ s' st', execBlock h (List.replicate n dbl ++ [.ret (.var "a")]) st =
      .ok (some (.str (some s')), st') ∧ s'.length = 2 ^ n * s.length
  | 0, st, s, hroot, ha, _ => by
    refine ⟨s, st, ?_, by simp⟩
    simp [execBlock, execStmt, evalExpr, hroot, ha, ret]
    rfl
  | n + 1, st, s, hroot, ha, hcap => by
    have ha0 : st.env.lookup "a" = some (.str (some s)) := ha
    have h2 : 2 ≤ 2 ^ (n + 1) := by
      have := Nat.one_le_two_pow (n := n)
      rw [Nat.pow_succ]; omega
    have hss : s.length + s.length ≤ maxValueSize := by
      have := Nat.mul_le_mul_right s.length h2
      omega
    have hexec : execStmt h dbl st = .ok (none, st.bind "a" (.str (some (s ++ s)))) := by
      simp [execStmt, dbl, execAssign, isMemberLhs, hroot, evalExpr, binOp_addStr h s s st hss, ha0,
        State.lookup, Value.sameCtor, ret]
    have hroot' : (st.bind "a" (.str (some (s ++ s)))).heap.objs 0 "a" = none := hroot
    have ha' : (st.bind "a" (.str (some (s ++ s)))).lookup "a" = some (.str (some (s ++ s))) := by
      simp [State.lookup, State.bind_lookup]
    have hcap' : 2 ^ n * (s ++ s).length ≤ maxValueSize := by
      rw [String.length_append, ← Nat.two_mul, ← Nat.mul_assoc, ← Nat.pow_succ]
      exact hcap
    obtain ⟨s', st', he, hl⟩ := dbl_exec h n _ (s ++ s) hroot' ha' hcap'
    refine ⟨s', st', ?_, ?_⟩
    · rw [List.replicate_succ, List.cons_append]
      simp only [execBlock, hexec, Except.ok_bind']
      exact he
    · rw [hl, String.length_append, Nat.pow_succ, Nat.mul_assoc, Nat.two_mul]

/-- **G6 (exponential growth, up to the cap).** `dblProg n` (`let a = 'xx'` followed by `n` copies
of `a = a + a`, then `return a`) has size `5n + 5`, typechecks, and, while the result fits the size
limit (`2^(n+1) ≤ maxValueSize`), returns a string of length `2^(n+1)`: the value still doubles
at each step. Beyond the cap the doubling that would exceed it fails with a run-time
`SimpraException` (`G6_concat_bounded`), so no value is larger than `maxValueSize`. (Formerly
`G6_cex_exponential`, without the cap: memory was unbounded, findings F2, F3.) -/
theorem G6_doubling_capped (n : Nat) (hcap : 2 ^ (n + 1) ≤ maxValueSize) :
    (dblProg n).size ≤ 10 * n + 10 ∧
      resultSize (run Host.sample Schema.sample Opts.defImm Heap.sample (dblProg n)) = 2 ^ (n + 1) := by
  refine ⟨by rw [dblProg_size]; omega, ?_⟩
  let st0 : State :=
    { env := [("a", Ty.str.missing)], heap := Heap.sample, opts := ActiveOpts.ofOpts Opts.defImm,
      trace := [], schema := Schema.sample, tys := [("a", .str)] }
  let st1 := st0.bind "a" (.str (some "xx"))
  have hroot : st1.heap.objs 0 "a" = none := rfl
  have ha : st1.lookup "a" = some (.str (some "xx")) := by simp [st1, State.lookup, State.bind_lookup]
  have hxx : 2 ^ n * "xx".length ≤ maxValueSize := by
    have : "xx".length = 2 := rfl
    rw [this, Nat.mul_comm, ← Nat.pow_succ']; exact hcap
  obtain ⟨s', st', he, hl⟩ := dbl_exec Host.sample n st1 "xx" hroot ha hxx
  have hlet : execStmt Host.sample (.letDecl "a" (.str "xx")) st0 = .ok (none, st1) := rfl
  have hrun : run Host.sample Schema.sample Opts.defImm Heap.sample (dblProg n) =
      execBlock Host.sample (.letDecl "a" (.str "xx") :: (List.replicate n dbl ++ [.ret (.var "a")])) st0 := by
    unfold run
    simp only [dblProg_tc, Except.ok_bind']
    rfl
  rw [hrun, execBlock, hlet, Except.ok_bind']
  simp only [he, resultSize, Value.size]
  have h2 : "xx".length = 2 := rfl
  rw [hl, h2, Nat.pow_succ]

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

/-- **G6 (repetition is bounded).** `'x' * k` has size 3 for every `k` and typechecks. For `k` up to
`maxValueSize` it returns a string of length `k`; for a larger `k` (up to `Int32.MaxValue`) it fails
with a run-time `SimpraException` before the string is built, so its result size is 0. (Formerly
`G6_cex_repeat`: the result had length `k` for every `k`, e.g. 2 000 000 000 characters (4 GB) from
three tokens; finding F3.) -/
theorem G6_repeat_bounded (h : Host) (S : Schema) (o : Opts) (heap : Heap) (k : Nat)
    (hk : k ≤ 2147483647) :
    (repeatProg k).size = 3 ∧
      resultSize (run h S o heap (repeatProg k)) = if k ≤ maxValueSize then k else 0 := by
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
  by_cases hcap : k ≤ maxValueSize
  · simp [binOp, Value.unify, Value.isUntyped, hint, ret, resultSize, Value.size, hk0,
      length_join_replicate, hx, checkSize, hcap]
  · simp [binOp, Value.unify, Value.isUntyped, hint, ret, resultSize, hk0, hx, checkSize, hcap]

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

/-- **G2 (F10, fixed) on the corpus heap.** Under `Immutable`, an index write or an append to the
model list property `Values` is rejected at compile time. Before the fix both were accepted, went
to a fresh copy and were lost (`Values[1] = 9; return Values[1]` returned 1, `Values += 4; return
length(Values)` returned 3). C#: `ImmutabilityTests.Guarantee_G2_ModelListWrite_IsRejected`. -/
theorem G2_modelListWriteRejected_corpus :
    errOf (Conformance.go (.block [.assign (.index (.var "Values") (Conformance.n 1)) (Conformance.n 9),
      .ret (.index (.var "Values") (Conformance.n 1))])) = some (modelListWrite "list") ∧
    errOf (Conformance.go (.block [.compound (.var "Values") .add (Conformance.n 4),
      .ret (.call "length" [.var "Values"])])) = some (modelListWrite "list") := by
  decide

/-- **G16 (value-type default, matches C#).** On the corpus heap `Transfer.Customer` is null.
`Customer2.Id` is a non-nullable `int`, so `Transfer.Customer.Id` reads as a present
`default(int)` = 0 and `has value` is true, as in C#
(`ErrorWhitelistTests.Guarantee_G16_NullParentValueTypeMember_IsDefault`). It replaces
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
in C# (`ErrorWhitelistTests.Guarantee_G15_MissingKeyOfValueTypeDictionary_IsDefault`). -/
theorem G15_corpus_valueDictMissingKey_present :
    retOf (Conformance.go (.expr (.hasValue (.index (.var "Rates") (.str "zz"))))) =
      some (some (.bool (some true))) ∧
    retOf (Conformance.go (.expr (.index (.var "Rates") (.str "zz")))) = some (some (.num (some 0))) := by
  decide

end Simpra
