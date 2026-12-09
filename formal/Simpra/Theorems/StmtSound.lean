import Simpra.Theorems.TcFacts
/-!
Type soundness of statement execution: assignments, compound assignments, directives, `if`,
blocks. A statement accepted by `typecheck` (with the compile-time mutability flag that the
evaluator tracks through `Stmt.mutAfter`) executes to a run-time result or a run-time error.
-/
namespace Simpra

/-- The evaluator's "is a root property" test agrees with the schema's. -/
theorem root_isSome {c : Ctx} (hc : CtxOk c) {lt st} (h : Inv c lt st) (x : String) :
    (st.heap.objs 0 x).isSome = (c.S.props c.S.root x).isSome := by
  cases hp : c.S.props c.S.root x with
  | none => simp [h.clsNone 0 _ x hc.root hp]
  | some t =>
    obtain ⟨v, hv, _⟩ := h.clsSome 0 _ x t hc.root hp
    simp [hv]

theorem mem_removeFirst {v x : Value} : ∀ {l : List Value}, x ∈ removeFirst v l → x ∈ l
  | [], h => by simp [removeFirst] at h
  | y :: ys, h => by
    simp only [removeFirst] at h
    split at h
    · exact List.mem_cons_of_mem _ h
    · simp only [List.mem_cons] at h ⊢
      rcases h with h | h
      · exact Or.inl h
      · exact Or.inr (mem_removeFirst h)

theorem mem_set_or {l : List Value} {k : Nat} {v x : Value} (h : x ∈ l.set k v) : x ∈ l ∨ x = v := by
  induction l generalizing k with
  | nil => simp at h
  | cons y ys ih =>
    cases k with
    | zero =>
      simp only [List.set, List.mem_cons] at h
      rcases h with h | h
      · exact Or.inr h
      · exact Or.inl (List.mem_cons_of_mem _ h)
    | succ k =>
      simp only [List.set, List.mem_cons] at h
      rcases h with h | h
      · exact Or.inl (by simp [h])
      · rcases ih h with h' | h'
        · exact Or.inl (List.mem_cons_of_mem _ h')
        · exact Or.inr h'

/-- Postcondition of a state-returning operation. -/
def SP0 (c : Ctx) (lt : LT) (st st' : State) : Prop :=
  ∃ lt', LtExt lt lt' ∧ Inv c lt' st' ∧ st'.opts = st.opts

theorem execAssign_sound {c : Ctx} (hc : CtxOk c) {lt st} (h : Inv c lt st) {ts : TState}
    (hm : st.opts.isMutable = ts.isMutable) (hs : VSub ts.vars c.tys) {lhs rhs tgt tr bt}
    (htg : tcTarget c.h c.S ts.vars lhs = .ok tgt) (htr : tcExpr c.h c.S ts.vars rhs = .ok tr)
    (has : assignTy ts tgt tr = .ok bt) :
    Sound (SP0 c lt st) (execAssign c.h lhs rhs st) := by
  have htr' := tcExpr_mono c.h c.S hs rhs tr htr
  unfold execAssign
  simp only []
  rw [show (fun x => (st.heap.objs 0 x).isSome) = (fun x => (c.S.props c.S.root x).isSome) from
    funext (root_isSome hc h)]
  -- the compile-time mutability check
  have hmut : ¬ ((!st.opts.isMutable && isMemberLhs (fun x => (c.S.props c.S.root x).isSome) lhs) = true) := by
    intro hb
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hb
    obtain ⟨hb1, hb2⟩ := hb
    rw [hm] at hb1
    cases lhs with
    | var x =>
      simp only [isMemberLhs] at hb2
      simp only [tcTarget] at htg
      cases hp : c.S.props c.S.root x with
      | none => simp [hp] at hb2
      | some t =>
        rw [hp] at htg; cases htg
        simp [assignTy, hb1] at has
    | member e p =>
      simp only [tcTarget] at htg
      obtain ⟨te, _, htg⟩ := bind_ok htg
      split at htg
      · split at htg
        · cases htg; simp [assignTy, hb1] at has
        · simp [argEx] at htg
      · simp [argEx] at htg
    | _ => simp [isMemberLhs] at hb2
  rw [if_neg hmut]
  cases lhs with
  | var x =>
    simp only [tcTarget] at htg
    cases hp : c.S.props c.S.root x with
    | some t =>
      rw [hp] at htg; cases htg
      simp only []
      rw [root_isSome hc h x, hp]
      simp only [Option.isSome_some, if_true]
      simp only [assignTy] at has
      split at has
      · cases has
      · split at has
        · rename_i hcv
          refine Sound.bind (evalExpr_sound c hc rhs st lt tr h htr') ?_
          rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
          exact (writeProp_ok h1 hc.root hp hv1 hcv).mono
            (fun st' ⟨h2, _, hopt2⟩ => ⟨lt1, he1, h2, hopt2.trans hopt1⟩)
        · simp [ioe] at has
    | none =>
      rw [hp] at htg
      simp only []
      rw [root_isSome hc h x, hp]
      simp only [Option.isSome_none]
      cases hl : ts.vars.lookup x with
      | none => rw [hl] at htg; cases htg
      | some t =>
        rw [hl] at htg; cases htg
        simp only [assignTy] at has
        split at has
        · rename_i hcv
          refine Sound.bind (evalExpr_sound c hc rhs st lt tr h htr') ?_
          rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
          have hty := hs x t hl
          obtain ⟨old, hold, hvo⟩ := h1.env x t hty
          simp only [State.lookup, hold]
          have hvt := VT.ofConvVar hcv hv1
          rw [VT.sameCtor hvo hvt]
          simp only [Bool.true_or, if_true]
          exact ⟨lt1, he1, h1.bind hty hvt, hopt1⟩
        · simp [ioe] at has
  | member e p =>
    simp only [tcTarget] at htg
    obtain ⟨te, hte, htg⟩ := bind_ok htg
    split at htg
    · rename_i cl
      split at htg
      · rename_i t hp
        cases htg
        simp only [assignTy] at has
        split at has
        · cases has
        · split at has
          · rename_i hcv
            refine Sound.bind (evalExpr_sound c hc e st lt _ h (tcExpr_mono c.h c.S hs e _ hte)) ?_
            rintro ⟨ov, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
            refine Sound.bind (evalExpr_sound c hc rhs st1 lt1 tr h1 htr') ?_
            rintro ⟨v, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
            rcases ov with _ | _ | _ | _ | _ | (_ | o) <;> (try (revert hv1; simp [VT]; done))
            · exact (Sound.err (by simp [Err.runtime]))
            · simp only [VT] at hv1
              exact (writeProp_ok h2 hv1 hp hv2 hcv).mono
                (fun st' ⟨h3, _, hopt3⟩ => ⟨lt2, he1.trans he2, h3, hopt3.trans (hopt2.trans hopt1)⟩)
          · simp [ioe] at has
      · simp [argEx] at htg
    · simp [argEx] at htg
  | index e i =>
    simp only [tcTarget] at htg
    obtain ⟨t, ht, htg⟩ := bind_ok htg
    obtain ⟨ti, hti, htg⟩ := bind_ok htg
    obtain ⟨te, hix, htg⟩ := bind_ok htg
    split at htg
    · rename_i u
      cases htg
      simp only [indexTy] at hix
      split at hix
      · rename_i hti'
        subst hti'
        cases hix
        simp only [assignTy] at has
        split at has
        · rename_i hcv
          refine Sound.bind (evalExpr_sound c hc e st lt _ h (tcExpr_mono c.h c.S hs e _ ht)) ?_
          rintro ⟨lv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
          refine Sound.bind (evalExpr_sound c hc i st1 lt1 _ h1 (tcExpr_mono c.h c.S hs i _ hti)) ?_
          rintro ⟨iv, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
          refine Sound.bind (evalExpr_sound c hc rhs st2 lt2 tr h2 htr') ?_
          rintro ⟨v, st3⟩ ⟨lt3, he3, h3, hv3, henv3, hopt3⟩
          have he13 := he2.trans he3
          have hlv := hv1.mono he13
          rcases lv with _ | _ | _ | _ | rf | _ <;> (try (revert hlv; simp [VT]; done))
          rcases iv with _ | _ | _ | _ | _ | _ <;> (try (revert hv2; simp [VT]; done))
          simp only []
          refine Sound.bind (Sound.checked (P := fun _ => True) _ (fun _ => trivial)) fun q _ => ?_
          refine Sound.bind (toInt32_sound (P := fun _ => True) q (fun _ => trivial)) fun k _ => ?_
          have hel := elems_vt h3 hlv
          have hvt := VT.ofConvVar hcv hv3
          rw [allSame_of_vt hvt hel]
          simp only [Bool.not_true, Bool.false_eq_true, if_false]
          rcases rf with _ | r
          · exact Sound.err (by simp [Err.runtime])
          · simp only []
            split
            · simp only [VT] at hlv
              refine ⟨lt3, he1.trans he13, h3.writeList hlv ?_, ?_⟩
              · intro x hx
                rcases mem_set_or hx with hx | rfl
                · exact hel x hx
                · exact hvt
              · simp only [State.writeList_opts]; exact hopt3.trans (hopt2.trans hopt1)
            · exact Sound.err (by simp [Err.runtime])
        · simp [ioe] at has
      · simp [ioe] at hix
    · cases htg
      simp only [assignTy] at has
      split at has <;> simp [argEx, ioe] at has
  | _ =>
    simp only [tcTarget] at htg
    obtain ⟨_, _, htg⟩ := bind_ok htg
    cases htg
    simp only [assignTy] at has
    split at has <;> simp [argEx, ioe] at has

/-! ### Compound assignment -/

/-- The part of `execCompound` after both operands are evaluated, with the assignable local
variable `L` (if any) abstracted. `execCompound_eq` shows `execCompound` is exactly this. -/
def compoundCore (L : Option String) (op : AddSub) (lv rv : Value) (st : State) : Except Err State :=
  let store (v : Value) (st : State) : State := match L with
    | some x => st.bind x v
    | none => st
  let (lv, rv) := Value.unify lv rv
  match lv, rv with
  -- Types/SimpraNumber.cs:106-107
  | .num a, .num b => do
    let q ← (if op == .add then (numD a).add (numD b) else (numD a).sub (numD b)).checked
    pure (store (.num (some q)) st)
  -- Types/SimpraString.cs:63-64 (no SubtractAndAssign)
  | .str a, .str b =>
    if op == .add then do
      checkSize ((strD a).length + (strD b).length)
      pure (store (.str (some (strD a ++ strD b))) st)
    else typeErr "SubtractAndAssign"
  -- Types/SimpraBool.cs:68-69: += is AND, -= is OR
  | .bool a, .bool b =>
    pure (store (.bool (some (if op == .add then boolD a && boolD b else boolD a || boolD b))) st)
  -- Types/SimpraDate.cs:77-78
  | .date a, .date b => do
    let t ← checkTicks (if op == .add then dateD a + dateD b else dateD a - dateD b)
    pure (store (.date (some t)) st)
  -- Types/SimpraList.cs:50-54
  | .list (some r), x =>
    let xs := st.heap.lists r
    let ys : List Value := match x with
      | .list rb =>
        let other := st.elems rb
        if op == .add then xs ++ other else xs.filter (fun e => !containsEq other e)
      | _ => if op == .add then xs ++ [x] else removeFirst x xs
    match x with
    | .list _ => do checkSize ys.length; .ok (st.writeList r ys)
    | _ => if allSame x xs then do checkSize ys.length; .ok (st.writeList r ys) else typeErr "AddAndAssign element type"
  -- Missing list: `SimpraList(null)` still owns an empty `List<T>` (Types/SimpraList.cs:15),
  -- which `AddAndAssign` fills (controller run: `let l = NullList; l += 4; return length(l)` → 1).
  -- Model boundary: the result is a present list here; C# keeps HasValue = false.
  | .list none, x =>
    let ys : List Value := match x with
      | .list rb => if op == .add then st.elems rb else []
      | _ => if op == .add then [x] else []
    let (r, st) := st.alloc ys
    pure (store (.list (some r)) st)
  | _, _ => typeErr "AddAndAssign/SubtractAndAssign"


/-- The local variable `+=`/`-=` writes back to: a non-root identifier. -/
def localOf (lhs : Expr) (st : State) : Option String :=
  match lhs with
  | .var x => if (st.heap.objs 0 x).isSome then none else some x
  | _ => none

theorem execCompound_eq (h : Host) (lhs : Expr) (op : AddSub) (rhs : Expr) (st : State) :
    execCompound h lhs op rhs st =
      (evalExpr h lhs st >>= fun p => evalExpr h rhs p.2 >>= fun q =>
        compoundCore (localOf lhs q.2) op p.1 q.1 q.2) := rfl

theorem compound_unify {kind lt op tl tr lv rv} (hsig : compoundSig op tl tr = true)
    (hl : VT kind lt tl lv) (hr : VT kind lt tr rv) : Value.unify lv rv = (lv, rv) := by
  unfold Value.unify
  rcases lv with _ | _ | _ | _ | _ | (_ | o) <;> rcases rv with _ | _ | _ | _ | _ | (_ | o') <;>
    simp [Value.isUntyped, Value.isScalar]
  all_goals cases tl <;> cases tr <;> simp_all [VT, compoundSig]

@[simp] theorem AddSub.beq_add_add : (AddSub.add == AddSub.add) = true := rfl
@[simp] theorem AddSub.beq_sub_sub : (AddSub.sub == AddSub.sub) = true := rfl
@[simp] theorem AddSub.beq_sub_add : (AddSub.sub == AddSub.add) = false := rfl
@[simp] theorem AddSub.beq_add_sub : (AddSub.add == AddSub.sub) = false := rfl

theorem map_ite' {α β} (f : α → β) (p : Prop) [Decidable p] (x y : Except Err α) :
    (f <$> if p then x else y) = if p then f <$> x else f <$> y := by
  split <;> rfl

theorem allSame_elems {c : Ctx} {lt st u r v} (h : Inv c lt st) (hr : VT c.kind lt (.list u) (.list (some r)))
    (hv : VT c.kind lt u v) : ∀ x ∈ st.heap.lists r, x.sameCtor v = true :=
  fun x hx => VT.sameCtor ((h.ltl r u hr).2.2 x hx) hv

theorem SP0.here {c lt st} (h : Inv c lt st) : SP0 c lt st st := ⟨lt, LtExt.refl lt, h, rfl⟩

theorem SP0.allocBind {c lt st z u l} (h : Inv c lt st) (hz : c.tys.lookup z = some (.list u))
    (hl : ∀ x ∈ l, VT c.kind lt u x) :
    SP0 c lt st ((st.alloc l).2.bind z (.list (some (st.alloc l).1))) :=
  ⟨_, LtExt.set h u, (h.allocScript u l hl).bind hz (by simp [VT, LT.set, State.alloc_fst]), rfl⟩

theorem SP0.writeList {c lt st r u l} (h : Inv c lt st) (hr : VT c.kind lt (.list u) (.list (some r)))
    (hl : ∀ x ∈ l, VT c.kind lt u x) : SP0 c lt st (st.writeList r l) :=
  ⟨lt, LtExt.refl lt, h.writeList hr hl, rfl⟩

theorem SP0.bind {c lt st z t v} (h : Inv c lt st) (hz : c.tys.lookup z = some t)
    (hv : VT c.kind lt t v) : SP0 c lt st (st.bind z v) :=
  ⟨lt, LtExt.refl lt, h.bind hz hv, rfl⟩

theorem SP0.allocModel {c lt st} (h : Inv c lt st) (l : List Value) : SP0 c lt st (st.alloc l).2 :=
  ⟨lt, LtExt.refl lt, h.allocModel l, rfl⟩

theorem lists_vt {c lt st r u} (h : Inv c lt st) (hr : VT c.kind lt (.list u) (.list (some r))) :
    ∀ x ∈ st.heap.lists r, VT c.kind lt u x := (h.ltl r u hr).2.2

macro "lelems_tac" : tactic => `(tactic| (
  intro x hx
  first
  | (simp only [State.elems, List.mem_append, List.mem_singleton, List.not_mem_nil, or_false, false_or] at hx; done)
  | exact lists_vt (by assumption) (by assumption) x hx
  | exact elems_vt (by assumption) (by assumption) x hx
  | (simp only [List.mem_append, List.mem_singleton] at hx
     rcases hx with hx | hx
     · first | exact lists_vt (by assumption) (by assumption) x hx | exact elems_vt (by assumption) (by assumption) x hx
     · first | (subst hx; assumption) | exact elems_vt (by assumption) (by assumption) x hx)
  | exact lists_vt (by assumption) (by assumption) x (List.mem_of_mem_filter hx)
  | exact lists_vt (by assumption) (by assumption) x (mem_removeFirst hx)
  | (simp only [List.mem_singleton] at hx; subst hx; assumption)
  | exact lists_vt (by assumption) (by assumption) x (List.mem_filter.mp hx).1
  | (simp at hx; done)))

macro "sp_step" : tactic => `(tactic| first
  | ((with_reducible apply Sound.pure'); (with_reducible exact SP0.here (by assumption)))
  | ((with_reducible apply Sound.pure'); (with_reducible apply SP0.bind (by assumption) (by assumption)); trivial)
  | ((with_reducible apply Sound.pure'); (with_reducible apply SP0.allocModel (by assumption)))
  | ((with_reducible apply Sound.err); simp [Err.runtime, KnownUnlisted]; done)
  | (simp only [Except.error_bind']; (with_reducible apply Sound.err); simp [Err.runtime, KnownUnlisted]; done)
  | ((with_reducible apply Sound.split) <;> intro)
  | ((with_reducible apply Sound.split_bind) <;> intro)
  | ((with_reducible apply Sound.ok_bind); try dsimp only)
  | (simp only [Except.error_bind', Except.ok_bind', throw_eq]; done)
  | ((with_reducible apply Sound.ok); (with_reducible exact SP0.here (by assumption)))
  | ((with_reducible apply Sound.pure'); (with_reducible apply SP0.allocBind (by assumption) (by assumption)); lelems_tac)
  | ((with_reducible apply Sound.ok); (with_reducible apply SP0.writeList (by assumption) (by assumption)); lelems_tac)
  | ((with_reducible apply Sound.ok); (with_reducible apply SP0.bind (by assumption) (by assumption)); trivial))

set_option maxHeartbeats 1000000 in
theorem compoundCore_sound {c : Ctx} {lt st L op tl tr lv rv} (h : Inv c lt st)
    (hsig : compoundSig op tl tr = true) (hl : VT c.kind lt tl lv) (hr : VT c.kind lt tr rv)
    (hL : ∀ x, L = some x → c.tys.lookup x = some tl) :
    Sound (SP0 c lt st) (compoundCore L op lv rv st) := by
  unfold compoundCore
  simp only []
  rw [compound_unify hsig hl hr]
  simp only []
  rcases tl with _ | _ | _ | _ | _ | (_ | _ | _ | _ | _ | a | a | a) | a | a
  all_goals rcases tr with _ | _ | _ | _ | _ | (_ | _ | _ | _ | _ | b | b | b) | b | b
  all_goals simp [compoundSig, Ty.isNestedList] at hsig
  all_goals (try (obtain ⟨rfl, rfl⟩ := hsig))
  all_goals (try subst_vars)
  all_goals rcases lv with (_ | x) | (_ | x) | (_ | x) | (_ | x) | (_ | ra) | oa <;> (try (revert hl; simp [VT]; done))
  all_goals rcases rv with (_ | y) | (_ | y) | (_ | y) | (_ | y) | rb | ob <;> (try (revert hr; simp [VT]; done))
  all_goals rcases L with _ | z
  all_goals (try have hz := hL z rfl)
  all_goals (try cases op)
  all_goals (try (revert hsig; simp; done))
  all_goals simp [checkTicks_eq, checkSize_eq, Dec.checked, map_ite']
  all_goals (try simp only [allSame_of_vt hr (lists_vt h hl), if_true])
  all_goals repeat' sp_step


theorem execCompound_sound {c : Ctx} (hc : CtxOk c) {lt st} (h : Inv c lt st) {ts : TState}
    (hs : VSub ts.vars c.tys) {lhs rhs op tl tr}
    (htl : tcExpr c.h c.S ts.vars lhs = .ok tl) (htr : tcExpr c.h c.S ts.vars rhs = .ok tr)
    (hsig : compoundSig op tl tr = true) :
    Sound (SP0 c lt st) (execCompound c.h lhs op rhs st) := by
  rw [execCompound_eq]
  refine Sound.bind (evalExpr_sound c hc lhs st lt tl h (tcExpr_mono c.h c.S hs lhs tl htl)) ?_
  rintro ⟨lv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
  refine Sound.bind (evalExpr_sound c hc rhs st1 lt1 tr h1 (tcExpr_mono c.h c.S hs rhs tr htr)) ?_
  rintro ⟨rv, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
  dsimp only at h2 hv1 hv2 hopt1 hopt2 ⊢
  have hL : ∀ x, localOf lhs st2 = some x → c.tys.lookup x = some tl := by
    intro x hx
    cases lhs with
    | var y =>
      simp only [localOf] at hx
      split at hx
      · cases hx
      · rename_i hn
        injection hx with hyx
        subst hyx
        rw [root_isSome hc h2] at hn
        simp only [tcExpr] at htl
        cases hp : c.S.props c.S.root y with
        | some _ => simp [hp] at hn
        | none =>
          rw [hp] at htl
          cases hl : ts.vars.lookup y with
          | none => rw [hl] at htl; cases htl
          | some u => rw [hl] at htl; cases htl; exact hs y _ hl
    | _ => simp [localOf] at hx
  exact (compoundCore_sound h2 hsig (hv1.mono he2) hv2 hL).mono
    (fun st' ⟨lt3, he3, h3, hopt3⟩ => ⟨lt3, he1.trans (he2.trans he3), h3, hopt3.trans (hopt2.trans hopt1)⟩)

end Simpra
