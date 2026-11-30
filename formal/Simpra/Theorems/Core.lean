import Simpra.Theorems.TcStatic
/-!
# Core safety theorems

Statements of the guarantees G3, G4, G11, G12, G14–G19 over the model, plus G17 (the error
whitelist) as a corollary of G10 (`Simpra/Theorems/Soundness.lean`, `G10_typeSound`).

Hypotheses used throughout:
* `heap.conformsVia S kind`: the heap matches the schema, with the object kinds `kind`
  (`Heap.conforms S heap ↔ ∃ kind, heap.conformsVia S kind`, `Heap.conforms_iff`);
* `h.fnConforms kind heap.lists heap.next`: host results have their declared types, host
  failures are `hostThrew`, regex failures are a timeout or `RegexParseException`;
* `h.sigWf`: host signatures are well-formed result types (as `Schema.wf` for properties).
-/
namespace Simpra

/-! ## The G10 hypotheses are satisfiable -/

/-- The hypotheses of `G10_typeSound` and `G17_errorWhitelist` are not vacuous: the sample heap,
schema and host of the test suite satisfy all three. -/
theorem G10_hypotheses_satisfiable :
    ∃ kind, Heap.sample.conformsVia Schema.sample kind ∧
      Host.sample.fnConforms kind Heap.sample.lists Heap.sample.next ∧ Host.sample.sigWf := by
  obtain ⟨kind, hk⟩ := (Heap.conforms_iff _ _).mp Heap.sample_conforms
  refine ⟨kind, hk, Host.sample_fnConforms _ _ _, ?_⟩
  intro f ts t ht
  simp only [Host.sample] at ht
  split at ht
  · cases ht; rfl
  · split at ht
    · cases ht; rfl
    · cases ht

/-! ## G4: termination -/

/-- **G4 (termination).** `run` is a total Lean function: for every host, schema, options, heap
and program there is a result. This statement is trivial *because* the guarantee is carried by
the definition: the evaluator (`evalExpr`, `execStmt`, …) and the typecheck are defined by
structural recursion on the program (`termination_by structural`), with no loops, no recursion
in the language and no user functions, so Lean's kernel has already certified that every
evaluation terminates. Host functions and the regex are total functions in the model (H1/H2);
termination is not a time bound (regex `matches` can be slow, see G4/G5 in the spec). -/
theorem G4_terminates (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program) :
    ∃ r, run h S o heap p = r := ⟨_, rfl⟩

/-! ## G11: determinism -/

/-- **G11 (determinism).** `run` is a function of its inputs: the same host `h` (including its
culture, host functions and regex), schema, options, heap and program always give the same
result. Determinism is relative to `h`: in C#, `string()`/`number()`/`date()` use
`InvariantCulture`, which the model hard-codes (`fmtDec`, `parseNumber`, `parseDate`), and no
evaluator function reads `Host.culture`; host functions are pure functions in the model (H1). -/
theorem G11_deterministic (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    {r₁ r₂ : Except Err (Option Value × State)}
    (h₁ : run h S o heap p = r₁) (h₂ : run h S o heap p = r₂) : r₁ = r₂ :=
  h₁ ▸ h₂ ▸ rfl

/-! ## Typecheck prefixes -/

/-- The compile-time state `typecheck` starts a block with. -/
def TState.init (o : Opts) : TState :=
  ⟨(ActiveOpts.ofOpts o).isMutable, (ActiveOpts.ofOpts o).canEnableMutable, []⟩

/-- Checking a block that starts with a prefix that checks: the rest is checked from the
prefix's final state. -/
theorem tcBlock_append (h : Host) (S : Schema) : ∀ (pre : List Stmt) (ts : TState) (b : BTy)
    (ts1 : TState) (rest : List Stmt), tcBlock h S pre ts = .ok (b, ts1) → rest ≠ [] →
    tcBlock h S (pre ++ rest) ts = tcBlock h S rest ts1
  | [], ts, b, ts1, rest, hp, _ => by
    simp only [tcBlock] at hp; cases hp; rfl
  | s :: ss, ts, b, ts1, rest, hp, hr => by
    simp only [tcBlock] at hp
    obtain ⟨⟨t, ts'⟩, hs, hp⟩ := bind_ok hp
    have hne : ss ++ rest ≠ [] := by simp [hr]
    simp only [List.cons_append, tcBlock, hs, Except.ok_bind']
    cases ss with
    | nil =>
      cases hp
      cases rest with
      | nil => exact absurd rfl hr
      | cons r rs => rfl
    | cons s' ss' =>
      have := tcBlock_append h S (s' :: ss') ts' b ts1 rest hp hr
      revert this hne
      generalize (s' :: ss') ++ rest = l
      intro hne hl
      cases l with
      | nil => exact absurd rfl hne
      | cons a l => exact hl

/-- A typecheck failure is a `run` failure with the same error. -/
theorem run_of_typecheck_error {h S o heap p e} (he : typecheck h S o p = .error e) :
    run h S o heap p = .error e := by
  unfold run; rw [he]; rfl

/-- A block whose prefix typechecks and whose remainder fails to typecheck with a compile-time
error fails to run with a compile-time error: the remainder's, or the one for a nested
`$mutable on` (finding F6), which `typecheck` checks first. -/
theorem run_prefix_error {h : Host} {S : Schema} {o : Opts} {heap : Heap} {pre rest : List Stmt}
    {b : BTy} {ts1 : TState} {m : String}
    (hpre : tcBlock h S pre (TState.init o) = .ok (b, ts1)) (hrest : rest ≠ [])
    (herr : tcBlock h S rest ts1 = .error (.compile m)) :
    ∃ m', run h S o heap (.block (pre ++ rest)) = .error (.compile m') := by
  have htc : ∃ m', typecheck h S o (.block (pre ++ rest)) = .error (.compile m') := by
    simp only [typecheck]
    split
    · exact ⟨_, rfl⟩
    · have := tcBlock_append h S pre (TState.init o) b ts1 rest hpre hrest
      simp only [TState.init] at this
      rw [this, herr]
      exact ⟨m, rfl⟩
  obtain ⟨m', h'⟩ := htc
  exact ⟨m', run_of_typecheck_error h'⟩

/-! ## G3: `$mutable on` under `Immutable` -/

/-- **G3.** Under `Mutability.immutable`, a block containing `$mutable on` fails with a
compile-time `SimpraException` (`Err.compile`), provided the statements before the directive
typecheck. The proviso is needed because C# rejects at the *first* failure in visit order: a
type error earlier in the program is reported instead (for example `let y = not 5; $mutable on`
is an `InvalidOperationException`, `Err.reject`). The directive is rejected even when it sits
in code that never runs, because the check is at compile time. -/
theorem G3_mutableRejected (h : Host) (S : Schema) (heap : Heap) (cs : Bool) (pre post : List Stmt)
    (b : BTy) (ts1 : TState)
    (hpre : tcBlock h S pre (TState.init ⟨cs, .immutable⟩) = .ok (b, ts1)) :
    ∃ m, run h S ⟨cs, .immutable⟩ heap (.block (pre ++ .directive .mutable true :: post)) =
      .error (.compile m) := by
  have hf := tcBlock_facts h S pre _ b ts1 hpre
  have hce : ts1.canEnable = false := by rw [hf.2.1]; rfl
  refine run_prefix_error (m := "Cannot enable mutable state in this context") hpre (by simp) ?_
  unfold tcBlock
  unfold tcStmt
  simp [hce]

/-- A block checked from a state that cannot enable mutability fails at a `$mutable on` that
follows a prefix that checks. -/
theorem tcBlock_mutableRejected (h : Host) (S : Schema) (ts : TState) (hce : ts.canEnable = false)
    (pre post : List Stmt) (b : BTy) (ts1 : TState) (hpre : tcBlock h S pre ts = .ok (b, ts1)) :
    tcBlock h S (pre ++ .directive .mutable true :: post) ts =
      .error (.compile "Cannot enable mutable state in this context") := by
  have hf := tcBlock_facts h S pre ts b ts1 hpre
  have hce1 : ts1.canEnable = false := by rw [hf.2.1]; exact hce
  rw [tcBlock_append h S pre ts b ts1 _ hpre (by simp)]
  unfold tcBlock
  unfold tcStmt
  simp [hce1]

/-- **G3 (in a branch).** Under `Mutability.immutable`, a `$mutable on` in the then-block of an
`if` (one level deep, after a prefix of the then-block) fails with a compile-time
`SimpraException`, whatever the condition's value: the branch need never run. Provisos as in
`G3_mutableRejected`: the statements before the `if`, its condition and the statements of the
then-block before the directive typecheck (C# visits them first). The `else if` arms, the
`else` block and the statements after the `if` are arbitrary, because the then-block is checked
before them. Deeper nesting and directives in `else`/`else if` blocks are not covered by a
theorem. -/
theorem G3_mutableRejected_inBranch (h : Host) (S : Schema) (heap : Heap) (cs : Bool)
    (pre post bpre bpost : List Stmt) (c : Expr) (rest : List (Expr × List Stmt))
    (els : Option (List Stmt)) (b b' : BTy) (tc : Ty) (ts1 ts2 : TState)
    (hpre : tcBlock h S pre (TState.init ⟨cs, .immutable⟩) = .ok (b, ts1))
    (hc : tcExpr h S ts1.vars c = .ok tc)
    (hbpre : tcBlock h S bpre ts1 = .ok (b', ts2)) :
    ∃ m, run h S ⟨cs, .immutable⟩ heap
        (.block (pre ++ .ifElse ((c, bpre ++ .directive .mutable true :: bpost) :: rest) els :: post)) =
      .error (.compile m) := by
  have hf := tcBlock_facts h S pre _ b ts1 hpre
  have hce : ts1.canEnable = false := by rw [hf.2.1]; rfl
  have hin := tcBlock_mutableRejected h S ts1 hce bpre bpost b' ts2 hbpre
  refine run_prefix_error (m := "Cannot enable mutable state in this context") hpre (by simp) ?_
  unfold tcBlock
  unfold tcStmt
  simp [hc, hin]

/-- **G3, concrete.** `if false then $mutable on end; return 1` under `Immutable` is a
compile-time error, for every host, schema and heap. -/
theorem G3_mutableRejected_deadBranch (h : Host) (S : Schema) (heap : Heap) (cs : Bool) :
    ∃ m, run h S ⟨cs, .immutable⟩ heap
        (.block [.ifElse [(.bool false, [.directive .mutable true])] none, .ret (.num 1)]) =
      .error (.compile m) :=
  G3_mutableRejected_inBranch h S heap cs [] [.ret (.num 1)] [] [] (.bool false) [] none
    .void .void .bool (TState.init ⟨cs, .immutable⟩) (TState.init ⟨cs, .immutable⟩)
    (by simp [tcBlock]) (by simp [tcExpr]) (by simp [tcBlock])

/-! ## G12: scope -/

/-- **G12 (scope): use of an undeclared variable.** A `return x`, where `x` is neither a root
model property nor a variable declared by the (typechecking) prefix, fails with a compile-time
`SimpraException`. As in G3 the prefix must typecheck, since an earlier compile-time error
wins. Reserved words are rejected by the parser (assumption H3) and are not modelled. -/
theorem G12_undeclared (h : Host) (S : Schema) (o : Opts) (heap : Heap) (pre post : List Stmt)
    (x : String) (b : BTy) (ts1 : TState)
    (hpre : tcBlock h S pre (TState.init o) = .ok (b, ts1))
    (hroot : S.props S.root x = none) (hx : ts1.vars.lookup x = none) :
    ∃ m, run h S o heap (.block (pre ++ .ret (.var x) :: post)) = .error (.compile m) := by
  refine run_prefix_error (m := s!"Identifier '{x}' not found. Neither property of a model nor local variable")
    hpre (by simp) ?_
  unfold tcBlock
  unfold tcStmt
  unfold tcExpr
  simp [hroot, hx]

/-- **G12 (scope): no redeclaration.** `let x = e` where `x` is already declared by the prefix
fails with a compile-time `SimpraException` (once `e` itself typechecks; C# visits the right
side first). There is no shadowing: every variable is declared once, for the whole program. -/
theorem G12_noRedeclare (h : Host) (S : Schema) (o : Opts) (heap : Heap) (pre post : List Stmt)
    (x : String) (e : Expr) (t : Ty) (b : BTy) (ts1 : TState)
    (hpre : tcBlock h S pre (TState.init o) = .ok (b, ts1))
    (hx : (ts1.vars.lookup x).isSome = true) (he : tcExpr h S ts1.vars e = .ok t) :
    ∃ m, run h S o heap (.block (pre ++ .letDecl x e :: post)) = .error (.compile m) := by
  have hstep : ∃ m, tcStmt h S (.letDecl x e) ts1 = .error (.compile m) := by
    simp only [tcStmt, he, Except.ok_bind']
    by_cases hr : S.isRoot x = true
    · simp [hr, throw_eq]
    · simp [hr, hx, throw_eq]
  obtain ⟨m, hm⟩ := hstep
  refine run_prefix_error (m := m) hpre (by simp) ?_
  unfold tcBlock
  simp [hm]

/-- **G12 (scope): a model property cannot be redeclared.** `let x = e` where `x` is a root
model property fails with a compile-time `SimpraException`. -/
theorem G12_noRootShadow (h : Host) (S : Schema) (o : Opts) (heap : Heap) (pre post : List Stmt)
    (x : String) (e : Expr) (t : Ty) (b : BTy) (ts1 : TState)
    (hpre : tcBlock h S pre (TState.init o) = .ok (b, ts1))
    (hroot : S.isRoot x = true) (he : tcExpr h S ts1.vars e = .ok t) :
    ∃ m, run h S o heap (.block (pre ++ .letDecl x e :: post)) = .error (.compile m) := by
  refine run_prefix_error (m := s!"Property '{x}' is already declared in model") hpre (by simp) ?_
  unfold tcBlock
  unfold tcStmt
  simp [he, hroot, throw_eq]

/-! ## G14: `$mutable` is compile-time and textual -/

/-- `DefaultImmutable` options. -/
def Opts.defImm : Opts := { caseSensitive := true, mutability := .defaultImmutable }

/-- `if false then $mutable on end; Amount = 1; return Amount`. -/
def g14Prog : Program := .block [
  .ifElse [(.bool false, [.directive .mutable true])] none,
  .assign (.var "Amount") (.num 1),
  .ret (.var "Amount")]

/-- `Amount = 1; return Amount`. -/
def g14Plain : Program := .block [.assign (.var "Amount") (.num 1), .ret (.var "Amount")]

/-- The returned value of a run, if it succeeded. -/
def retOf (r : Except Err (Option Value × State)) : Option (Option Value) :=
  match r with
  | .ok (v, _) => some v
  | .error _ => none

/-- The error of a run, if it failed. -/
def errOf (r : Except Err (Option Value × State)) : Option Err :=
  match r with
  | .ok _ => none
  | .error e => some e

/-- **G14: `$mutable on` is allowed only at the top level** (finding F6, fixed). Whenever the
options allow enabling mutability (`DefaultImmutable`, `DefaultMutable`), a block with a
`$mutable on` inside an `if`/`else` branch is rejected at compile time, whatever the branch's
condition, so a directive in code that never runs can no longer enable model writes. (Under
`Immutable` every `$mutable on` is rejected anyway, G3.) -/
theorem G14_nestedMutableRejected (h : Host) (S : Schema) (o : Opts) (heap : Heap) (ss : List Stmt)
    (hce : (ActiveOpts.ofOpts o).canEnableMutable = true) (hn : ss.any Stmt.nestedMutOn = true) :
    run h S o heap (.block ss) =
      .error (.compile "The '$mutable on' directive is allowed only at the top level of a script, not inside a block") := by
  apply run_of_typecheck_error
  simp only [typecheck, hce, hn, Bool.and_self, ite_true]
  rfl

/-- **G14 example: the former finding.** Before F6 was fixed, `g14Prog` (`if false then $mutable on
end; Amount = 1; return Amount`) returned 1 under `DefaultImmutable` and wrote the model, while
`g14Plain` (the same write without the dead branch) was rejected. Now both are rejected at compile
time. -/
theorem G14_mutableNotTextual :
    errOf (run Host.sample Schema.sample Opts.defImm Heap.sample g14Prog) =
      some (.compile "The '$mutable on' directive is allowed only at the top level of a script, not inside a block") ∧
    errOf (run Host.sample Schema.sample Opts.defImm Heap.sample g14Plain) =
      some (.compile "Cannot mutate state when it's in immutable state") := by
  refine ⟨by decide, by decide⟩

/-! ## G15: safe indexing -/

/-- **G15 (list read).** A list read `l[i]` with a number index fails only with `overflow`,
when `i - 1` is outside the `decimal` range (`i` near `-79228162514264337593543950335`). It
never fails because the index is out of range. -/
theorem G15_listIndexErrors (rf : Option Ref) (ix : Option Dec) (miss : Value) (st : State) (e : Err)
    (he : indexRead (.list rf) (.num ix) miss st = .error e) : e = .overflow := by
  simp only [indexRead] at he
  cases hq : ((numD ix).sub 1).checked with
  | error e' =>
    rw [hq] at he; cases he
    unfold Dec.checked at hq; split at hq <;> cases hq; rfl
  | ok i =>
    rw [hq] at he
    simp only [Except.ok_bind'] at he
    split at he
    · cases he
    · split at he <;> cases he

/-- **G15 (list read, out of range).** An index outside `1..length` (after the `- 1`) reads as
the missing value `miss` of the element's static type (under `run`, `staticNullRead` of a list
read is `Ty.missing` of the element type, see `staticNullRead_list_eq`; also for a .NET
value-type list such as `List<decimal>`, C# spike Task 7b). -/
theorem G15_listIndexOutOfRange (rf : Option Ref) (ix : Option Dec) (miss : Value) (st : State) (i : Dec)
    (hi : ((numD ix).sub 1).checked = .ok i)
    (hout : ¬ ((Dec.cmp i 0 != .lt && Dec.cmp i (Dec.ofNat (st.elems rf).length) == .lt) = true))
    (htyped : miss.isUntyped = false) :
    indexRead (.list rf) (.num ix) miss st = .ok (miss, st) := by
  simp only [indexRead, hi, Except.ok_bind', if_neg hout, htyped, Bool.not_false, if_true]
  rfl

/-- **G15 (dictionary read).** Restated in Task 7b to match C#
(`ErrorWhitelistTests.Guarantee_G15_MissingKeyOfValueTypeDictionary_IsDefault`). A
dictionary read with a present key never fails: a missing key reads as `miss`, and a null
dictionary reads as `miss`. `miss` is the value of a read with no underlying value
(`staticNullRead`); under the static typing in the state, for `e : dict v vt` it is
`v.nullRead vt`: the **present** `default(V)` (0, false, `DateTime.MinValue`) when `V` is a
non-nullable .NET value type, the missing value of `v` otherwise. The evaluation-level form is
`G15_dictRead_value`. -/
theorem G15_dictRead (h : Host) (o : ObjId) (k : String) (miss : Value) (st : State) :
    (∃ v st', indexRead (.obj (some o)) (.str (some k)) miss st = .ok (v, st')) ∧
    (∀ iv, indexRead (.obj none) iv miss st = .ok (miss, st)) ∧
    (∀ e i v vt, tcExpr h st.schema st.tys e = .ok (.dict v vt) →
      staticNullRead h (.index e i) st = v.nullRead vt) := by
  refine ⟨?_, fun iv => ?_, fun e i v vt hty => ?_⟩
  · simp only [indexRead]
    split
    · exact ⟨_, _, rfl⟩
    · exact ⟨_, _, rfl⟩
  · cases iv <;> rfl
  · simp [staticNullRead, staticTy, hty]

/-- **G15 (dictionary read, value).** Restated in Task 7b to match C#
(`ErrorWhitelistTests.Guarantee_G15_MissingKeyOfValueTypeDictionary_IsDefault`). Under the
static typing in the state, a read `e[i]` of a dictionary `e : dict v vt` that finds no value
(a null dictionary, or a present string key that is not in it) evaluates to `v.nullRead vt`:
the **present** `default(V)` (0, false, `DateTime.MinValue`) when `V` is a non-nullable .NET
value type (`vt = true`, e.g. `Dictionary<string, decimal>`), and the missing value of `v`
otherwise (`Dictionary<string, string>`, `Dictionary<string, decimal?>`). It is never an error. -/
theorem G15_dictRead_value (h : Host) (e i : Expr) (st st1 st2 : State) (dv iv : Value) (v : Ty)
    (vt : Bool) (he : evalExpr h e st = .ok (dv, st1)) (hi : evalExpr h i st1 = .ok (iv, st2))
    (hty : tcExpr h st2.schema st2.tys e = .ok (.dict v vt))
    (hnone : dv = .obj none ∨
      ∃ o k, dv = .obj (some o) ∧ iv = .str (some k) ∧ st2.heap.objs o k = none) :
    evalExpr h (.index e i) st = .ok (v.nullRead vt, st2) := by
  have hm : staticNullRead h (.index e i) st2 = v.nullRead vt := by
    simp [staticNullRead, staticTy, hty]
  simp only [evalExpr, he, hi, Except.ok_bind', hm]
  rcases hnone with rfl | ⟨o, k, rfl, rfl, hk⟩
  · cases iv <;> rfl
  · simp [indexRead, hk, ret]

/-- **G15 (dictionary read, null key).** `D[k]` with a missing (null) string key reads as a
missing value, like an absent key. (Finding F17, fixed: `TryGetValue` threw
`ArgumentNullException`.) -/
theorem G15_dictNullKey (o : ObjId) (miss : Value) (st : State) :
    indexRead (.obj (some o)) (.str none) miss st = .ok (miss, st) := rfl

/-- **G15 (`substring`).** `substring` clamps out-of-range indices and counts. Its only failure
is `overflow`, for an index or count outside Int32 (the `(int)` conversion). (Finding F17, fixed:
a start plus length that wrapped past `Int32.MaxValue` made `String.Substring` throw
`ArgumentOutOfRangeException`; the sum is now computed in 64 bits.) -/
theorem G15_substringErrors (s : String) (i n : Dec) (e : Err)
    (he : substringImpl s i n = .error e) : e = .overflow := by
  unfold substringImpl at he
  cases h1 : toInt32 i with
  | error e1 =>
    rw [h1] at he; cases he
    rw [toInt32_eq] at h1; split at h1 <;> cases h1; rfl
  | ok a =>
    rw [h1] at he
    cases h2 : toInt32 n with
    | error e2 =>
      simp only [Except.ok_bind', h2] at he; cases he
      rw [toInt32_eq] at h2; split at h2 <;> cases h2; rfl
    | ok b =>
      simp only [Except.ok_bind', h2] at he
      repeat' (first | split at he | (simp only [throw_eq] at he))
      all_goals cases he

/-! ## G16: no null references -/

/-- **G16 (member read through null).** Restated in Task 7b to match C#
(`ErrorWhitelistTests.Guarantee_G16_NullParentValueTypeMember_IsDefault`). If the object
expression evaluates to a null object, the member read `e.p` never fails. Under the static
typing in the state (`e : obj c`, `c.p : t`) it evaluates to `t.nullRead (valueType c p)`: the
**present** `default(T)` (0, false, `DateTime.MinValue`) when the property's .NET type is a
non-nullable value type (`decimal`, `int`, `bool`, `DateTime`), and the missing value of `t`
otherwise (`decimal?`, `string`, lists, classes). Without static typing (`evalProgram`) the
value is the untyped `.obj none`. -/
theorem G16_memberOfNull (h : Host) (e : Expr) (p : String) (st st1 : State)
    (he : evalExpr h e st = .ok (.obj none, st1)) :
    evalExpr h (.member e p) st = .ok (staticNullRead h (.member e p) st1, st1) ∧
    ∀ c t, tcExpr h st1.schema st1.tys e = .ok (.obj c) → st1.schema.props c p = some t →
      staticNullRead h (.member e p) st1 = t.nullRead (st1.schema.valueType c p) := by
  refine ⟨?_, fun c t hty hp => ?_⟩
  · simp only [evalExpr, he, Except.ok_bind']
    rfl
  · simp [staticNullRead, staticTy, hty, hp]

/-- `has value` of a read with no underlying value of a number, `SimpraBool` or date: true
exactly for a non-nullable .NET value type. -/
theorem Ty.nullRead_hasValue (vt : Bool) (t : Ty) (ht : t = .num ∨ t = .bool ∨ t = .date) :
    (t.nullRead vt).hasValue = vt := by
  rcases ht with rfl | rfl | rfl <;> cases vt <;> rfl

/-- **G16 (`has value` through null).** For a number, bool or date property `c.p` read through
a null object, `has value` is true exactly when the property's .NET type is a non-nullable
value type (C#: `Transfer.Amount has value` with `Transfer` null is true for a `decimal`, false
for a `decimal?`). -/
theorem G16_memberOfNull_hasValue (h : Host) (e : Expr) (p c : String) (t : Ty) (st st1 : State)
    (he : evalExpr h e st = .ok (.obj none, st1))
    (hty : tcExpr h st1.schema st1.tys e = .ok (.obj c)) (hp : st1.schema.props c p = some t)
    (hs : t = .num ∨ t = .bool ∨ t = .date) :
    evalExpr h (.hasValue (.member e p)) st = .ok (.bool (some (st1.schema.valueType c p)), st1) := by
  obtain ⟨hm, hv⟩ := G16_memberOfNull h e p st st1 he
  have hval := hv c t hty hp
  rw [evalExpr, hm, Except.ok_bind', hval]
  dsimp only
  rw [Ty.nullRead_hasValue _ _ hs]
  rfl

/-- **G16 (member write through null).** Writing a member of a null object
(`NullChild.Name = 'x'`, model writes enabled) is a run-time `SimpraException` (`script`).
(Finding F16, fixed: the write path had no null check and threw `NullReferenceException`.) -/
theorem G16_writeThroughNull (h : Host) (e rhs : Expr) (p : String) (st st1 st2 : State) (v : Value)
    (hm : st.opts.isMutable = true)
    (he : evalExpr h e st = .ok (.obj none, st1)) (hr : evalExpr h rhs st1 = .ok (v, st2)) :
    execAssign h (.member e p) rhs st =
      .error (.script "Cannot set a property: the object it belongs to is missing") := by
  simp only [execAssign, hm, Bool.not_true, Bool.false_and, Bool.false_eq_true, if_false, he,
    Except.ok_bind', hr]

/-! ## G18: conversions -/

/-- **G18 (`number`).** `number(s)` of a present string fails only with `overflow` (beyond the
`decimal` range, e.g. 29+ digits) or, for an unparsable string, a run-time `SimpraException`
naming it; a missing string gives a missing number. (Finding F19, fixed: an unparsable string
threw `FormatException`. A missing value was tried and rejected: it compares as 0.) -/
theorem G18_number (h : Host) (s : String) (st : State) (e : Err)
    (he : callFn h "number" [.str (some s)] (some true) st = .error e) :
    e = .overflow ∨ (parseNumber s = none ∧ e = .script s!"number: '{s}' is not a number") := by
  simp only [callFn, show ((some true : Option Bool) == some false) = false from rfl,
    Bool.false_eq_true, if_false] at he
  cases hp : parseNumber s with
  | none => rw [hp] at he; cases he; exact Or.inr ⟨rfl, rfl⟩
  | some q =>
    rw [hp] at he
    simp only [checkedNum_eq] at he
    split at he
    · cases he
    · cases he; exact Or.inl rfl

theorem G18_numberMissing (h : Host) (st : State) :
    callFn h "number" [.str none] (some true) st = .ok (.num none, st) := rfl

/-- **G18 (`date`).** `date(s)` fails only for an unparsable string, with a run-time
`SimpraException` naming it. (Finding F19, fixed: it threw `FormatException`.) -/
theorem G18_date (h : Host) (s : String) (st : State) (e : Err)
    (he : callFn h "date" [.str (some s)] (some true) st = .error e) :
    parseDate s = none ∧ e = .script s!"date: '{s}' is not a date" := by
  simp only [callFn, show ((some true : Option Bool) == some false) = false from rfl,
    Bool.false_eq_true, if_false] at he
  cases hp : parseDate s with
  | none => rw [hp] at he; cases he; exact ⟨rfl, rfl⟩
  | some t => rw [hp] at he; cases he

/-! ## G19: empty and missing aggregates -/

/-- **G19 (`sum`).** The sum of a present empty list is 0; the sum of a missing list is a
missing number (not 0). Note `sum([])` written as a literal is a compile-time
`InvalidOperationException` (`[]` is rejected), so an empty list comes from a model property
or an operation such as `Values - Values`. -/
theorem G19_sum (h : Host) (r : Ref) (st : State) (hr : st.heap.lists r = []) :
    callFn h "sum" [.list (some r)] (some true) st = .ok (.num (some 0), st) ∧
    callFn h "sum" [.list none] (some true) st = .ok (.num none, st) := by
  refine ⟨?_, rfl⟩
  simp only [callFn, hr]
  rfl

/-- **G19 (`length`).** The length of a missing list (or string) is 0. -/
theorem G19_lengthMissing (h : Host) (st : State) :
    callFn h "length" [.list none] (some true) st = .ok (.num (some 0), st) ∧
    callFn h "length" [.str none] (some true) st = .ok (.num (some 0), st) := ⟨rfl, rfl⟩

/-- **G19 (`any in` / `all in`).** With an empty or missing left list, `any in` is false and
`all in` is true; neither fails. -/
theorem G19_anyAllEmpty (h : Host) (ra : Option Ref) (rb : Option Ref) (st : State)
    (hra : st.elems ra = []) :
    binOp h .anyIn (.list ra) (.list rb) st = .ok (.bool (some false), st) ∧
    binOp h .allIn (.list ra) (.list rb) st = .ok (.bool (some true), st) := by
  constructor <;> simp [binOp, Value.unify, Value.isUntyped, anyAll, hra, retBool]

/-! ## G17: the error whitelist -/

/-- **G17 (exhaustive error enumeration).** On a conforming heap and host, every error `run`
returns is either
* a compile-time error (`compile`: SimpraException; `reject`: an `Expression` factory
  exception), and then it is exactly `typecheck`'s error, so the program never ran; or
* a run-time error: `overflow`, `divByZero`, a host function's own exception (`hostThrew`), a
  regex timeout, or a run-time `SimpraException` from a built-in (`script`).

`badConversion` never occurs, and no raw .NET exception (`unlisted`) is reachable any more:
`KnownUnlisted` is empty since findings F15–F21 were fixed (they were six raw exception types). -/
theorem G17_errorWhitelist (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (kind : ObjId → Option Ty) (hheap : heap.conformsVia S kind)
    (hhost : h.fnConforms kind heap.lists heap.next) (hsig : h.sigWf)
    (e : Err) (hr : run h S o heap p = .error e) :
    (typecheck h S o p = .error e ∧ ((∃ m, e = .compile m) ∨ (∃ x, e = .reject x))) ∨
    e = .overflow ∨ e = .divByZero ∨ (∃ n, e = .hostThrew n) ∨ e = .regexTimeout ∨
    (∃ m, e = .script m) := by
  cases htc : typecheck h S o p with
  | error e' =>
    have := run_of_typecheck_error (heap := heap) htc
    rw [this] at hr
    injection hr with hr'
    subst hr'
    left
    refine ⟨rfl, ?_⟩
    have hs := typecheck_static h S o p e' htc
    cases e' <;> simp_all [Err.static]
  | ok vars =>
    right
    have := run_errors_runtime h S o heap p kind hheap hhost hsig vars htc e hr
    cases e <;> simp_all [Err.runtime, KnownUnlisted]

end Simpra
