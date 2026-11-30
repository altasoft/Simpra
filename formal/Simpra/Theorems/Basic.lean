import Simpra.Eval
/-!
Infrastructure for the safety theorems: the run-time error whitelist (`Err.runtime`), the
`Sound` predicate on evaluator results, run-time value typing (`VT`) with a store typing for
script-allocated lists, and the evaluation invariant (`Inv`).

The value typing used by the proofs is `VT`, not `Ty.admits`. `admits` types a list by its
current contents, so an empty list admits every list type; with in-place list mutation that is
not preserved (two aliases of one empty list at different types). `VT` instead types a
script-allocated list reference by a store typing `lt : Ref → Option Ty` fixed at allocation,
which in-place writes respect. Model lists (in object properties and in the initial heap) are
never written in place by a script, because every read of them copies (`copyList`).
-/
namespace Simpra

/-- `omega` that sees through the `Ref`/`ObjId` abbreviations. -/
macro "romega" : tactic => `(tactic| ((try dsimp only [Ref, ObjId] at *) <;> omega))

/-! ### Run-time errors -/

/-- Every C# exception name the evaluator can raise as `Err.unlisted`. Each entry is a
confirmed finding (an exception outside the documented whitelist that a script can cause at
run time):
* `InvalidOperationException`: list `/` (Types/SimpraList.cs:43);
* `ArgumentOutOfRangeException`: list index write out of range, a missing list index write,
  `round(x, d)` with `d ∉ [0, 28]`, `'a' * n` with `n < 0`, `substring` arithmetic, date
  arithmetic out of range (`AddTicks`);
* `FormatException`: `number`/`date` of an unparsable string;
* `ArgumentNullException`: dictionary read with a missing (null) key;
* `RegexParseException`: `matches` with an invalid pattern (host regex, `Host.fnConforms`);
* `NullReferenceException`: member write through a null object (`NullChild.Name = 'x'`). -/
def KnownUnlisted : List String :=
  []

/-- The errors a program that passed the compile-time phase can raise when it runs: overflow,
division by zero, a host function's own exception, a regex timeout, or one of the
`KnownUnlisted` run-time exceptions. Never `compile`, `reject` or `badConversion`. -/
def Err.runtime : Err → Prop
  | .overflow | .divByZero | .hostThrew _ | .regexTimeout | .script _ => True
  | .unlisted e => e ∈ KnownUnlisted
  | _ => False

/-- A compile-time error (`SimpraException` or an `Expression` factory rejection). -/
def Err.static : Err → Prop
  | .compile _ | .reject _ => True
  | _ => False

theorem Err.runtime_not_static {e : Err} (h : e.runtime) : ¬ e.static := by
  cases e <;> simp_all [Err.runtime, Err.static]

/-- `x` either succeeds with a result satisfying `P` or fails with a run-time error. -/
def Sound {α} (P : α → Prop) : Except Err α → Prop
  | .ok a => P a
  | .error e => e.runtime

namespace Sound

theorem ok {α} {P : α → Prop} {a : α} (h : P a) : Sound P (.ok a) := h

theorem pure' {α} {P : α → Prop} {a : α} (h : P a) : Sound P (pure a) := h

theorem err {α} {P : α → Prop} {e : Err} (h : e.runtime) : Sound P (.error e) := h

theorem unl {α} {P : α → Prop} {s : String} (h : s ∈ KnownUnlisted) :
    Sound P (.error (.unlisted s)) := h

theorem bind {α β} {Q : α → Prop} {P : β → Prop} {m : Except Err α} {f : α → Except Err β}
    (hm : Sound Q m) (hf : ∀ a, Q a → Sound P (f a)) : Sound P (m >>= f) := by
  cases m with
  | error e => exact hm
  | ok a => exact hf a hm

theorem mono {α} {P Q : α → Prop} {m : Except Err α} (hm : Sound P m) (h : ∀ a, P a → Q a) :
    Sound Q m := by
  cases m with
  | error e => exact hm
  | ok a => exact h a hm

/-- Overflow-checked operations are sound for any postcondition that holds of every result. -/
theorem checked {P : Dec → Prop} (q : Dec) (h : ∀ x, P x) : Sound P q.checked := by
  unfold Dec.checked
  split
  · exact h _
  · exact trivial

end Sound

theorem bind_ok {α β} {m : Except Err α} {f : α → Except Err β} {b : β}
    (h : (m >>= f) = .ok b) : ∃ a, m = .ok a ∧ f a = .ok b := by
  cases m with
  | error e => cases h
  | ok a => exact ⟨a, rfl, h⟩

/-- A block that passes `typecheck` passed `tcBlock` from the initial compile-time state, and
`typecheck` returned that state's variables. (`typecheck` also rejects a nested `$mutable on`
first, finding F6; this lemma skips over that check.) -/
theorem typecheck_block_ok {h : Host} {S : Schema} {o : Opts} {ss : List Stmt}
    {vars : List (String × Ty)} (htc : typecheck h S o (.block ss) = .ok vars) :
    ∃ b ts, tcBlock h S ss ⟨(ActiveOpts.ofOpts o).isMutable, (ActiveOpts.ofOpts o).canEnableMutable, []⟩
      = .ok (b, ts) ∧ vars = ts.vars := by
  simp only [typecheck] at htc
  split at htc
  · cases htc
  · revert htc
    cases hb : tcBlock h S ss _ with
    | error e => intro htc; cases htc
    | ok r =>
      obtain ⟨b, ts⟩ := r
      intro htc
      -- the F10 post-check: either it throws, or `typecheck` returns the block's variables
      simp only [bind, Except.bind, pure, Except.pure] at htc
      split at htc
      · cases htc
      · cases htc
        exact ⟨b, ts, rfl, rfl⟩

theorem bind_err {α β} {m : Except Err α} {f : α → Except Err β} {e : Err}
    (h : (m >>= f) = .error e) : m = .error e ∨ ∃ a, m = .ok a ∧ f a = .error e := by
  cases m with
  | error e' => left; cases h; rfl
  | ok a => right; exact ⟨a, rfl, h⟩

/-! ### Run-time value typing -/

/-- A store typing for lists: `lt r = some u` means list `r` is a script list of element
type `u`. -/
abbrev LT := Ref → Option Ty

def LtExt (lt lt' : LT) : Prop := ∀ r u, lt r = some u → lt' r = some u

theorem LtExt.refl (lt : LT) : LtExt lt lt := fun _ _ h => h

theorem LtExt.trans {a b c : LT} (h1 : LtExt a b) (h2 : LtExt b c) : LtExt a c :=
  fun r u h => h2 r u (h1 r u h)

def LT.set (lt : LT) (r : Ref) (u : Ty) : LT := fun r' => if r' = r then some u else lt r'

/-- Run-time value typing. A present list is typed by the store typing; a present object by
its heap kind; a dictionary type must be well formed (`propOk`: no list values). -/
def VT (kind : ObjId → Option Ty) (lt : LT) : Ty → Value → Prop
  | .num, .num _ => True
  | .str, .str _ => True
  | .bool, .bool _ => True
  | .rbool, .bool _ => True
  | .date, .date _ => True
  | .list _, .list none => True
  | .list t, .list (some r) => lt r = some t
  | .obj _, .obj none => True
  | .dict _ _, .obj none => True
  | .obj c, .obj (some o) => kind o = some (.obj c)
  | .dict t vt, .obj (some o) => kind o = some (.dict t vt) ∧ (Ty.dict t vt).propOk = true
  | _, _ => False

/-- Typing of lists of values against lists of types. -/
def VTs (kind : ObjId → Option Ty) (lt : LT) : List Ty → List Value → Prop
  | [], [] => True
  | t :: ts, v :: vs => VT kind lt t v ∧ VTs kind lt ts vs
  | _, _ => False

theorem VT.mono {kind} {lt lt' : LT} (he : LtExt lt lt') {t v} (h : VT kind lt t v) :
    VT kind lt' t v := by
  cases t <;> rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [VT]
  exact he _ _ h

theorem VT.sameCtor {kind lt t a b} (ha : VT kind lt t a) (hb : VT kind lt t b) :
    a.sameCtor b = true := by
  cases t <;> rcases a with _ | _ | _ | _ | (_ | r) | (_ | o) <;>
    rcases b with _ | _ | _ | _ | (_ | r') | (_ | o') <;> simp_all [VT, Value.sameCtor]

theorem VT.missing (kind lt) (t : Ty) : VT kind lt t t.missing := by
  cases t <;> simp [VT, Ty.missing]

theorem VT.dflt (kind lt) (t : Ty) : VT kind lt t t.dflt := by
  cases t <;> simp [VT, Ty.dflt, Ty.missing]

theorem VT.nullRead (kind lt) (vt : Bool) (t : Ty) : VT kind lt t (t.nullRead vt) := by
  unfold Ty.nullRead
  split
  · exact VT.dflt _ _ _
  · exact VT.missing _ _ _

theorem VT.simpra {kind lt t v} (h : VT kind lt t v) : VT kind lt t.simpra v := by
  cases t <;> simp_all [Ty.simpra]
  rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [VT]

theorem VT.ofConvVar {kind lt tr t v} (hc : Simpra.convVar tr t = true) (h : VT kind lt tr v) :
    VT kind lt t v := by
  unfold Simpra.convVar at hc
  by_cases he : tr = t
  · subst he; exact h
  · simp [he] at hc
    split at hc <;> simp_all
    all_goals rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [VT]

theorem VT.ofConvProp {kind lt tr t v} (hc : Simpra.convProp tr t = true) (h : VT kind lt tr v) :
    VT kind lt t v := by
  unfold Simpra.convProp at hc
  by_cases he : tr = t
  · subst he; exact h
  · simp [he] at hc
    split at hc <;> simp_all
    all_goals rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [VT]

/-- A value typed as `.obj none` has an object or dictionary type. -/
theorem VT.untyped {kind lt t v} (h : VT kind lt t v) (hu : v.isUntyped = true) :
    (∃ c, t = .obj c) ∨ (∃ u vt, t = .dict u vt) := by
  rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp [Value.isUntyped] at hu
  cases t <;> simp_all [VT]

/-- For a well-formed type, `Ty.admits` and `VT` agree on values that are not present
lists. -/
theorem VT.of_admits {kind L lt t v} (hok : t.propOk = true) (hnl : ∀ r, v ≠ .list (some r))
    (h : t.admits kind L v) : VT kind lt t v := by
  cases t <;> rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;>
    simp_all [VT, Ty.admits]

theorem Ty.propOk_list {u : Ty} (h : (Ty.list u).propOk = true) :
    u.propOk = true ∧ ∀ w, u ≠ .list w := by
  cases u <;> simp_all [Ty.propOk]

theorem Ty.propOk_dict {u : Ty} {vt : Bool} (h : (Ty.dict u vt).propOk = true) :
    u.propOk = true ∧ ∀ w, u ≠ .list w := by
  cases u <;> simp_all [Ty.propOk]

/-- A value of a non-list type (in the sense of `Ty.admits`) is not a present list. -/
theorem Ty.admits_not_list {kind L u x} (hnl : ∀ w, u ≠ .list w) (h : Ty.admits kind L u x) :
    ∀ r, x ≠ .list (some r) := by
  intro r hx; subst hx
  cases u <;> simp_all [Ty.admits]

/-! ### The evaluation invariant -/

/-- The fixed context of one run: host, schema, the final variable typing from `typecheck`, the
heap object kinds, and the initial heap's lists and allocation frontier. -/
structure Ctx where
  h : Host
  S : Schema
  tys : List (String × Ty)
  kind : ObjId → Option Ty
  lists0 : Ref → List Value
  next0 : Ref

/-- Host signatures are well-formed result types (as `Schema.wf` for properties): no raw
`bool`, no lists of lists, no list-valued dictionaries. -/
def Host.sigWf (h : Host) : Prop := ∀ f ts t, h.fnSig f ts = some t → t.propOk = true

/-- The constant assumptions of a run. -/
structure CtxOk (c : Ctx) : Prop where
  wf : c.S.wf
  root : c.kind 0 = some (.obj c.S.root)
  host : c.h.fnConforms c.kind c.lists0 c.next0
  sig : c.h.sigWf

/-- A model property value: a property list is a model list (`lt r = none`, never written in
place) whose elements have the element type. -/
def PV (kind : ObjId → Option Ty) (lt : LT) (hp : Heap) (t : Ty) (v : Value) : Prop :=
  match t, v with
  | .list u, .list (some r) => r < hp.next ∧ lt r = none ∧ ∀ x ∈ hp.lists r, VT kind lt u x
  | _, _ => VT kind lt t v

/-- A value about to be copied by `copyList`: a present list's current contents have the
element type. -/
def CV (kind : ObjId → Option Ty) (lt : LT) (hp : Heap) (t : Ty) (v : Value) : Prop :=
  match t, v with
  | .list u, .list (some r) => ∀ x ∈ hp.lists r, VT kind lt u x
  | _, _ => VT kind lt t v

structure Inv (c : Ctx) (lt : LT) (st : State) : Prop where
  schema : st.schema = c.S
  tys : st.tys = c.tys
  clsSome : ∀ o cl p t, c.kind o = some (.obj cl) → c.S.props cl p = some t →
    ∃ v, st.heap.objs o p = some v ∧ PV c.kind lt st.heap t v
  clsNone : ∀ o cl p, c.kind o = some (.obj cl) → c.S.props cl p = none → st.heap.objs o p = none
  dict : ∀ o t vt, c.kind o = some (.dict t vt) → (Ty.dict t vt).propOk = true →
    ∀ k v, st.heap.objs o k = some v → VT c.kind lt t v
  ltl : ∀ r u, lt r = some u →
    c.next0 ≤ r ∧ r < st.heap.next ∧ ∀ x ∈ st.heap.lists r, VT c.kind lt u x
  next0 : c.next0 ≤ st.heap.next
  frozen : ∀ r, r < c.next0 → st.heap.lists r = c.lists0 r
  env : ∀ x t, c.tys.lookup x = some t → ∃ v, st.env.lookup x = some v ∧ VT c.kind lt t v
  /-- Only script lists (allocated during the run, `≥ next0`) are ever written in place (G2). -/
  wl : ∀ r, Effect.writeList r ∈ st.trace → c.next0 ≤ r

theorem PV.toCV {kind lt hp t v} (h : PV kind lt hp t v) : CV kind lt hp t v := by
  cases t <;> rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [PV, CV]

theorem PV.vt_of_not_list {kind lt hp t v} (h : PV kind lt hp t v) (hnl : ∀ r, v ≠ .list (some r)) :
    VT kind lt t v := by
  cases t <;> rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [PV]

theorem CV.of_vt {kind lt hp t v} (h : VT kind lt t v) (hnl : ∀ r, v ≠ .list (some r)) :
    CV kind lt hp t v := by
  cases t <;> rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [CV]

/-- A property value stays a property value when the heap and store typing change only at
script lists and fresh references. -/
theorem PV.after {kind} {lt lt' : LT} {hp hp' : Heap} {t v} (hpv : PV kind lt hp t v)
    (hext : LtExt lt lt') (hnext : hp.next ≤ hp'.next)
    (hlists : ∀ r, r < hp.next → lt r = none → hp'.lists r = hp.lists r)
    (hlt : ∀ r, r < hp.next → lt r = none → lt' r = none) : PV kind lt' hp' t v := by
  cases t <;> rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp only [PV] at hpv ⊢
  all_goals first
    | exact hpv.mono hext
    | (obtain ⟨h1, h2, h3⟩ := hpv
       refine ⟨by romega, hlt r h1 h2, ?_⟩
       intro x hx
       rw [hlists r h1 h2] at hx
       exact (h3 x hx).mono hext)

/-! #### State operations preserve the invariant -/

theorem Inv.emit {c lt st} (h : Inv c lt st) (e : Effect) (he : ∀ r, e ≠ .writeList r := by simp) :
    Inv c lt (st.emit e) := by
  refine ⟨h.1, h.2, h.3, h.4, h.5, h.6, h.7, h.8, h.9, ?_⟩
  intro r hr
  simp only [State.emit, List.mem_append, List.mem_singleton] at hr
  rcases hr with hr | hr
  · exact h.wl r hr
  · exact absurd hr.symm (he r)

theorem Inv.withOpts {c lt st} (h : Inv c lt st) (o : ActiveOpts) : Inv c lt { st with opts := o } :=
  ⟨h.1, h.2, h.3, h.4, h.5, h.6, h.7, h.8, h.9, h.10⟩

theorem Inv.setMutable {c lt st} (h : Inv c lt st) (m : Bool) : Inv c lt (st.setMutable m) :=
  ⟨h.1, h.2, h.3, h.4, h.5, h.6, h.7, h.8, h.9, h.10⟩

theorem LtExt.set {c lt st} (h : Inv c lt st) (u : Ty) : LtExt lt (lt.set st.heap.next u) := by
  intro r w hr
  have := (h.ltl r w hr).2.1
  simp [LT.set, Nat.ne_of_lt this, hr]

theorem State.alloc_fst (st : State) (l : List Value) : (st.alloc l).1 = st.heap.next := rfl

@[simp] theorem State.alloc_env (st : State) (l) : (st.alloc l).2.env = st.env := rfl
@[simp] theorem State.alloc_opts (st : State) (l) : (st.alloc l).2.opts = st.opts := rfl
@[simp] theorem State.alloc_objs (st : State) (l) : (st.alloc l).2.heap.objs = st.heap.objs := rfl
@[simp] theorem State.alloc_next (st : State) (l) : (st.alloc l).2.heap.next = st.heap.next + 1 := rfl
@[simp] theorem State.alloc_schema (st : State) (l) : (st.alloc l).2.schema = st.schema := rfl
@[simp] theorem State.alloc_tys (st : State) (l) : (st.alloc l).2.tys = st.tys := rfl
theorem State.alloc_lists (st : State) (l) (r) :
    (st.alloc l).2.heap.lists r = if r = st.heap.next then l else st.heap.lists r := rfl

@[simp] theorem State.emit_env (st : State) (e) : (st.emit e).env = st.env := rfl
@[simp] theorem State.emit_opts (st : State) (e) : (st.emit e).opts = st.opts := rfl
@[simp] theorem State.emit_heap (st : State) (e) : (st.emit e).heap = st.heap := rfl
@[simp] theorem State.emit_schema (st : State) (e) : (st.emit e).schema = st.schema := rfl
@[simp] theorem State.emit_tys (st : State) (e) : (st.emit e).tys = st.tys := rfl

/-- Allocation of an untyped (model) list keeps the invariant. -/
theorem Inv.allocModel {c lt st} (h : Inv c lt st) (l : List Value) : Inv c lt (st.alloc l).2 := by
  have hne : ∀ r u, lt r = some u → r ≠ st.heap.next := fun r u hr =>
    Nat.ne_of_lt (h.ltl r u hr).2.1
  constructor
  · simpa using h.schema
  · simpa using h.tys
  · intro o cl p t hk hp
    obtain ⟨v, hv, hpv⟩ := h.clsSome o cl p t hk hp
    refine ⟨v, by simpa using hv, hpv.after (LtExt.refl lt) (by simp) ?_ (fun _ _ h => h)⟩
    intro r hr _
    rw [State.alloc_lists, if_neg (Nat.ne_of_lt hr)]
  · intro o cl p hk hp; simpa using h.clsNone o cl p hk hp
  · intro o t vt hk hok k v hv; exact h.dict o t vt hk hok k v (by simpa using hv)
  · intro r u hr
    obtain ⟨h1, h2, h3⟩ := h.ltl r u hr
    refine ⟨h1, by simp only [State.alloc_next]; romega, ?_⟩
    intro x hx
    rw [State.alloc_lists, if_neg (hne r u hr)] at hx
    exact h3 x hx
  · simp only [State.alloc_next]; have := h.next0; romega
  · intro r hr
    have := h.next0
    rw [State.alloc_lists, if_neg (by romega)]
    exact h.frozen r hr
  · intro x t hx; simpa using h.env x t hx
  · exact h.wl

/-- Allocation of a script list of element type `u` extends the store typing. -/
theorem Inv.allocScript {c lt st} (h : Inv c lt st) (u : Ty) (l : List Value)
    (hl : ∀ x ∈ l, VT c.kind lt u x) : Inv c (lt.set st.heap.next u) (st.alloc l).2 := by
  have hne : ∀ r u, lt r = some u → r ≠ st.heap.next := fun r u hr =>
    Nat.ne_of_lt (h.ltl r u hr).2.1
  have hext := LtExt.set h u
  constructor
  · simpa using h.schema
  · simpa using h.tys
  · intro o cl p t hk hp
    obtain ⟨v, hv, hpv⟩ := h.clsSome o cl p t hk hp
    refine ⟨v, by simpa using hv, hpv.after hext (by simp) ?_ ?_⟩
    · intro r hr _
      rw [State.alloc_lists, if_neg (Nat.ne_of_lt hr)]
    · intro r hr hn
      simp [LT.set, Nat.ne_of_lt hr, hn]
  · intro o cl p hk hp; simpa using h.clsNone o cl p hk hp
  · intro o t vt hk hok k v hv; exact (h.dict o t vt hk hok k v (by simpa using hv)).mono hext
  · intro r w hr
    by_cases hrn : r = st.heap.next
    · subst hrn
      simp [LT.set] at hr; subst hr
      refine ⟨h.next0, by simp, ?_⟩
      intro x hx
      rw [State.alloc_lists, if_pos rfl] at hx
      exact (hl x hx).mono hext
    · simp [LT.set, hrn] at hr
      obtain ⟨h1, h2, h3⟩ := h.ltl r w hr
      refine ⟨h1, by simp only [State.alloc_next]; romega, ?_⟩
      intro x hx
      rw [State.alloc_lists, if_neg hrn] at hx
      exact (h3 x hx).mono hext
  · simp only [State.alloc_next]; have := h.next0; romega
  · intro r hr
    have := h.next0
    rw [State.alloc_lists, if_neg (by romega)]
    exact h.frozen r hr
  · intro x t hx
    obtain ⟨v, hv, hvt⟩ := h.env x t hx
    exact ⟨v, by simpa using hv, hvt.mono hext⟩
  · exact h.wl

theorem Inv.writeList {c lt st r u l} (h : Inv c lt st) (hr : lt r = some u)
    (hl : ∀ x ∈ l, VT c.kind lt u x) : Inv c lt (st.writeList r l) := by
  have hlists : ∀ r', (st.writeList r l).heap.lists r' = if r' = r then l else st.heap.lists r' :=
    fun _ => rfl
  have hr0 := h.ltl r u hr
  constructor
  · exact h.schema
  · exact h.tys
  · intro o cl p t hk hp
    obtain ⟨v, hv, hpv⟩ := h.clsSome o cl p t hk hp
    refine ⟨v, hv, hpv.after (LtExt.refl lt) (Nat.le_refl _) ?_ (fun _ _ h => h)⟩
    intro r' _ hn
    rw [hlists, if_neg]
    intro he; subst he; simp_all
  · exact h.clsNone
  · exact h.dict
  · intro r' w hr'
    obtain ⟨h1, h2, h3⟩ := h.ltl r' w hr'
    refine ⟨h1, h2, ?_⟩
    intro x hx
    rw [hlists] at hx
    by_cases he : r' = r
    · subst he; rw [if_pos rfl] at hx; simp_all
    · rw [if_neg he] at hx; exact h3 x hx
  · exact h.next0
  · intro r' hr'
    rw [hlists, if_neg (by romega)]
    exact h.frozen r' hr'
  · exact h.env
  · intro r' hr'
    simp only [State.writeList, State.emit, List.mem_append, List.mem_singleton] at hr'
    rcases hr' with hr' | hr'
    · exact h.wl r' hr'
    · cases hr'; exact hr0.1

theorem Inv.setProp {c lt st o cl p t v} (h : Inv c lt st) (hk : c.kind o = some (.obj cl))
    (hp : c.S.props cl p = some t) (hv : PV c.kind lt st.heap t v) :
    Inv c lt { st with heap := st.heap.setProp o p v } := by
  have hobjs : ∀ o' p', (st.heap.setProp o p v).objs o' p' =
      if o' = o ∧ p' = p then some v else st.heap.objs o' p' := by
    intro o' p'; simp [Heap.setProp]
  constructor
  · exact h.schema
  · exact h.tys
  · intro o' cl' p' t' hk' hp'
    simp only [hobjs]
    by_cases he : o' = o ∧ p' = p
    · obtain ⟨rfl, rfl⟩ := he
      rw [hk] at hk'; cases hk'
      rw [hp] at hp'; cases hp'
      exact ⟨v, by simp, hv⟩
    · rw [if_neg he]; exact h.clsSome o' cl' p' t' hk' hp'
  · intro o' cl' p' hk' hp'
    simp only [hobjs]
    by_cases he : o' = o ∧ p' = p
    · obtain ⟨rfl, rfl⟩ := he
      rw [hk] at hk'; cases hk'
      rw [hp] at hp'; cases hp'
    · rw [if_neg he]; exact h.clsNone o' cl' p' hk' hp'
  · intro o' t' vt' hk' hok k w hw
    simp only [hobjs] at hw
    by_cases he : o' = o ∧ k = p
    · obtain ⟨rfl, rfl⟩ := he
      rw [hk] at hk'; cases hk'
    · rw [if_neg he] at hw; exact h.dict o' t' vt' hk' hok k w hw
  · exact h.ltl
  · exact h.next0
  · exact h.frozen
  · exact h.env
  · exact h.wl

theorem lookup_cons_filter {β} (x y : String) (v : β) (l : List (String × β)) :
    ((x, v) :: l.filter (fun p => p.1 != x)).lookup y = if y = x then some v else l.lookup y := by
  by_cases hyx : y = x
  · subst hyx; simp [List.lookup]
  · simp only [List.lookup, if_neg hyx]
    have : (y == x) = false := by simp [hyx]
    rw [this]
    simp only
    induction l with
    | nil => rfl
    | cons a l ih =>
      obtain ⟨k, w⟩ := a
      by_cases hk : k = x
      · subst hk
        simp [List.filter, List.lookup, this, ih]
      · have hk' : (k != x) = true := by simp [hk]
        simp only [List.filter, hk', List.lookup]
        split <;> simp_all

theorem State.bind_lookup (st : State) (x y : String) (v : Value) :
    (st.bind x v).env.lookup y = if y = x then some v else st.env.lookup y :=
  lookup_cons_filter x y v st.env

theorem Inv.bind {c lt st x t v} (h : Inv c lt st) (hx : c.tys.lookup x = some t)
    (hv : VT c.kind lt t v) : Inv c lt (st.bind x v) := by
  constructor
  · exact h.schema
  · exact h.tys
  · exact h.clsSome
  · exact h.clsNone
  · exact h.dict
  · exact h.ltl
  · exact h.next0
  · exact h.frozen
  · intro y u hy
    rw [State.bind_lookup]
    by_cases he : y = x
    · subst he; rw [hx] at hy; cases hy; exact ⟨v, by simp, hv⟩
    · rw [if_neg he]; exact h.env y u hy
  · exact h.wl

@[simp] theorem State.bind_opts (st : State) (x v) : (st.bind x v).opts = st.opts := rfl
@[simp] theorem State.writeList_opts (st : State) (r l) : (st.writeList r l).opts = st.opts := rfl
@[simp] theorem State.writeList_env (st : State) (r l) : (st.writeList r l).env = st.env := rfl
@[simp] theorem State.setMutable_env (st : State) (m) : (st.setMutable m).env = st.env := rfl

/-- The postcondition of an expression evaluation: the invariant holds for an extended store
typing, the value has the static type, and the environment and options are unchanged. -/
def EP (c : Ctx) (lt : LT) (st : State) (t : Ty) (r : Value × State) : Prop :=
  ∃ lt', LtExt lt lt' ∧ Inv c lt' r.2 ∧ VT c.kind lt' t r.1 ∧ r.2.env = st.env ∧ r.2.opts = st.opts

theorem EP.weaken {c lt st t r} (h : EP c lt st t r) {lt0 : LT} (he : LtExt lt0 lt) {st0 : State}
    (henv : st.env = st0.env) (hopts : st.opts = st0.opts) : EP c lt0 st0 t r := by
  obtain ⟨lt', h1, h2, h3, h4, h5⟩ := h
  exact ⟨lt', he.trans h1, h2, h3, h4.trans henv, h5.trans hopts⟩

theorem EP.here {c lt st t v} (h : Inv c lt st) (hv : VT c.kind lt t v) : EP c lt st t (v, st) :=
  ⟨lt, LtExt.refl lt, h, hv, rfl, rfl⟩

theorem copyList_ok {c lt st t v} (h : Inv c lt st) (hcv : CV c.kind lt st.heap t v) :
    EP c lt st t (copyList v st) := by
  rcases v with _ | _ | _ | _ | (_ | r) | (_ | o)
  all_goals simp only [copyList]
  all_goals try exact EP.here h (by cases t <;> simp_all [CV, VT])
  · cases t <;> simp [CV, VT] at hcv
    rename_i u
    exact ⟨_, LtExt.set h u, h.allocScript u [] (by simp), by simp [VT, LT.set, State.alloc_fst],
      by simp, by simp⟩
  · cases t <;> simp [CV, VT] at hcv
    rename_i u
    exact ⟨_, LtExt.set h u, h.allocScript u _ hcv, by simp [VT, LT.set, State.alloc_fst],
      by simp, by simp⟩

theorem readProp_ok {c lt st o cl p t} (h : Inv c lt st) (hk : c.kind o = some (.obj cl))
    (hp : c.S.props cl p = some t) : Sound (EP c lt st t) (readProp o p st) := by
  obtain ⟨v, hv, hpv⟩ := h.clsSome o cl p t hk hp
  unfold readProp
  rw [hv]
  exact (copyList_ok (h.emit _) hpv.toCV).weaken (LtExt.refl lt) rfl rfl

theorem PV.sameCtor {kind lt hp t old v} (hp : PV kind lt hp t old) (hv : VT kind lt t v) :
    old.sameCtor v = true := by
  cases t <;> rcases old with _ | _ | _ | _ | (_ | r) | (_ | o) <;>
    rcases v with _ | _ | _ | _ | (_ | r') | (_ | o') <;> simp_all [PV, VT, Value.sameCtor]

theorem writeProp_ok {c lt st o cl p t tr v} (h : Inv c lt st) (hk : c.kind o = some (.obj cl))
    (hp : c.S.props cl p = some t) (hv : VT c.kind lt tr v) (hc : convProp tr t = true) :
    Sound (fun st' => Inv c lt st' ∧ st'.env = st.env ∧ st'.opts = st.opts) (writeProp o p v st) := by
  obtain ⟨old, hold, hpv⟩ := h.clsSome o cl p t hk hp
  have hvt := VT.ofConvProp hc hv
  unfold writeProp
  rw [hold]
  simp only [PV.sameCtor hpv hvt, Bool.true_or, Bool.not_true, Bool.false_eq_true, if_false]
  rcases v with _ | _ | _ | _ | rf | _
  all_goals try (
    exact ⟨(h.setProp hk hp (by
      cases t <;> simp_all [PV, VT])).emit _, rfl, rfl⟩)
  -- a list: the model receives a copy
  cases t <;> simp [VT] at hvt
  rename_i u
  have hel : ∀ x ∈ st.elems rf, VT c.kind lt u x := by
    rcases rf with _ | r
    · simp [State.elems]
    · simp at hvt; exact (h.ltl r u hvt).2.2
  have ha := h.allocModel (st.elems rf)
  refine ⟨(ha.setProp hk hp ?_).emit _, rfl, rfl⟩
  simp only [PV, State.alloc_fst]
  refine ⟨by simp, ?_, ?_⟩
  · cases hlt : lt st.heap.next with
    | none => rfl
    | some w => have := (h.ltl _ w hlt).2.1; romega
  · intro x hx
    rw [State.alloc_lists, if_pos rfl] at hx
    exact hel x hx

end Simpra
