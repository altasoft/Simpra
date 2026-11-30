import Simpra.Theorems.Core
/-!
# Capability and immutability (G1, G2, G14)

**G1 (capability).** Everything a run does is in its trace, and `Effect` has exactly five
constructors: property read and write, in-place list write, host-function call, regex match.
There is no I/O, no clock, no randomness and no other side channel in the model. `G1_capability`
says which of these effects can occur: host calls only to functions named in the program text,
and property reads and writes only on objects reachable from the model root (or from a host
result, see `G1_capability`).

What counts as a host function (`Host.fn`): the external functions object's methods, and the
model type's own public methods. `System.Object` members (`GetType`,
`ToString`, `Equals`, `GetHashCode`), property accessors (`get_Amount`) and reflection-typed members
and results are never reachable (findings F7, F8, F13, fixed; before, `GetType().Assembly.Location`
read the host's file path). `Host.fn` abstracts the callable names, and the objects they return are
host results, so G1 covers them under the trusted assumption H1. C#:
`CapabilityTests.Guarantee_G1_ModelObjectMethods_AreNotCallable`.

**G2 (immutability).** Under `Immutable`, or `DefaultImmutable` with no `$mutable on` anywhere
in the program text, a run writes no model property. On a conforming heap, under any mutability,
it never writes a model list in place either: a script only ever holds copies of model lists
(`copyList`), so `l += 4`, `l[1] = 9` and `Values += 4` change the copy. Local lists do alias
each other (`let b = a` shares the list), but only script-allocated lists.

Both are proved by induction over the evaluator, with an invariant that holds for every
evaluation (`CI`, no typing needed) and, for the list part of G2, the typing invariant `Inv` of
G10. Both describe **successful** runs: on an error, `Except` drops the final state, so the
trace of a failed run is not represented in the model.
-/
namespace Simpra

/-! ## Reachability -/

/-- A heap node: an object or a list. -/
inductive Node where
  | obj (o : ObjId)
  | ref (r : Ref)
  deriving DecidableEq

/-- The heap node a value points to, if any. -/
def Value.node : Value → Option Node
  | .obj (some o) => some (.obj o)
  | .list (some r) => some (.ref r)
  | _ => none

/-- Nodes reachable from `roots` in heap `hp`, through object properties (including
dictionary entries) and list elements. -/
inductive Reach (roots : Node → Prop) (hp : Heap) : Node → Prop where
  | root {n} : roots n → Reach roots hp n
  | prop {o p v n} : Reach roots hp (.obj o) → hp.objs o p = some v → v.node = some n →
      Reach roots hp n
  | elem {r x n} : Reach roots hp (.ref r) → x ∈ hp.lists r → x.node = some n → Reach roots hp n

/-- The model root object `0`. -/
def modelRoot (n : Node) : Prop := n = .obj 0

/-- The model root and every node a host function can return. -/
def hostRoots (h : Host) (n : Node) : Prop :=
  n = .obj 0 ∨ ∃ f args v, h.fn f args = .ok v ∧ v.node = some n

/-! ## Program text -/

mutual
/-- Does the expression call a function named `f`? -/
def Expr.callsFn (f : String) : Expr → Bool
  | .bool _ | .num _ | .str _ | .var _ => false
  | .call g args => g == f || Expr.callsFnList f args
  | .list es => Expr.callsFnList f es
  | .member e _ | .hasValue e | .unary _ e | .percent e => e.callsFn f
  | .index l r | .binary _ l r | .cmp _ l r | .and l r | .or l r => l.callsFn f || r.callsFn f
  | .chained e _ a _ _ b => e.callsFn f || a.callsFn f || b.callsFn f
  | .when arms els => Expr.callsFnArms f arms || els.callsFn f
def Expr.callsFnList (f : String) : List Expr → Bool
  | [] => false
  | e :: es => e.callsFn f || Expr.callsFnList f es
def Expr.callsFnArms (f : String) : List (Expr × Expr) → Bool
  | [] => false
  | (c, t) :: rest => c.callsFn f || t.callsFn f || Expr.callsFnArms f rest
end

mutual
def Stmt.callsFn (f : String) : Stmt → Bool
  | .letDecl _ e | .ret e => e.callsFn f
  | .assign l e | .compound l _ e => l.callsFn f || e.callsFn f
  | .ifElse arms els => Stmt.callsFnArms f arms || Stmt.callsFnOpt f els
  | .directive _ _ => false
def Stmt.callsFnList (f : String) : List Stmt → Bool
  | [] => false
  | s :: ss => s.callsFn f || Stmt.callsFnList f ss
def Stmt.callsFnArms (f : String) : List (Expr × List Stmt) → Bool
  | [] => false
  | (c, b) :: rest => c.callsFn f || Stmt.callsFnList f b || Stmt.callsFnArms f rest
def Stmt.callsFnOpt (f : String) : Option (List Stmt) → Bool
  | none => false
  | some b => Stmt.callsFnList f b
end

/-- Does the program text call a function named `f` (anywhere, reached or not)? -/
def Program.callsFn (f : String) : Program → Bool
  | .block ss => Stmt.callsFnList f ss
  | .expr e => e.callsFn f

mutual
/-- No `$mutable on` in the statement (anywhere, reached or not). -/
def Stmt.noMutOn : Stmt → Bool
  | .directive .mutable true => false
  | .ifElse arms els => Stmt.noMutOnArms arms && Stmt.noMutOnOpt els
  | _ => true
def Stmt.noMutOnList : List Stmt → Bool
  | [] => true
  | s :: ss => s.noMutOn && Stmt.noMutOnList ss
def Stmt.noMutOnArms : List (Expr × List Stmt) → Bool
  | [] => true
  | (_, b) :: rest => Stmt.noMutOnList b && Stmt.noMutOnArms rest
def Stmt.noMutOnOpt : Option (List Stmt) → Bool
  | none => true
  | some b => Stmt.noMutOnList b
end

/-- No `$mutable on` anywhere in the program text. -/
def Program.noMutOn : Program → Bool
  | .block ss => Stmt.noMutOnList ss
  | .expr _ => true

/-! ## Effects allowed by G1 -/

/-- The effects G1 allows: property reads and writes on reachable objects (`R`), host calls
to functions the program names (`F`). -/
def Effect.allowed (R : Node → Prop) (F : String → Prop) : Effect → Prop
  | .readProp o _ => R (.obj o)
  | .writeProp o _ => R (.obj o)
  | .hostCall f => F f
  | .writeList _ => True
  | .regexCall => True

/-! ## The capability invariant -/

/-- `Okp P m`: if `m` succeeds, its result satisfies `P` (errors are not constrained). -/
def Okp {α} (P : α → Prop) : Except Err α → Prop
  | .ok a => P a
  | .error _ => True

namespace Okp

theorem ok {α} {P : α → Prop} {a : α} (h : P a) : Okp P (.ok a) := h

theorem err {α} {P : α → Prop} (e : Err) : Okp P (.error e) := trivial

theorem bind {α β} {Q : α → Prop} {P : β → Prop} {m : Except Err α} {f : α → Except Err β}
    (hm : Okp Q m) (hf : ∀ a, Q a → Okp P (f a)) : Okp P (m >>= f) := by
  cases m with
  | error e => exact trivial
  | ok a => exact hf a hm

theorem pure' {α} {P : α → Prop} {a : α} (h : P a) : Okp P (pure a) := h

theorem bind_any {α β} {P : β → Prop} {m : Except Err α} {f : α → Except Err β}
    (hf : ∀ a, Okp P (f a)) : Okp P (m >>= f) := by
  cases m with
  | error e => exact trivial
  | ok a => exact hf a

theorem mono {α} {P Q : α → Prop} {m : Except Err α} (hm : Okp P m) (h : ∀ a, P a → Q a) :
    Okp Q m := by
  cases m with
  | error e => exact trivial
  | ok a => exact h a hm

theorem split {α} {P : α → Prop} {p : Prop} [Decidable p] {x y : Except Err α}
    (h1 : p → Okp P x) (h2 : ¬ p → Okp P y) : Okp P (if p then x else y) := by
  split
  · exact h1 (by assumption)
  · exact h2 (by assumption)

theorem split_bind {α β} {P : β → Prop} {p : Prop} [Decidable p] {x y : Except Err α}
    {f : α → Except Err β} (h1 : p → Okp P (x >>= f)) (h2 : ¬ p → Okp P (y >>= f)) :
    Okp P ((if p then x else y) >>= f) := by
  split
  · exact h1 (by assumption)
  · exact h2 (by assumption)

theorem of_eq {α} {P : α → Prop} {m : Except Err α} {a : α} (hm : Okp P m) (he : m = .ok a) :
    P a := by
  subst he; exact hm

end Okp

section
variable (h : Host) (heap0 : Heap) (F : String → Prop) (w : Bool) (ce0 : Bool)

/-- Reachable from the model root or a host result, in the initial heap. -/
abbrev RR : Node → Prop := Reach (hostRoots h) heap0

/-- A list reference the script may hold: reachable in the initial heap, or allocated during
the run (below the current frontier `n`). -/
def GoodRef (n : Nat) (r : Ref) : Prop := RR h heap0 (.ref r) ∨ (heap0.next ≤ r ∧ r < n)

/-- A value the script may hold: its object is reachable and its list is a good reference. -/
def GV (n : Nat) : Value → Prop
  | .obj (some o) => RR h heap0 (.obj o)
  | .list (some r) => GoodRef h heap0 n r
  | _ => True

/-- The effects allowed during the run, with model writes only when `w`. -/
def EOK : Effect → Prop
  | .readProp o _ => RR h heap0 (.obj o)
  | .writeProp o _ => RR h heap0 (.obj o) ∧ w = true
  | .hostCall f => F f
  | .writeList _ => True
  | .regexCall => True

/-- The capability invariant. `w` says whether model writes may happen; when they may not, the
mutability flag is off and stays off. `ce0` is the constant `canEnableMutable`. -/
structure CI (st : State) : Prop where
  next : heap0.next ≤ st.heap.next
  env : ∀ p ∈ st.env, GV h heap0 st.heap.next p.2
  lists : ∀ r, GoodRef h heap0 st.heap.next r → ∀ x ∈ st.heap.lists r, GV h heap0 st.heap.next x
  objs : ∀ o, RR h heap0 (.obj o) → ∀ p v, st.heap.objs o p = some v → GV h heap0 st.heap.next v
  trace : ∀ e ∈ st.trace, EOK h heap0 F w e
  unw : ∀ o p, Effect.writeProp o p ∉ st.trace → st.heap.objs o p = heap0.objs o p
  ce : st.opts.canEnableMutable = ce0
  immut : w = false → st.opts.isMutable = false

/-- Postcondition of an expression: invariant, frontier grows, the value may be held. -/
def EP' (st : State) (r : Value × State) : Prop :=
  CI h heap0 F w ce0 r.2 ∧ st.heap.next ≤ r.2.heap.next ∧ GV h heap0 r.2.heap.next r.1

def LP' (st : State) (r : List Value × State) : Prop :=
  CI h heap0 F w ce0 r.2 ∧ st.heap.next ≤ r.2.heap.next ∧ ∀ v ∈ r.1, GV h heap0 r.2.heap.next v

def AP' (st : State) (r : Option Value × State) : Prop :=
  CI h heap0 F w ce0 r.2 ∧ st.heap.next ≤ r.2.heap.next ∧
    ∀ v, r.1 = some v → GV h heap0 r.2.heap.next v

/-- Postcondition of a statement: invariant and frontier only. -/
def SP' {α} (st : State) (r : α × State) : Prop :=
  CI h heap0 F w ce0 r.2 ∧ st.heap.next ≤ r.2.heap.next

/-- Postcondition of `execAssign`/`execCompound` (which return only a state). -/
def SS (st st' : State) : Prop := CI h heap0 F w ce0 st' ∧ st.heap.next ≤ st'.heap.next

end

/-! ### Basic facts -/

theorem List.mem_of_lookup' {β} : ∀ {l : List (String × β)} {x : String} {v : β},
    l.lookup x = some v → (x, v) ∈ l
  | [], _, _, hl => by simp [List.lookup] at hl
  | (y, w) :: l, x, v, hl => by
    by_cases hxy : x = y
    · subst hxy; simp [List.lookup] at hl; subst hl; simp
    · have : (x == y) = false := by simp [hxy]
      simp only [List.lookup, this] at hl
      exact List.mem_cons_of_mem _ (List.mem_of_lookup' hl)

theorem getD_mem_or {xs : List Value} {k : Nat} {d : Value} : xs.getD k d ∈ xs ∨ xs.getD k d = d := by
  by_cases hk : k < xs.length
  · exact Or.inl (getD_mem hk d)
  · right; simp [List.getD, List.getElem?_eq_none (Nat.le_of_not_lt hk)]

@[simp] theorem State.alloc_trace (st : State) (l) : (st.alloc l).2.trace = st.trace := rfl

section
variable {h : Host} {heap0 : Heap} {F : String → Prop} {w ce0 : Bool}

theorem GV.mono {n n' : Nat} (hn : n ≤ n') {v : Value} (hv : GV h heap0 n v) : GV h heap0 n' v := by
  rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp only [GV, GoodRef] at hv ⊢
  all_goals try exact hv
  rcases hv with hv | ⟨h1, h2⟩
  · exact Or.inl hv
  · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hn⟩

theorem GV.of_node_none {n : Nat} {v : Value} (hv : v.node = none) : GV h heap0 n v := by
  rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [GV, Value.node]

theorem GV.of_reach {n : Nat} {v : Value} (hv : ∀ m, v.node = some m → RR h heap0 m) :
    GV h heap0 n v := by
  rcases v with _ | _ | _ | _ | (_ | r) | (_ | o) <;> simp_all [GV, Value.node, GoodRef]

@[simp] theorem GV.num {n x} : GV h heap0 n (.num x) := trivial
@[simp] theorem GV.str {n x} : GV h heap0 n (.str x) := trivial
@[simp] theorem GV.bool {n x} : GV h heap0 n (.bool x) := trivial
@[simp] theorem GV.date {n x} : GV h heap0 n (.date x) := trivial
@[simp] theorem GV.listNone {n} : GV h heap0 n (.list none) := trivial
@[simp] theorem GV.objNone {n} : GV h heap0 n (.obj none) := trivial

theorem GV.missingLike {n : Nat} (v : Value) : GV h heap0 n v.missingLike := by
  cases v <;> simp [Value.missingLike]

theorem GV.tyMissing {n : Nat} (t : Ty) : GV h heap0 n t.missing := by
  cases t <;> simp [Ty.missing]

theorem GV.tyNullRead {n : Nat} (vt : Bool) (t : Ty) : GV h heap0 n (t.nullRead vt) := by
  unfold Ty.nullRead Ty.dflt
  cases vt <;> cases t <;> simp [Ty.missing]

theorem GV.staticNullRead {n : Nat} (hh : Host) (e : Expr) (st : State) :
    GV h heap0 n (staticNullRead hh e st) := by
  unfold Simpra.staticNullRead
  split
  · split
    · split
      · exact GV.tyNullRead _ _
      · simp
    · simp
  · split
    · exact GV.tyNullRead _ _
    · exact GV.tyMissing _
    · simp
  · simp

theorem GV.unify {n : Nat} {l r : Value} (hl : GV h heap0 n l) (hr : GV h heap0 n r) :
    GV h heap0 n (Value.unify l r).1 ∧ GV h heap0 n (Value.unify l r).2 := by
  unfold Value.unify
  split
  · exact ⟨GV.missingLike _, hr⟩
  · split
    · exact ⟨hl, GV.missingLike _⟩
    · exact ⟨hl, hr⟩

theorem CI.lookup {st : State} (hc : CI h heap0 F w ce0 st) {x : String} {v : Value}
    (hx : st.lookup x = some v) : GV h heap0 st.heap.next v :=
  hc.env _ (List.mem_of_lookup' hx)

theorem CI.elems {st : State} (hc : CI h heap0 F w ce0 st) {rf : Option Ref}
    (hv : GV h heap0 st.heap.next (.list rf)) : ∀ x ∈ st.elems rf, GV h heap0 st.heap.next x := by
  rcases rf with _ | r
  · simp [State.elems]
  · exact hc.lists r hv

theorem CI.emit {st : State} (hc : CI h heap0 F w ce0 st) (e : Effect)
    (he : EOK h heap0 F w e) (hne : ∀ o p, e ≠ .writeProp o p := by simp) :
    CI h heap0 F w ce0 (st.emit e) := by
  refine ⟨hc.next, hc.env, hc.lists, hc.objs, ?_, ?_, hc.ce, hc.immut⟩
  · intro e' he'
    simp only [State.emit, List.mem_append, List.mem_singleton] at he'
    rcases he' with he' | rfl
    · exact hc.trace e' he'
    · exact he
  · intro o p hn
    apply hc.unw o p
    intro hm; apply hn
    simp only [State.emit, List.mem_append]
    exact Or.inl hm

theorem CI.alloc {st : State} (hc : CI h heap0 F w ce0 st) (l : List Value)
    (hl : ∀ x ∈ l, GV h heap0 st.heap.next x) :
    CI h heap0 F w ce0 (st.alloc l).2 ∧ GV h heap0 (st.alloc l).2.heap.next (.list (some st.heap.next)) := by
  have hle : st.heap.next ≤ (st.alloc l).2.heap.next := by simp
  refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_⟩
  · exact Nat.le_trans hc.next hle
  · intro p hp; exact (hc.env p (by simpa using hp)).mono hle
  · intro r hr x hx
    rw [State.alloc_lists] at hx
    split at hx
    · exact (hl x hx).mono hle
    · rename_i hne
      have hr' : GoodRef h heap0 st.heap.next r := by
        rcases hr with hr | ⟨h1, h2⟩
        · exact Or.inl hr
        · right
          simp only [State.alloc_next] at h2
          exact ⟨h1, Nat.lt_of_le_of_ne (Nat.le_of_lt_succ h2) hne⟩
      exact (hc.lists r hr' x hx).mono hle
  · intro o ho p v hv
    exact (hc.objs o ho p v (by simpa using hv)).mono hle
  · simpa using hc.trace
  · intro o p hn; simpa using hc.unw o p (by simpa using hn)
  · simpa using hc.ce
  · simpa using hc.immut
  · right; refine ⟨hc.next, by simp⟩

theorem CI.writeList {st : State} (hc : CI h heap0 F w ce0 st) {r : Ref} {l : List Value}
    (hl : ∀ x ∈ l, GV h heap0 st.heap.next x) :
    CI h heap0 F w ce0 (st.writeList r l) := by
  refine ⟨hc.next, hc.env, ?_, hc.objs, ?_, ?_, hc.ce, hc.immut⟩
  · intro r' hr' x hx
    simp only [State.writeList, State.emit, Heap.setList] at hx
    split at hx
    · exact hl x hx
    · exact hc.lists r' hr' x hx
  · intro e he
    simp only [State.writeList, State.emit, List.mem_append, List.mem_singleton] at he
    rcases he with he | rfl
    · exact hc.trace e he
    · exact trivial
  · intro o p hn
    apply hc.unw o p
    intro hm; apply hn
    simp only [State.writeList, State.emit, List.mem_append]
    exact Or.inl hm

theorem CI.bind {st : State} (hc : CI h heap0 F w ce0 st) (x : String) {v : Value}
    (hv : GV h heap0 st.heap.next v) : CI h heap0 F w ce0 (st.bind x v) := by
  refine ⟨hc.next, ?_, hc.lists, hc.objs, hc.trace, hc.unw, hc.ce, hc.immut⟩
  intro p hp
  simp only [State.bind, List.mem_cons, List.mem_filter] at hp
  rcases hp with rfl | ⟨hp, _⟩
  · exact hv
  · exact hc.env p hp

theorem CI.setMutable {st : State} (hc : CI h heap0 F w ce0 st) {m : Bool}
    (hm : w = false → m = false) : CI h heap0 F w ce0 (st.setMutable m) :=
  ⟨hc.next, hc.env, hc.lists, hc.objs, hc.trace, hc.unw, hc.ce, hm⟩

theorem CI.withCS {st : State} (hc : CI h heap0 F w ce0 st) (b : Bool) :
    CI h heap0 F w ce0 { st with opts := { st.opts with caseSensitive := b } } :=
  ⟨hc.next, hc.env, hc.lists, hc.objs, hc.trace, hc.unw, hc.ce, hc.immut⟩

theorem EP'.here {st : State} (hc : CI h heap0 F w ce0 st) {v : Value}
    (hv : GV h heap0 st.heap.next v) : EP' h heap0 F w ce0 st (v, st) :=
  ⟨hc, Nat.le_refl _, hv⟩

theorem EP'.weaken {st0 st : State} {r : Value × State} (hr : EP' h heap0 F w ce0 st r)
    (hle : st0.heap.next ≤ st.heap.next) : EP' h heap0 F w ce0 st0 r :=
  ⟨hr.1, Nat.le_trans hle hr.2.1, hr.2.2⟩

theorem copyList_cap {st : State} (hc : CI h heap0 F w ce0 st) {v : Value}
    (hv : GV h heap0 st.heap.next v) : EP' h heap0 F w ce0 st (copyList v st) := by
  rcases v with _ | _ | _ | _ | (_ | r) | (_ | o)
  all_goals simp only [copyList]
  all_goals try exact EP'.here hc hv
  · obtain ⟨h1, h2⟩ := hc.alloc [] (by simp)
    exact ⟨h1, by simp, h2⟩
  · obtain ⟨h1, h2⟩ := hc.alloc (st.heap.lists r) (hc.lists r hv)
    exact ⟨h1, by simp, h2⟩

theorem readProp_cap {st : State} (hc : CI h heap0 F w ce0 st) {o : ObjId} (p : String)
    (ho : RR h heap0 (.obj o)) : Okp (EP' h heap0 F w ce0 st) (readProp o p st) := by
  unfold readProp
  split
  · exact trivial
  · rename_i v hv
    have he := hc.emit (.readProp o p) ho
    exact (copyList_cap he (hc.objs o ho p v hv)).weaken (Nat.le_refl _)

theorem writeProp_cap {st : State} (hc : CI h heap0 F w ce0 st) {o : ObjId} (p : String)
    {v : Value} (ho : RR h heap0 (.obj o)) (hw : w = true) (hv : GV h heap0 st.heap.next v) :
    Okp (SS h heap0 F w ce0 st) (writeProp o p v st) := by
  unfold writeProp
  split
  · exact trivial
  · split
    · exact trivial
    · -- the (possibly copied) value written, and the state before the write
      have key : ∀ (v' : Value) (st' : State), CI h heap0 F w ce0 st' →
          st.heap.next ≤ st'.heap.next → GV h heap0 st'.heap.next v' →
          SS h heap0 F w ce0 st ({ st' with heap := st'.heap.setProp o p v' }.emit (.writeProp o p)) := by
        intro v' st' hc' hle hv'
        refine ⟨⟨hc'.next, hc'.env, hc'.lists, ?_, ?_, ?_, hc'.ce, hc'.immut⟩, hle⟩
        · intro o' ho' p' x hx
          simp only [State.emit, Heap.setProp] at hx
          split at hx
          · cases hx; exact hv'
          · exact hc'.objs o' ho' p' x hx
        · intro e he
          simp only [State.emit, List.mem_append, List.mem_singleton] at he
          rcases he with he | rfl
          · exact hc'.trace e he
          · exact ⟨ho, hw⟩
        · intro o' p' hn
          simp only [State.emit, Heap.setProp]
          split
          · rename_i hop
            simp only [Bool.and_eq_true, decide_eq_true_eq] at hop
            obtain ⟨rfl, rfl⟩ := hop
            exact absurd (by simp [State.emit]) hn
          · apply hc'.unw o' p'
            intro hm; apply hn
            simp only [State.emit, List.mem_append]
            exact Or.inl hm
      rcases v with _ | _ | _ | _ | rf | _
      all_goals try exact key _ st hc (Nat.le_refl _) hv
      obtain ⟨h1, h2⟩ := hc.alloc (st.elems rf) (hc.elems hv)
      exact key _ _ h1 (by simp) h2

theorem newList_cap {st : State} (hc : CI h heap0 F w ce0 st) {xs : List Value}
    (hx : ∀ x ∈ xs, GV h heap0 st.heap.next x) : Okp (EP' h heap0 F w ce0 st) (newList xs st) := by
  obtain ⟨h1, h2⟩ := hc.alloc xs hx
  exact ⟨h1, by simp, h2⟩

theorem EP'.emit {st : State} (hc : CI h heap0 F w ce0 st) {e : Effect} (he : EOK h heap0 F w e)
    {v : Value} (hv : GV h heap0 st.heap.next v) (hne : ∀ o p, e ≠ .writeProp o p := by simp) :
    EP' h heap0 F w ce0 st (v, st.emit e) :=
  ⟨hc.emit e he hne, Nat.le_refl _, hv⟩

theorem checkedNum_gv {n : Nat} (q : Dec) : Okp (GV h heap0 n) (checkedNum q) := by
  rw [checkedNum_eq]; split
  · simp [Okp]
  · exact trivial

end

/-- One step of a capability proof: split, bind, or close a leaf. -/
macro "cap_step" : tactic => `(tactic| first
  | exact trivial
  | (refine EP'.here (by assumption) ?_; simp; done)
  | (refine EP'.here (by assumption) ?_; assumption)
  | (refine EP'.emit (by assumption) (by exact trivial) ?_; simp; done)
  | ((with_reducible apply Okp.split) <;> intro)
  | ((with_reducible apply Okp.split_bind) <;> intro)
  | ((with_reducible apply Okp.bind (checkedNum_gv _)); intro _ _)
  | (simp only [Except.error_bind', Except.ok_bind', throw_eq]; done)
  | (simp only [Except.error_bind', Except.ok_bind', throw_eq])
  | ((with_reducible apply Okp.bind_any); intro _; try dsimp only)
  | (with_reducible apply newList_cap (by assumption))
  | (split <;> intros))

/-- Membership in the element lists that operators build. -/
macro "gv_elems" : tactic => `(tactic| (
  intro x hx
  first
  | exact CI.elems (by assumption) (by assumption) x hx
  | (rcases List.mem_append.mp hx with hx | hx <;>
      first | exact CI.elems (by assumption) (by assumption) x hx | (simp at hx; subst hx; assumption))
  | exact CI.elems (by assumption) (by assumption) x (mem_listExcept hx)
  | exact CI.elems (by assumption) (by assumption) x (mem_listIntersect hx)
  | (simp only [List.mem_map] at hx; obtain ⟨_, _, rfl⟩ := hx; simp)))

section
variable {h : Host} {heap0 : Heap} {F : String → Prop} {w ce0 : Bool}

theorem appendScalar_cap {st : State} (hc : CI h heap0 F w ce0 st) {a : Value} {b : Option Ref}
    (ha : GV h heap0 st.heap.next a) (hb : GV h heap0 st.heap.next (.list b)) :
    Okp (EP' h heap0 F w ce0 st) (appendScalar a b st) := by
  unfold appendScalar
  dsimp only
  split
  · exact Okp.bind_any fun _ => newList_cap hc (by gv_elems)
  · exact trivial

theorem binOp_cap {st : State} (hc : CI h heap0 F w ce0 st) (op : BinOp) {l r : Value}
    (hl : GV h heap0 st.heap.next l) (hr : GV h heap0 st.heap.next r) :
    Okp (EP' h heap0 F w ce0 st) (binOp h op l r st) := by
  unfold binOp
  dsimp only
  have hp : GV h heap0 st.heap.next
        (if (op == BinOp.in_ || op == BinOp.notIn) = true then (l, r) else l.unify r).1 ∧
      GV h heap0 st.heap.next
        (if (op == BinOp.in_ || op == BinOp.notIn) = true then (l, r) else l.unify r).2 := by
    split
    · exact ⟨hl, hr⟩
    · exact GV.unify hl hr
  generalize (if (op == BinOp.in_ || op == BinOp.notIn) = true then (l, r) else l.unify r) = p at hp ⊢
  obtain ⟨l', r'⟩ := p
  obtain ⟨hl', hr'⟩ := hp
  dsimp only at hl' hr' ⊢
  clear hl hr
  repeat' cap_step
  all_goals try (exact appendScalar_cap (by assumption) (by assumption) (by assumption))
  all_goals try gv_elems
  all_goals (rename_i hx; simp only [List.mem_map] at hx; obtain ⟨_, _, rfl⟩ := hx; simp)

theorem host_cap {st : State} (hc : CI h heap0 F w ce0 st) {f : String} (args : List Value)
    (hf : F f) :
    Okp (EP' h heap0 F w ce0 st) (h.fn f args >>= fun v =>
      ret (copyList v (st.emit (.hostCall f))).1 (copyList v (st.emit (.hostCall f))).2) := by
  cases hv : h.fn f args with
  | error => exact trivial
  | ok v =>
    have hgv : GV h heap0 (st.emit (.hostCall f)).heap.next v :=
      GV.of_reach fun m hm => Reach.root (Or.inr ⟨f, args, v, hv, hm⟩)
    exact (copyList_cap (hc.emit (.hostCall f) hf) hgv).weaken (Nat.le_refl _)

theorem callFn_cap {st : State} (hc : CI h heap0 F w ce0 st) {f : String} {args : List Value}
    (hf : F f) (hargs : ∀ v ∈ args, GV h heap0 st.heap.next v) (b : Option Bool) :
    Okp (EP' h heap0 F w ce0 st) (callFn h f args b st) := by
  unfold callFn
  dsimp only
  repeat' (first | (with_reducible exact host_cap hc _ hf) | cap_step)

theorem gv_getD {n : Nat} {xs : List Value} (hx : ∀ x ∈ xs, GV h heap0 n x) {d : Value}
    (hd : GV h heap0 n d) (k : Nat) : GV h heap0 n (xs[k]?.getD d) := by
  cases hk : xs[k]? with
  | none => exact hd
  | some x => exact hx x (List.mem_of_getElem? hk)

theorem indexRead_cap {st : State} (hc : CI h heap0 F w ce0 st) {v iv miss : Value}
    (hv : GV h heap0 st.heap.next v) (hm : GV h heap0 st.heap.next miss) :
    Okp (EP' h heap0 F w ce0 st) (indexRead v iv miss st) := by
  unfold indexRead
  repeat' cap_step
  all_goals first
    | exact EP'.here hc (gv_getD (hc.elems hv) GV.objNone _)
    | exact EP'.here hc (GV.missingLike _)
    | exact EP'.emit hc (e := .readProp _ _) hv (hc.objs _ hv _ _ (by assumption))

theorem unOp_gv {n : Nat} (op : UnOp) (v : Value) : Okp (GV h heap0 n) (unOp op v) := by
  unfold unOp
  dsimp only
  split
  · rw [checkedNum_eq]; split
    · simp [Okp]
    · exact trivial
  all_goals first | (simp [Okp]; done) | exact trivial

/-- Every function called by `e` is allowed. -/
def FE (F : String → Prop) (e : Expr) : Prop := ∀ g, e.callsFn g = true → F g

mutual
theorem evalExpr_cap : ∀ (e : Expr) (st : State), CI h heap0 F w ce0 st → FE F e →
    Okp (EP' h heap0 F w ce0 st) (evalExpr h e st)
  | .bool _, st, hc, _ => EP'.here hc (by simp)
  | .str _, st, hc, _ => EP'.here hc (by simp)
  | .num q, st, hc, _ => by
    simp only [evalExpr]
    exact Okp.bind (checkedNum_gv q) fun v hv => EP'.here hc hv
  | .list es, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalList_cap es st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨vs, st1⟩ ⟨hc1, hle1, hv1⟩
    dsimp only
    split
    · exact trivial
    · split
      · exact (newList_cap hc1 hv1).mono fun r hr => hr.weaken hle1
      · exact trivial
  | .var x, st, hc, _ => by
    simp only [evalExpr]
    split
    · exact readProp_cap hc x (Reach.root (Or.inl rfl))
    · split
      · rename_i v hv
        exact EP'.here hc (hc.lookup hv)
      · exact trivial
  | .call f args, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalList_cap args st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨vs, st1⟩ ⟨hc1, hle1, hv1⟩
    exact (callFn_cap hc1 (hF f (by simp [Expr.callsFn])) hv1 _).mono fun r hr => hr.weaken hle1
  | .member e p, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, hv1⟩
    dsimp only
    split
    · exact (readProp_cap hc1 p hv1).mono fun r hr => hr.weaken hle1
    · exact (EP'.here hc1 (GV.staticNullRead _ _ _)).weaken hle1
    · exact trivial
  | .index e i, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, hv1⟩
    refine Okp.bind (evalExpr_cap i st1 hc1 fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨iv, st2⟩ ⟨hc2, hle2, _⟩
    exact (indexRead_cap hc2 (hv1.mono hle2) (GV.staticNullRead _ _ _)).mono
      fun r hr => hr.weaken (Nat.le_trans hle1 hle2)
  | .hasValue e, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, _⟩
    exact (EP'.here hc1 (by simp)).weaken hle1
  | .unary op e, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, _⟩
    exact Okp.bind (unOp_gv op v) fun v' hv' => (EP'.here hc1 hv').weaken hle1
  | .percent e, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, _⟩
    dsimp only
    split
    · exact Okp.bind (checkedNum_gv _) fun v' hv' => (EP'.here hc1 hv').weaken hle1
    · exact trivial
  | .binary op l r, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap l st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨lv, st1⟩ ⟨hc1, hle1, hv1⟩
    refine Okp.bind (evalExpr_cap r st1 hc1 fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨rv, st2⟩ ⟨hc2, hle2, hv2⟩
    exact (binOp_cap hc2 op (hv1.mono hle2) hv2).mono fun r hr => hr.weaken (Nat.le_trans hle1 hle2)
  | .chained e lo a _ ro b, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨m, st1⟩ ⟨hc1, hle1, _⟩
    refine Okp.bind (evalExpr_cap a st1 hc1 fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨av, st2⟩ ⟨hc2, hle2, _⟩
    refine Okp.bind_any fun c => ?_
    split
    · exact (EP'.here hc2 (by simp)).weaken (Nat.le_trans hle1 hle2)
    · -- The operand `m` is reused (evaluated once, finding F5 fixed).
      refine Okp.bind (evalExpr_cap b st2 hc2 fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
      rintro ⟨bv, st3⟩ ⟨hc3, hle3, _⟩
      exact Okp.bind_any fun _ => (EP'.here hc3 (by simp)).weaken
        (Nat.le_trans hle1 (Nat.le_trans hle2 hle3))
  | .cmp op l r, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap l st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨lv, st1⟩ ⟨hc1, hle1, _⟩
    refine Okp.bind (evalExpr_cap r st1 hc1 fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨rv, st2⟩ ⟨hc2, hle2, _⟩
    exact Okp.bind_any fun _ => (EP'.here hc2 (by simp)).weaken (Nat.le_trans hle1 hle2)
  | .and l r, st, hc, hF | .or l r, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalExpr_cap l st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨lv, st1⟩ ⟨hc1, hle1, _⟩
    refine Okp.bind_any fun c => ?_
    split
    · exact (EP'.here hc1 (by simp)).weaken hle1
    · refine Okp.bind (evalExpr_cap r st1 hc1 fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
      rintro ⟨rv, st2⟩ ⟨hc2, hle2, _⟩
      exact Okp.bind_any fun _ => (EP'.here hc2 (by simp)).weaken (Nat.le_trans hle1 hle2)
  | .when arms els, st, hc, hF => by
    simp only [evalExpr]
    refine Okp.bind (evalArms_cap arms st hc fun g hg => hF g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨r, st1⟩ ⟨hc1, hle1, hv1⟩
    dsimp only
    split
    · exact (EP'.here hc1 (hv1 _ rfl)).weaken hle1
    · exact (evalExpr_cap els st1 hc1 fun g hg => hF g (by simp [Expr.callsFn, hg])).mono
        fun r hr => hr.weaken hle1
theorem evalList_cap : ∀ (es : List Expr) (st : State), CI h heap0 F w ce0 st →
    (∀ g, Expr.callsFnList g es = true → F g) → Okp (LP' h heap0 F w ce0 st) (evalList h es st)
  | [], st, hc, _ => ⟨hc, Nat.le_refl _, by simp⟩
  | e :: es, st, hc, hF => by
    simp only [evalList]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Expr.callsFnList, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, hv1⟩
    refine Okp.bind (evalList_cap es st1 hc1 fun g hg => hF g (by simp [Expr.callsFnList, hg])) ?_
    rintro ⟨vs, st2⟩ ⟨hc2, hle2, hv2⟩
    refine ⟨hc2, Nat.le_trans hle1 hle2, ?_⟩
    intro x hx
    simp only [List.mem_cons] at hx
    rcases hx with rfl | hx
    · exact hv1.mono hle2
    · exact hv2 x hx
theorem evalArms_cap : ∀ (arms : List (Expr × Expr)) (st : State), CI h heap0 F w ce0 st →
    (∀ g, Expr.callsFnArms g arms = true → F g) → Okp (AP' h heap0 F w ce0 st) (evalArms h arms st)
  | [], st, hc, _ => ⟨hc, Nat.le_refl _, by simp⟩
  | (c, t) :: rest, st, hc, hF => by
    simp only [evalArms]
    refine Okp.bind (evalExpr_cap c st hc fun g hg => hF g (by simp [Expr.callsFnArms, hg])) ?_
    rintro ⟨cv, st1⟩ ⟨hc1, hle1, _⟩
    refine Okp.bind_any fun b => ?_
    split
    · refine Okp.bind (evalExpr_cap t st1 hc1 fun g hg => hF g (by simp [Expr.callsFnArms, hg])) ?_
      rintro ⟨v, st2⟩ ⟨hc2, hle2, hv2⟩
      refine ⟨hc2, Nat.le_trans hle1 hle2, ?_⟩
      rintro v' ⟨⟩
      exact hv2
    · exact (evalArms_cap rest st1 hc1 fun g hg => hF g (by simp [Expr.callsFnArms, hg])).mono
        fun r hr => ⟨hr.1, Nat.le_trans hle1 hr.2.1, hr.2.2⟩
end

theorem w_of_mutable {st : State} (hc : CI h heap0 F w ce0 st) (hm : st.opts.isMutable = true) :
    w = true := by
  cases w
  · rw [hc.immut rfl] at hm; cases hm
  · rfl

theorem SS.mk {st st' : State} (hc : CI h heap0 F w ce0 st') (hle : st.heap.next ≤ st'.heap.next) :
    SS h heap0 F w ce0 st st' := ⟨hc, hle⟩

theorem gv_nil {n : Nat} : ∀ x ∈ ([] : List Value), GV h heap0 n x := by simp

theorem gv_single {n : Nat} {v : Value} (hv : GV h heap0 n v) : ∀ x ∈ [v], GV h heap0 n x := by
  simp; exact hv

theorem SS.here {st : State} (hc : CI h heap0 F w ce0 st) : SS h heap0 F w ce0 st st :=
  ⟨hc, Nat.le_refl _⟩

theorem SS.weaken {st0 st st' : State} (hs : SS h heap0 F w ce0 st st')
    (hle : st0.heap.next ≤ st.heap.next) : SS h heap0 F w ce0 st0 st' :=
  ⟨hs.1, Nat.le_trans hle hs.2⟩

theorem execAssign_cap {st : State} (hc : CI h heap0 F w ce0 st) {lhs rhs : Expr}
    (hFl : FE F lhs) (hFr : FE F rhs) :
    Okp (SS h heap0 F w ce0 st) (execAssign h lhs rhs st) := by
  unfold execAssign
  dsimp only
  split
  · exact trivial
  rename_i hcond
  split
  · -- `x = e`
    rename_i x
    split
    · rename_i hroot
      have hw : w = true := w_of_mutable hc (by simp_all [isMemberLhs])
      refine Okp.bind (evalExpr_cap rhs st hc hFr) ?_
      rintro ⟨v, st1⟩ ⟨hc1, hle1, hv1⟩
      exact (writeProp_cap hc1 x (Reach.root (Or.inl rfl)) hw hv1).mono fun s hs => hs.weaken hle1
    · refine Okp.bind (evalExpr_cap rhs st hc hFr) ?_
      rintro ⟨v, st1⟩ ⟨hc1, hle1, hv1⟩
      dsimp only
      split
      · exact trivial
      · split
        · exact ⟨hc1.bind x hv1, hle1⟩
        · exact trivial
  · -- `e.p = v`
    rename_i e p
    have hw : w = true := w_of_mutable hc (by simp_all [isMemberLhs])
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hFl g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨ov, st1⟩ ⟨hc1, hle1, hv1⟩
    refine Okp.bind (evalExpr_cap rhs st1 hc1 hFr) ?_
    rintro ⟨v, st2⟩ ⟨hc2, hle2, hv2⟩
    dsimp only
    split
    · exact (writeProp_cap hc2 p (hv1.mono hle2) hw hv2).mono
        fun s hs => hs.weaken (Nat.le_trans hle1 hle2)
    · exact trivial
    · exact trivial
  · -- `e[i] = v`
    rename_i e i
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hFl g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨lv, st1⟩ ⟨hc1, hle1, hv1⟩
    refine Okp.bind (evalExpr_cap i st1 hc1 fun g hg => hFl g (by simp [Expr.callsFn, hg])) ?_
    rintro ⟨iv, st2⟩ ⟨hc2, hle2, _⟩
    refine Okp.bind (evalExpr_cap rhs st2 hc2 hFr) ?_
    rintro ⟨v, st3⟩ ⟨hc3, hle3, hv3⟩
    dsimp only
    have hle := Nat.le_trans hle1 (Nat.le_trans hle2 hle3)
    split
    · have hrf := hv1.mono (Nat.le_trans hle2 hle3)
      refine Okp.bind_any fun q => Okp.bind_any fun k => ?_
      split
      · exact trivial
      · split
        · rename_i r
          split
          · refine ⟨hc3.writeList ?_, hle⟩
            intro x hx
            rcases mem_set_or hx with hx | rfl
            · exact hc3.elems hrf x hx
            · exact hv3
          · exact trivial
        · exact trivial
    all_goals exact trivial
  · exact trivial

set_option linter.unusedSimpArgs false in
theorem compoundCore_cap {st : State} (hc : CI h heap0 F w ce0 st) (L : Option String) (op : AddSub)
    {lv rv : Value} (hl : GV h heap0 st.heap.next lv) (hr : GV h heap0 st.heap.next rv) :
    Okp (SS h heap0 F w ce0 st) (compoundCore L op lv rv st) := by
  unfold compoundCore
  dsimp only
  have hp := GV.unify hl hr
  generalize Value.unify lv rv = p at hp ⊢
  obtain ⟨l', r'⟩ := p
  obtain ⟨hl', hr'⟩ := hp
  dsimp only at hl' hr' ⊢
  clear hl hr
  cases L <;> dsimp only
  all_goals repeat' (first
    | exact trivial
    | ((with_reducible apply Okp.split) <;> intro)
    | ((with_reducible apply Okp.bind_any); intro _; try dsimp only)
    | (simp only [Except.error_bind', Except.ok_bind', throw_eq])
    | (split <;> intros))
  all_goals first
    | exact SS.here hc
    | exact Okp.pure' (SS.mk (hc.bind _ (by simp)) (Nat.le_refl _))
    | exact Okp.pure' (SS.mk (hc.alloc [] gv_nil).1 (by simp))
    | exact Okp.pure' (SS.mk (hc.alloc _ (gv_single hr')).1 (by simp))
    | exact Okp.pure' (SS.mk (hc.alloc _ (hc.elems hr')).1 (by simp))
    | exact Okp.pure' (SS.mk ((hc.alloc [] gv_nil).1.bind _ (hc.alloc [] gv_nil).2) (Nat.le_succ _))
    | exact Okp.pure' (SS.mk ((hc.alloc _ (gv_single hr')).1.bind _ (hc.alloc _ (gv_single hr')).2)
        (Nat.le_succ _))
    | exact Okp.pure' (SS.mk ((hc.alloc _ (hc.elems hr')).1.bind _ (hc.alloc _ (hc.elems hr')).2)
        (Nat.le_succ _))
    | (refine Okp.ok (SS.mk (hc.writeList ?_) (Nat.le_refl _))
       intro x hx
       first
       | exact hc.lists _ hl' x hx
       | exact hc.lists _ hl' x (mem_removeFirst hx)
       | exact hc.lists _ hl' x (List.mem_filter.mp hx).1
       | (rcases List.mem_append.mp hx with hx | hx
          · exact hc.lists _ hl' x hx
          · first | exact hc.elems hr' x hx | (simp at hx; subst hx; exact hr')))

end

/-! ### The compile-time mutability flag stays off -/

section
variable (ce : Bool)

mutual
theorem mutAfter_false : ∀ s : Stmt, (ce = false ∨ s.noMutOn = true) → Stmt.mutAfter ce s false = false
  | .directive d on, hm => by
    cases d <;> cases on <;> rcases hm with hm | hm <;>
      simp_all [Stmt.mutAfter, directiveMut, Stmt.noMutOn]
  | .ifElse [] els, hm => by
    simp only [Stmt.mutAfter]
    exact mutAfterOpt_false els (hm.imp id fun h => by simp_all [Stmt.noMutOn])
  | .ifElse ((c, b) :: rest) els, hm => by
    simp only [Stmt.mutAfter]
    rw [mutAfterBlock_false b (hm.imp id fun h => by simp_all [Stmt.noMutOn, Stmt.noMutOnArms]),
      mutAfterOpt_false els (hm.imp id fun h => by simp_all [Stmt.noMutOn]),
      mutAfterArmsRev_false rest (hm.imp id fun h => by simp_all [Stmt.noMutOn, Stmt.noMutOnArms])]
  | .letDecl _ _, _ | .assign _ _, _ | .ret _, _ | .compound _ _ _, _ => by simp [Stmt.mutAfter]
theorem mutAfterBlock_false : ∀ ss : List Stmt, (ce = false ∨ Stmt.noMutOnList ss = true) →
    Stmt.mutAfterBlock ce ss false = false
  | [], _ => rfl
  | s :: ss, hm => by
    simp only [Stmt.mutAfterBlock]
    rw [mutAfter_false s (hm.imp id fun h => by simp_all [Stmt.noMutOnList])]
    exact mutAfterBlock_false ss (hm.imp id fun h => by simp_all [Stmt.noMutOnList])
theorem mutAfterArmsRev_false : ∀ arms : List (Expr × List Stmt),
    (ce = false ∨ Stmt.noMutOnArms arms = true) → Stmt.mutAfterArmsRev ce arms false = false
  | [], _ => rfl
  | (_, b) :: rest, hm => by
    simp only [Stmt.mutAfterArmsRev]
    rw [mutAfterArmsRev_false rest (hm.imp id fun h => by simp_all [Stmt.noMutOnArms])]
    exact mutAfterBlock_false b (hm.imp id fun h => by simp_all [Stmt.noMutOnArms])
theorem mutAfterOpt_false : ∀ o : Option (List Stmt), (ce = false ∨ Stmt.noMutOnOpt o = true) →
    Stmt.mutAfterOpt ce o false = false
  | none, _ => rfl
  | some b, hm => by
    simp only [Stmt.mutAfterOpt]
    exact mutAfterBlock_false b (hm.imp id fun h => by simp_all [Stmt.noMutOnOpt])
end

end

/-! ### Statements -/

section
variable {h : Host} {heap0 : Heap} {F : String → Prop} {w ce0 : Bool}

theorem SP'.here {α} {st : State} (hc : CI h heap0 F w ce0 st) (a : α) : SP' h heap0 F w ce0 st (a, st) :=
  ⟨hc, Nat.le_refl _⟩

/-- The mutability side condition of a statement: model writes allowed, or `$mutable on` not
allowed, or not written. -/
def MutOK (w ce0 : Bool) (b : Bool) : Prop := w = true ∨ ce0 = false ∨ b = true

theorem MutOK.ce {w ce0 b : Bool} (hm : MutOK w ce0 b) (hw : w = false) : ce0 = false ∨ b = true := by
  rcases hm with hm | hm
  · rw [hw] at hm; cases hm
  · exact hm

theorem MutOK.sub {w ce0 b b' : Bool} (hm : MutOK w ce0 b) (hb : b = true → b' = true) :
    MutOK w ce0 b' :=
  hm.imp id fun h => h.imp id hb

mutual
theorem execStmt_cap : ∀ (s : Stmt) (st : State), CI h heap0 F w ce0 st →
    (∀ g, s.callsFn g = true → F g) → MutOK w ce0 s.noMutOn →
    Okp (SP' h heap0 F w ce0 st) (execStmt h s st)
  | .letDecl x e, st, hc, hF, _ => by
    simp only [execStmt]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Stmt.callsFn, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, hv1⟩
    exact ⟨hc1.bind x hv1, hle1⟩
  | .assign lhs e, st, hc, hF, _ => by
    simp only [execStmt]
    refine Okp.bind (execAssign_cap hc (fun g hg => hF g (by simp [Stmt.callsFn, hg]))
      (fun g hg => hF g (by simp [Stmt.callsFn, hg]))) ?_
    intro st1 hs
    exact hs
  | .ret e, st, hc, hF, _ => by
    simp only [execStmt]
    refine Okp.bind (evalExpr_cap e st hc fun g hg => hF g (by simp [Stmt.callsFn, hg])) ?_
    rintro ⟨v, st1⟩ ⟨hc1, hle1, _⟩
    exact ⟨hc1, hle1⟩
  | .compound lhs op e, st, hc, hF, _ => by
    simp only [execStmt, execCompound_eq]
    refine Okp.bind ?_ fun st1 hs => hs
    refine Okp.bind (evalExpr_cap lhs st hc fun g hg => hF g (by simp [Stmt.callsFn, hg])) ?_
    rintro ⟨lv, st1⟩ ⟨hc1, hle1, hv1⟩
    refine Okp.bind (evalExpr_cap e st1 hc1 fun g hg => hF g (by simp [Stmt.callsFn, hg])) ?_
    rintro ⟨rv, st2⟩ ⟨hc2, hle2, hv2⟩
    exact (compoundCore_cap hc2 _ op (hv1.mono hle2) hv2).mono
      fun s hs => hs.weaken (Nat.le_trans hle1 hle2)
  | .directive d on, st, hc, _, hm => by
    cases d
    · -- `$mutable`
      simp only [execStmt]
      split
      · exact trivial
      · rename_i hne
        refine SP'.here (hc.setMutable fun hw => ?_) _
        rcases hm.ce hw with hce | hon
        · have := hc.ce; cases on
          · rfl
          · simp_all
        · cases on
          · rfl
          · simp [Stmt.noMutOn] at hon
    · exact SP'.here (hc.withCS on) _
  | .ifElse [] els, st, hc, hF, hm => by
    simp only [execStmt]
    refine Okp.bind (execOpt_cap els st hc (fun g hg => hF g (by simp [Stmt.callsFn,
      Stmt.callsFnArms, hg])) (hm.sub fun h => by simp_all [Stmt.noMutOn, Stmt.noMutOnArms])) ?_
    rintro ⟨r, st1⟩ ⟨hc1, hle1⟩
    refine ⟨?_, ?_⟩
    · dsimp only
      split
      · exact hc1
      · refine hc1.setMutable fun hw => ?_
        rw [hc.ce, hc.immut hw]
        exact mutAfter_false ce0 _ (hm.ce hw)
    · dsimp only
      split <;> exact hle1
  | .ifElse ((c0, b0) :: rest) els, st, hc, hF, hm => by
    have hFs : ∀ g, Stmt.callsFnArms g ((c0, b0) :: rest) = true ∨ Stmt.callsFnOpt g els = true →
        F g := fun g hg => hF g (by simp only [Stmt.callsFn]; simp_all)
    have hMs : MutOK w ce0 (Stmt.noMutOnList b0) ∧ MutOK w ce0 (Stmt.noMutOnArms rest) ∧
        MutOK w ce0 (Stmt.noMutOnOpt els) :=
      ⟨hm.sub fun h => by simp_all [Stmt.noMutOn, Stmt.noMutOnArms],
       hm.sub fun h => by simp_all [Stmt.noMutOn, Stmt.noMutOnArms],
       hm.sub fun h => by simp_all [Stmt.noMutOn, Stmt.noMutOnArms]⟩
    have hb0 : w = false → Stmt.mutAfterBlock st.opts.canEnableMutable b0 st.opts.isMutable = false :=
      fun hw => by rw [hc.ce, hc.immut hw]; exact mutAfterBlock_false ce0 _ (hMs.1.ce hw)
    have hEls : w = false → Stmt.mutAfterOpt st.opts.canEnableMutable els
        (Stmt.mutAfterBlock st.opts.canEnableMutable b0 st.opts.isMutable) = false :=
      fun hw => by rw [hb0 hw, hc.ce]; exact mutAfterOpt_false ce0 _ (hMs.2.2.ce hw)
    have hEnd : w = false →
        Stmt.mutAfter st.opts.canEnableMutable (.ifElse ((c0, b0) :: rest) els) st.opts.isMutable = false :=
      fun hw => by rw [hc.ce, hc.immut hw]; exact mutAfter_false ce0 _ (hm.ce hw)
    simp only [execStmt]
    refine Okp.bind (evalExpr_cap c0 st hc fun g hg => hFs g (by simp [Stmt.callsFnArms, hg])) ?_
    rintro ⟨cv, st1⟩ ⟨hc1, hle1, _⟩
    refine Okp.bind_any fun b => ?_
    have fin : ∀ y : Option Value × State, SP' h heap0 F w ce0 st1 y →
        Okp (SP' h heap0 F w ce0 st) (pure (y.1, if y.1.isSome = true then y.2 else
          y.2.setMutable (Stmt.mutAfter st.opts.canEnableMutable (.ifElse ((c0, b0) :: rest) els)
            st.opts.isMutable))) := by
      rintro ⟨r, st2⟩ ⟨hc2, hle2⟩
      refine ⟨?_, ?_⟩
      · dsimp only
        split
        · exact hc2
        · exact hc2.setMutable hEnd
      · dsimp only
        split <;> exact Nat.le_trans hle1 hle2
    dsimp only
    split
    · exact Okp.bind (execBlock_cap b0 st1 hc1 (fun g hg => hFs g (by simp [Stmt.callsFnArms, hg]))
        hMs.1) fin
    · refine Okp.bind (execArms_cap rest _ st1 hc1
        (fun g hg => hFs g (by simp [Stmt.callsFnArms, hg])) hMs.2.1 hEls) ?_
      rintro ⟨hit, st2⟩ ⟨hc2, hle2⟩
      dsimp only
      split
      · exact fin _ ⟨hc2, hle2⟩
      · exact Okp.bind (execOpt_cap els _ (hc2.setMutable hb0)
          (fun g hg => hFs g (by simp [hg])) hMs.2.2) fun y hy => fin y ⟨hy.1, Nat.le_trans hle2 hy.2⟩
theorem execBlock_cap : ∀ (ss : List Stmt) (st : State), CI h heap0 F w ce0 st →
    (∀ g, Stmt.callsFnList g ss = true → F g) → MutOK w ce0 (Stmt.noMutOnList ss) →
    Okp (SP' h heap0 F w ce0 st) (execBlock h ss st)
  | [], st, hc, _, _ => SP'.here hc _
  | s :: ss, st, hc, hF, hm => by
    simp only [execBlock]
    refine Okp.bind (execStmt_cap s st hc (fun g hg => hF g (by simp [Stmt.callsFnList, hg]))
      (hm.sub fun h => by simp_all [Stmt.noMutOnList])) ?_
    rintro ⟨r, st1⟩ ⟨hc1, hle1⟩
    dsimp only
    split
    · exact ⟨hc1, hle1⟩
    · exact (execBlock_cap ss st1 hc1 (fun g hg => hF g (by simp [Stmt.callsFnList, hg]))
        (hm.sub fun h => by simp_all [Stmt.noMutOnList])).mono
        fun r hr => ⟨hr.1, Nat.le_trans hle1 hr.2⟩
theorem execArms_cap : ∀ (arms : List (Expr × List Stmt)) (mBase : Bool) (st : State),
    CI h heap0 F w ce0 st → (∀ g, Stmt.callsFnArms g arms = true → F g) →
    MutOK w ce0 (Stmt.noMutOnArms arms) → (w = false → mBase = false) →
    Okp (SP' h heap0 F w ce0 st) (execArms h arms mBase st)
  | [], _, st, hc, _, _, _ => SP'.here hc _
  | (c, b) :: rest, mBase, st, hc, hF, hm, hb => by
    simp only [execArms]
    refine Okp.bind (evalExpr_cap c st hc fun g hg => hF g (by simp [Stmt.callsFnArms, hg])) ?_
    rintro ⟨cv, st1⟩ ⟨hc1, hle1, _⟩
    refine Okp.bind_any fun bb => ?_
    split
    · refine Okp.bind (execBlock_cap b _ (hc1.setMutable fun hw => ?_)
        (fun g hg => hF g (by simp [Stmt.callsFnArms, hg]))
        (hm.sub fun h => by simp_all [Stmt.noMutOnArms])) ?_
      · rw [hc1.ce, hb hw]
        exact mutAfterArmsRev_false ce0 _ ((hm.sub fun h => by simp_all [Stmt.noMutOnArms]).ce hw)
      · rintro ⟨r, st2⟩ ⟨hc2, hle2⟩
        exact ⟨hc2, Nat.le_trans hle1 hle2⟩
    · exact (execArms_cap rest mBase st1 hc1 (fun g hg => hF g (by simp [Stmt.callsFnArms, hg]))
        (hm.sub fun h => by simp_all [Stmt.noMutOnArms]) hb).mono
        fun r hr => ⟨hr.1, Nat.le_trans hle1 hr.2⟩
theorem execOpt_cap : ∀ (o : Option (List Stmt)) (st : State), CI h heap0 F w ce0 st →
    (∀ g, Stmt.callsFnOpt g o = true → F g) → MutOK w ce0 (Stmt.noMutOnOpt o) →
    Okp (SP' h heap0 F w ce0 st) (execOpt h o st)
  | none, st, hc, _, _ => SP'.here hc _
  | some b, st, hc, hF, hm => by
    simp only [execOpt]
    exact execBlock_cap b st hc (fun g hg => hF g (by simp [Stmt.callsFnOpt, hg]))
      (hm.sub fun h => by simp_all [Stmt.noMutOnOpt])
end

end

/-! ## Runs -/

/-- The initial state of `run` satisfies the capability invariant. -/
theorem CI.init (h : Host) (S : Schema) (o : Opts) (heap : Heap) (F : String → Prop) (w : Bool)
    (hW : w = false → o.mutability ≠ .defaultMutable) (vars : List (String × Ty)) :
    CI h heap F w (ActiveOpts.ofOpts o).canEnableMutable
      { env := vars.map (fun (x, t) => (x, t.missing)), heap, opts := ActiveOpts.ofOpts o,
        trace := [], schema := S, tys := vars } := by
  refine ⟨Nat.le_refl _, ?_, ?_, ?_, by simp, fun _ _ _ => rfl, rfl, ?_⟩
  · intro p hp
    simp only [List.mem_map] at hp
    obtain ⟨⟨x, t⟩, _, rfl⟩ := hp
    exact GV.tyMissing t
  · intro r hr x hx
    rcases hr with hr | ⟨h1, h2⟩
    · exact GV.of_reach fun m hm => Reach.elem hr hx hm
    · exact absurd h2 (Nat.not_lt_of_le h1)
  · intro o ho p v hv
    exact GV.of_reach fun m hm => Reach.prop ho hv hm
  · intro hw
    have := hW hw
    simp only [ActiveOpts.ofOpts]
    cases hm : o.mutability <;> simp_all <;> decide

/-- Every successful `run` ends in a state satisfying the capability invariant, for any choice
of allowed functions `F` that covers the program's calls and any write permission `w`
compatible with the options and the program text. -/
theorem run_cap (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program) (F : String → Prop)
    (w : Bool) (hW : w = false → o.mutability ≠ .defaultMutable)
    (hF : ∀ g, p.callsFn g = true → F g)
    (hM : MutOK w (ActiveOpts.ofOpts o).canEnableMutable p.noMutOn) :
    Okp (fun r => CI h heap F w (ActiveOpts.ofOpts o).canEnableMutable r.2) (run h S o heap p) := by
  unfold run
  refine Okp.bind_any fun vars => ?_
  have hc := CI.init h S o heap F w hW vars
  cases p with
  | block ss =>
    exact (execBlock_cap ss _ hc hF hM).mono fun r hr => hr.1
  | expr e =>
    refine Okp.bind (evalExpr_cap e _ hc hF) ?_
    rintro ⟨v, st1⟩ ⟨hc1, _, _⟩
    exact hc1

/-! ## G1: capability -/

/-- **G1 (capability).** Every effect of a successful run is allowed:
* `readProp o _` and `writeProp o _` only on an object `o` reachable, in the initial heap, from
  the model root or from a value a host function can return (through object properties,
  dictionary entries and list elements);
* `hostCall f` only for a function `f` whose name occurs in the program text (`Program.callsFn`);
* `writeList` and `regexCall` without restriction (in-place writes to lists are covered by G2).

**No I/O:** `Effect` has no other constructors, and every evaluator function is a pure Lean
function of its arguments, so a run has no effect outside its trace and its final heap.

The reachable set includes host results because a host function may hand the script any
object, and the script may then read and write it: `G1_cex_hostObject` (Counterexamples.lean)
reads an object that is not reachable from the root. When host functions return no objects or
lists, the set is exactly the objects reachable from the model root (`G1_capability_rootOnly`).

"Host function" includes the model type's public methods and its inherited `System.Object`
members (C# resolves calls on the model type first, tools.cs:198), so `f` ranges over those
names too. `GetType()` is such a call, and the reflection object it returns (with its property
chains, e.g. `GetType().Assembly.Location`) is a host result: it is in the reachable set, and
its exposure is covered by H1, not ruled out by this theorem.
-/
theorem G1_capability (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (v : Option Value) (st : State) (hr : run h S o heap p = .ok (v, st)) :
    ∀ e ∈ st.trace, e.allowed (Reach (hostRoots h) heap) (fun f => p.callsFn f = true) := by
  have hc := (run_cap h S o heap p (fun f => p.callsFn f = true) true (by simp) (fun _ hg => hg)
    (Or.inl rfl)).of_eq hr
  intro e he
  have := hc.trace e he
  cases e <;> simp_all [EOK, Effect.allowed]

/-- Without objects or lists from host functions, reachability from the host roots is
reachability from the model root. -/
theorem Reach.rootOnly {h : Host} {heap : Heap}
    (hno : ∀ f args v, h.fn f args = .ok v → v.node = none) {n : Node}
    (hn : Reach (hostRoots h) heap n) : Reach modelRoot heap n := by
  induction hn with
  | root hr =>
    rcases hr with rfl | ⟨f, args, v, hv, hn⟩
    · exact Reach.root rfl
    · rw [hno f args v hv] at hn; cases hn
  | prop _ hv hn ih => exact Reach.prop ih hv hn
  | elem _ hx hn ih => exact Reach.elem ih hx hn

/-- **G1, as ruled**: when host functions return no objects and no lists, property reads and
writes are only on objects reachable from the model root through properties and list
elements. The hypothesis covers every callable name, including the model type's own methods.
A host that faithfully models C# never satisfies it: `GetType()` (an inherited `System.Object`
member) is always callable and returns an object. For real models the general `G1_capability`
(with H1) applies. -/
theorem G1_capability_rootOnly (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (hno : ∀ f args v, h.fn f args = .ok v → v.node = none)
    (v : Option Value) (st : State) (hr : run h S o heap p = .ok (v, st)) :
    ∀ e ∈ st.trace, e.allowed (Reach modelRoot heap) (fun f => p.callsFn f = true) := by
  intro e he
  have := G1_capability h S o heap p v st hr e he
  cases e <;> simp only [Effect.allowed] at this ⊢
  · exact Reach.rootOnly hno this
  · exact Reach.rootOnly hno this
  all_goals exact this

/-! ## G2: immutability -/

/-- The modes in which a run may not write the model: `Immutable`, or `DefaultImmutable` with
no `$mutable on` anywhere in the program text. -/
def ImmutableMode (o : Opts) (p : Program) : Prop :=
  o.mutability = .immutable ∨ (o.mutability = .defaultImmutable ∧ p.noMutOn = true)

/-- **G2 (no model property writes).** Under `ImmutableMode`, a successful run emits no
`writeProp` and leaves every object property of the heap exactly as it was. No conformance
hypothesis is needed. (A `$mutable on` in a branch that never runs still enables writes under
`DefaultImmutable`, see `G14_mutableIsTextual`; hence the condition is on the program text.) -/
theorem G2_noModelWrites (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (hmode : ImmutableMode o p) (v : Option Value) (st : State)
    (hr : run h S o heap p = .ok (v, st)) :
    (∀ ob q, Effect.writeProp ob q ∉ st.trace) ∧ (∀ ob q, st.heap.objs ob q = heap.objs ob q) := by
  have hW : false = false → o.mutability ≠ .defaultMutable := by
    intro _ hm; rcases hmode with h1 | ⟨h1, _⟩ <;> rw [hm] at h1 <;> cases h1
  have hM : MutOK false (ActiveOpts.ofOpts o).canEnableMutable p.noMutOn := by
    rcases hmode with h1 | ⟨_, h2⟩
    · right; left; simp only [ActiveOpts.ofOpts, h1]; decide
    · right; right; exact h2
  have hc := (run_cap h S o heap p (fun _ => True) false hW (fun _ _ => trivial) hM).of_eq hr
  have hnw : ∀ ob q, Effect.writeProp ob q ∉ st.trace := by
    intro ob q hm
    have := hc.trace _ hm
    simp [EOK] at this
  exact ⟨hnw, fun ob q => hc.unw ob q (hnw ob q)⟩

/-- A successful run ends in a state satisfying the typing invariant `Inv` of G10. -/
theorem run_inv (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (kind : ObjId → Option Ty) (hheap : heap.conformsVia S kind)
    (hhost : h.fnConforms kind heap.lists heap.next) (hsig : h.sigWf)
    (v : Option Value) (st : State) (hr : run h S o heap p = .ok (v, st)) :
    ∃ (c : Ctx) (lt : LT), c.next0 = heap.next ∧ c.lists0 = heap.lists ∧ Inv c lt st := by
  cases htc : typecheck h S o p with
  | error e =>
    rw [run_of_typecheck_error htc] at hr; cases hr
  | ok vars =>
    let c : Ctx := ⟨h, S, vars, kind, heap.lists, heap.next⟩
    have hc : CtxOk c := ⟨hheap.1, hheap.2.2.1, hhost, hsig⟩
    have hinv := Inv.init (h := h) (vars := vars) hheap (ActiveOpts.ofOpts o)
    unfold run at hr
    rw [htc] at hr
    simp only [Except.ok_bind'] at hr
    cases p with
    | block ss =>
      obtain ⟨b, ts, hb, htc⟩ := typecheck_block_ok htc
      subst htc
      have ha : Agree ⟨(ActiveOpts.ofOpts o).isMutable, (ActiveOpts.ofOpts o).canEnableMutable, []⟩
          { env := ts.vars.map (fun (x, t) => (x, t.missing)), heap, opts := ActiveOpts.ofOpts o,
            trace := [], schema := S, tys := ts.vars } := ⟨rfl, rfl⟩
      have hs := execBlock_sound c hc ss _ _ _ b ts hinv ha hb (VSub.refl _)
      simp only [] at hr
      rw [hr] at hs
      obtain ⟨lt', _, hi, _⟩ := hs
      exact ⟨c, lt', rfl, rfl, hi⟩
    | expr e =>
      simp only [typecheck] at htc
      obtain ⟨t, ht, htc⟩ := bind_ok htc
      cases htc
      simp only [] at hr
      obtain ⟨⟨v', st'⟩, he, hr⟩ := bind_ok hr
      cases hr
      have hs := evalExpr_sound c hc e _ _ t hinv ht
      rw [he] at hs
      obtain ⟨lt', _, hi, _⟩ := hs
      exact ⟨c, lt', rfl, rfl, hi⟩

/-- **G2 (model lists are never written in place).** On a conforming heap and host, under any
mutability, a successful run emits no `writeList r` for a list `r` of the initial heap
(`r < heap.next`), and leaves its contents unchanged. A script only holds copies of model lists:
`copyList` on every property read and host result; dictionary values and list elements are never
lists (`Ty.propOk`). The conformance hypotheses are needed: a dictionary read returns the stored
value uncopied, so on a heap whose dictionary holds a list where the schema says `num`,
`D['k'] += 4` writes a model list in place (`G2_cex_nonConforming`, Counterexamples.lean). That
heap cannot arise in C#, where the dictionary's static type forbids it. -/
theorem G2_modelListsUntouched (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (kind : ObjId → Option Ty) (hheap : heap.conformsVia S kind)
    (hhost : h.fnConforms kind heap.lists heap.next) (hsig : h.sigWf)
    (v : Option Value) (st : State) (hr : run h S o heap p = .ok (v, st)) :
    ∀ r, r < heap.next → Effect.writeList r ∉ st.trace ∧ st.heap.lists r = heap.lists r := by
  obtain ⟨c, lt, hn, hl, hi⟩ := run_inv h S o heap p kind hheap hhost hsig v st hr
  intro r hr'
  refine ⟨fun hm => ?_, ?_⟩
  · exact absurd hr' (Nat.not_lt_of_le (hn ▸ hi.wl r hm))
  · rw [hi.frozen r (hn ▸ hr'), hl]

/-- Every list reachable from the model root or a host result is a list of the initial heap. -/
theorem Reach.ref_lt {h : Host} {heap : Heap} (hfr : heap.fresh)
    (hhost : ∀ f args v, h.fn f args = .ok v → v.refBelow heap.next) :
    ∀ {n : Node}, Reach (hostRoots h) heap n → ∀ r, n = .ref r → r < heap.next := by
  intro n hn
  induction hn with
  | root hr =>
    intro r hn; subst hn
    rcases hr with hr | ⟨f, args, v, hv, hnode⟩
    · cases hr
    · have := hhost f args v hv
      rcases v with _ | _ | _ | _ | (_ | r') | (_ | o') <;> simp [Value.node] at hnode
      subst hnode; exact this
  | @prop o p v n _ hv hnode _ =>
    intro r hn; subst hn
    have := hfr.1 _ _ _ hv
    rcases v with _ | _ | _ | _ | (_ | r') | (_ | o') <;> simp [Value.node] at hnode
    subst hnode; exact this
  | @elem r0 x n _ hx hnode ih =>
    intro r hn; subst hn
    have := hfr.2 _ (ih r0 rfl) _ hx
    rcases x with _ | _ | _ | _ | (_ | r') | (_ | o') <;> simp [Value.node] at hnode
    subst hnode; exact this

/-- **G2 (immutability).** On a conforming heap and host, under `Immutable`, or under
`DefaultImmutable` when the program text contains no `$mutable on`, a successful run
* emits no `writeProp`;
* emits no `writeList r` for a list `r` reachable from the model root (or from a host result);
* ends with every object property unchanged and every such list unchanged.

So the model, everything reachable from its root, is exactly as before the run. Scripts may still
build and mutate their own lists, and local lists alias each other (`let b = a; b += 2` changes
`a`, see `G2_localAliasing`), but never a model list. -/
theorem G2_immutable (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (kind : ObjId → Option Ty) (hheap : heap.conformsVia S kind)
    (hhost : h.fnConforms kind heap.lists heap.next) (hsig : h.sigWf)
    (hmode : ImmutableMode o p) (v : Option Value) (st : State)
    (hr : run h S o heap p = .ok (v, st)) :
    (∀ ob q, Effect.writeProp ob q ∉ st.trace) ∧
    (∀ r, Reach (hostRoots h) heap (.ref r) → Effect.writeList r ∉ st.trace) ∧
    (∀ ob q, st.heap.objs ob q = heap.objs ob q) ∧
    (∀ r, Reach (hostRoots h) heap (.ref r) → st.heap.lists r = heap.lists r) := by
  obtain ⟨h1, h3⟩ := G2_noModelWrites h S o heap p hmode v st hr
  have hl := G2_modelListsUntouched h S o heap p kind hheap hhost hsig v st hr
  have hlt : ∀ r, Reach (hostRoots h) heap (.ref r) → r < heap.next :=
    fun r hrr => Reach.ref_lt hheap.2.1 hhost.2.1 hrr r rfl
  exact ⟨h1, fun r hrr => (hl r (hlt r hrr)).1, h3, fun r hrr => (hl r (hlt r hrr)).2⟩

/-! ## G14: directive scope -/

theorem execBlock_append (h : Host) : ∀ (pre rest : List Stmt) (st : State),
    execBlock h (pre ++ rest) st = (execBlock h pre st >>= fun r =>
      match r.1 with
      | some v => .ok (some v, r.2)
      | none => execBlock h rest r.2)
  | [], rest, st => rfl
  | s :: ss, rest, st => by
    simp only [List.cons_append, execBlock]
    cases hs : execStmt h s st with
    | error e => rfl
    | ok r =>
      obtain ⟨r, st1⟩ := r
      cases r with
      | some v => rfl
      | none =>
        simp only [Except.ok_bind']
        exact execBlock_append h ss rest st1

/-- **G14 (directive scope).**
1. Every run starts from the options it is given: after `typecheck`, evaluation starts in a
   state whose options are `ActiveOpts.ofOpts o`, with an empty trace and the given heap.
   `run` is a function of its arguments only (G11), so no directive of an earlier run can leak
   into a later one.
2. `$case_sensitive` changes only the option flag, nothing else, at the point where it runs.
3. A block runs its statements in order: statements before a directive run before it, and
   see the options as they were.

`$mutable` is different: it is a compile-time flag, set while the compiler visits the program
text, and so it takes effect textually, even from a branch that never runs
(`G14_mutableIsTextual`, Theorems/Core.lean). On the C# side the case-sensitivity flag lives in
an `AsyncLocal` (StringComparisonContext.cs) that every compiled program resets at its start
from the compiler options (SimpraParserVisitor.cs:51). Whether a nested run inside a host
callback can change it for the outer run is a C# question, not covered by the model. -/
theorem G14_directiveScope (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program) :
    (∀ vars, typecheck h S o p = .ok vars →
      ∃ st0 : State, st0.opts = ActiveOpts.ofOpts o ∧ st0.trace = [] ∧ st0.heap = heap ∧
        run h S o heap p = match p with
          | .block ss => execBlock h ss st0
          | .expr e => evalExpr h e st0 >>= fun r => pure (some r.1, r.2)) ∧
    (∀ (b : Bool) (st : State), execStmt h (.directive .caseSensitive b) st =
      .ok (none, { st with opts := { st.opts with caseSensitive := b } })) ∧
    (∀ (pre rest : List Stmt) (st : State), execBlock h (pre ++ rest) st =
      (execBlock h pre st >>= fun r => match r.1 with
        | some v => .ok (some v, r.2)
        | none => execBlock h rest r.2)) := by
  refine ⟨fun vars htc => ?_, fun _ _ => rfl, execBlock_append h⟩
  let st0 : State :=
    { env := vars.map (fun (x, t) => (x, t.missing)), heap, opts := ActiveOpts.ofOpts o,
      trace := [], schema := S, tys := vars }
  refine ⟨st0, rfl, rfl, rfl, ?_⟩
  unfold run
  rw [htc]
  cases p <;> rfl

/-! ### Examples -/

/-- The final heap's list `r` after a successful run (empty after an error). -/
def listAfter (r : Ref) : Except Err (Option Value × State) → List Value
  | .ok (_, st) => st.heap.lists r
  | .error _ => []

/-- `let a = [1]; let b = a; b += 2; return length(a)`. -/
def aliasProg : Program := .block [
  .letDecl "a" (.list [.num 1]), .letDecl "b" (.var "a"),
  .compound (.var "b") .add (.num 2), .ret (.call "length" [.var "a"])]

/-- `let l = Values; l += 4; l[1] = 9; return length(Values)` (model writes enabled). -/
def localCopyProg : Program := .block [
  .letDecl "l" (.var "Values"), .compound (.var "l") .add (.num 4),
  .assign (.index (.var "l") (.num 1)) (.num 9),
  .ret (.call "length" [.var "Values"])]

/-- `Values += 4; return length(Values)`. -/
def modelAppendProg : Program := .block [.compound (.var "Values") .add (.num 4),
  .ret (.call "length" [.var "Values"])]

/-- `Values[1] = 9; return Values[1]`. -/
def modelIndexProg : Program := .block [.assign (.index (.var "Values") (.num 1)) (.num 9),
  .ret (.index (.var "Values") (.num 1))]

/-- `DefaultMutable` options. -/
def Opts.defMut : Opts := { caseSensitive := true, mutability := .defaultMutable }

/-- **G2 example: aliasing is local.** Local lists alias each other: after `let b = a; b += 2`,
`a` has two elements. The model's list (`Values`, list 0 of `Heap.sample`) is never aliased:
`let l = Values` takes a copy, and `l += 4`, `l[1] = 9` change only the copy, even with model
writes enabled; `Values` keeps its three elements. -/
theorem G2_localAliasing :
    retOf (run Host.sample Schema.sample Opts.defImm Heap.sample aliasProg) =
      some (some (.num (some 2))) ∧
    listAfter 0 (run Host.sample Schema.sample Opts.defImm Heap.sample aliasProg) =
      Heap.sample.lists 0 ∧
    retOf (run Host.sample Schema.sample Opts.defMut Heap.sample localCopyProg) =
      some (some (.num (some 3))) ∧
    listAfter 0 (run Host.sample Schema.sample Opts.defMut Heap.sample localCopyProg) =
      Heap.sample.lists 0 := by
  decide

/-- **G2: an in-place write to a model list is rejected at compile time** (finding F10, fixed),
under every mutability option. Before the fix, `Values += 4` and `Values[1] = 9` were accepted,
went to a fresh copy and were lost (the former `G2_finding_modelListAppendDropped` and
`G2_finding_modelListIndexWriteDropped`: the script read back 3 and 1). -/
theorem G2_modelListWriteRejected :
    errOf (run Host.sample Schema.sample Opts.defMut Heap.sample modelAppendProg) = some (modelListWrite "list") ∧
    errOf (run Host.sample Schema.sample Opts.defMut Heap.sample modelIndexProg) = some (modelListWrite "list") ∧
    errOf (run Host.sample Schema.sample Opts.defImm Heap.sample modelAppendProg) = some (modelListWrite "list") ∧
    errOf (run Host.sample Schema.sample Opts.defImm Heap.sample modelIndexProg) = some (modelListWrite "list") := by
  decide

/-- `$case_sensitive off; return 'a' is 'A'`. -/
def csOff : Program := .block [.directive .caseSensitive false, .ret (.binary .is (.str "a") (.str "A"))]
/-- `return 'a' is 'A'`. -/
def csPlain : Program := .block [.ret (.binary .is (.str "a") (.str "A"))]
/-- `let x = 'a' is 'A'; $case_sensitive off; return x`. -/
def csAfter : Program := .block [.letDecl "x" (.binary .is (.str "a") (.str "A")),
  .directive .caseSensitive false, .ret (.var "x")]

/-- **G14 example.** Under case-sensitive options, `$case_sensitive off` makes the comparison
after it case-insensitive; the same comparison in another run, or before the directive in the
same run, stays case-sensitive. -/
theorem G14_directiveExample :
    retOf (run Host.sample Schema.sample Opts.defImm Heap.sample csOff) = some (some (.bool (some true))) ∧
    retOf (run Host.sample Schema.sample Opts.defImm Heap.sample csPlain) = some (some (.bool (some false))) ∧
    retOf (run Host.sample Schema.sample Opts.defImm Heap.sample csAfter) = some (some (.bool (some false))) := by
  decide +kernel

end Simpra
