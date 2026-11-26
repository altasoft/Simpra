import Simpra.Theorems.Ops
/-!
Type soundness of expression evaluation: an expression that `typecheck` accepts (under the
final variable typing `c.tys`) evaluates, in a state satisfying the invariant, either to a value
of its static type or to a run-time error (`Err.runtime`); never to `compile`/`reject`.
-/
namespace Simpra

/-- Every arm of a `when`: a condition `ConvertToBool` accepts, and a value of type `T`. -/
def ArmsOk (c : Ctx) (arms : List (Expr × Expr)) (T : Ty) : Prop :=
  ∀ p ∈ arms, (∃ tc, tcExpr c.h c.S c.tys p.1 = .ok tc ∧ toBoolOk tc = true) ∧
    tcExpr c.h c.S c.tys p.2 = .ok T

theorem tcWhenRev_ok {c : Ctx} : ∀ {arms : List (Expr × Expr)} {base T : Ty},
    tcWhenRev c.h c.S c.tys arms base = .ok T → base = T ∧ ArmsOk c arms T
  | [], base, T, h => by
    simp only [tcWhenRev] at h; cases h
    exact ⟨rfl, fun p hp => (by cases hp)⟩
  | (ce, te) :: rest, base, T, h => by
    unfold tcWhenRev at h
    cases hn : tcWhenRev c.h c.S c.tys rest base with
    | error e => simp [hn] at h
    | ok nested =>
      cases hc' : tcExpr c.h c.S c.tys ce with
      | error e => simp [hn, hc'] at h
      | ok tc =>
        cases ht' : tcExpr c.h c.S c.tys te with
        | error e => simp [hn, hc', ht'] at h
        | ok tt =>
          simp only [hn, hc', ht', Except.ok_bind'] at h
          split at h
          · simp [ioe] at h
          · split at h
            · simp [argEx] at h
            · rename_i hb hne
              simp at hne h
              subst hne; cases h
              obtain ⟨hb1, hb2⟩ := tcWhenRev_ok hn
              refine ⟨hb1, ?_⟩
              intro p hp
              simp only [List.mem_cons] at hp
              rcases hp with rfl | hp
              · exact ⟨⟨tc, hc', by simpa using hb⟩, ht'⟩
              · exact hb2 p hp

theorem vts_simpra {kind lt t0} : ∀ (ts : List Ty) (vs : List Value), VTs kind lt ts vs →
    (∀ t ∈ ts, t.simpra = t0) → ∀ x ∈ vs, VT kind lt t0 x
  | [], [], _, _, x, hx => by cases hx
  | t :: ts, v :: vs, h, hall, x, hx => by
    simp only [VTs] at h
    simp only [List.mem_cons] at hx
    rcases hx with rfl | hx
    · rw [← hall t (by simp)]; exact VT.simpra h.1
    · exact vts_simpra ts vs h.2 (fun t ht => hall t (by simp [ht])) x hx
  | [], _ :: _, h, _, _, _ => h.elim
  | _ :: _, [], h, _, _, _ => h.elim

theorem listLitTy_ok {kind lt} {ts : List Ty} {vs : List Value} {t : Ty}
    (hl : listLitTy ts = .ok t) (hv : VTs kind lt ts vs) :
    ∃ t0 v vs', vs = v :: vs' ∧ t = .list t0 ∧ ∀ x ∈ vs, VT kind lt t0 x := by
  cases ts with
  | nil => simp [listLitTy, ioe] at hl
  | cons t0 ts =>
    cases vs with
    | nil => simp [VTs] at hv
    | cons v vs =>
      simp only [VTs] at hv
      by_cases h0 : t0 = .rbool
      · simp [listLitTy, h0, ioe] at hl
      by_cases hli : ∃ u, t0 = .list u
      · obtain ⟨u, rfl⟩ := hli
        simp [listLitTy] at hl
      simp only [not_exists] at hli
      simp only [listLitTy, h0, if_false] at hl
      split at hl
      · exfalso
        rename_i hmt
        cases t0 <;> first | exact absurd rfl (hli _) | simp at hmt
      split at hl
      · rename_i hall
        cases hl
        refine ⟨t0, v, vs, rfl, rfl, ?_⟩
        intro x hx
        simp only [List.mem_cons] at hx
        rcases hx with rfl | hx
        · exact hv.1
        · simp only [List.all_eq_true, decide_eq_true_eq] at hall
          exact vts_simpra ts vs hv.2 hall x hx
      · simp [ioe] at hl

theorem VTs.length {kind lt} : ∀ {ts : List Ty} {vs : List Value}, VTs kind lt ts vs → ts.length = vs.length
  | [], [], _ => rfl
  | _ :: _, _ :: _, h => by simp [VTs.length h.2]
  | [], _ :: _, h => h.elim
  | _ :: _, [], h => h.elim

theorem VTs.mono {kind} {lt lt' : LT} (he : LtExt lt lt') : ∀ {ts : List Ty} {vs : List Value},
    VTs kind lt ts vs → VTs kind lt' ts vs
  | [], [], _ => trivial
  | _ :: _, _ :: _, h => ⟨h.1.mono he, VTs.mono he h.2⟩
  | [], _ :: _, h => h.elim
  | _ :: _, [], h => h.elim

/-- Postcondition of `evalList`. -/
def LP (c : Ctx) (lt : LT) (st : State) (ts : List Ty) (r : List Value × State) : Prop :=
  ∃ lt', LtExt lt lt' ∧ Inv c lt' r.2 ∧ VTs c.kind lt' ts r.1 ∧ r.2.env = st.env ∧ r.2.opts = st.opts

/-- Postcondition of `evalArms`. -/
def AP (c : Ctx) (lt : LT) (st : State) (T : Ty) (r : Option Value × State) : Prop :=
  ∃ lt', LtExt lt lt' ∧ Inv c lt' r.2 ∧ (∀ v, r.1 = some v → VT c.kind lt' T v) ∧
    r.2.env = st.env ∧ r.2.opts = st.opts

/-- Under `run`'s typing, a member read through a null object gives `t.nullRead` of the
property's type and .NET nullability. -/
theorem staticNullRead_member_eq {c : Ctx} {lt st e p cl t} (h : Inv c lt st)
    (he : tcExpr c.h c.S c.tys e = .ok (.obj cl)) (hp : c.S.props cl p = some t) :
    staticNullRead c.h (.member e p) st = t.nullRead (c.S.valueType cl p) := by
  simp [staticNullRead, staticTy, h.schema, h.tys, he, hp]

/-- Under `run`'s typing, a dictionary read with no value gives `v.nullRead vt`. -/
theorem staticNullRead_dict_eq {c : Ctx} {lt st e i v vt} (h : Inv c lt st)
    (he : tcExpr c.h c.S c.tys e = .ok (.dict v vt)) :
    staticNullRead c.h (.index e i) st = v.nullRead vt := by
  simp [staticNullRead, staticTy, h.schema, h.tys, he]

/-- Under `run`'s typing, an out-of-range list read gives the element type's missing value. -/
theorem staticNullRead_list_eq {c : Ctx} {lt st e i u} (h : Inv c lt st)
    (he : tcExpr c.h c.S c.tys e = .ok (.list u)) :
    staticNullRead c.h (.index e i) st = u.missing := by
  simp [staticNullRead, staticTy, h.schema, h.tys, he]

mutual

theorem evalExpr_sound (c : Ctx) (hc : CtxOk c) : ∀ (e : Expr) (st : State) (lt : LT) (t : Ty),
    Inv c lt st → tcExpr c.h c.S c.tys e = .ok t → Sound (EP c lt st t) (evalExpr c.h e st)
  | .bool b, st, lt, t, h, htc => by
    simp only [tcExpr] at htc; cases htc
    exact EP.here h trivial
  | .num q, st, lt, t, h, htc => by
    simp only [tcExpr] at htc; cases htc
    simp only [evalExpr, checkedNum_eq]
    split
    · exact EP.here h trivial
    · exact trivial
  | .str s, st, lt, t, h, htc => by
    simp only [tcExpr] at htc; cases htc
    exact EP.here h trivial
  | .list es, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨ts, hts, hl⟩ := bind_ok htc
    simp only [evalExpr]
    refine Sound.bind (evalList_sound c hc es st lt ts h hts) ?_
    rintro ⟨vs, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    obtain ⟨t0, v, vs', rfl, rfl, hall⟩ := listLitTy_ok hl hv1
    simp only []
    rw [allSame_of_vt (hall v (by simp)) hall, if_pos rfl]
    exact (newList_ok h1 hall).mono fun r hr => hr.weaken he1 henv1 hopt1
  | .var x, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    simp only [evalExpr]
    cases hp : c.S.props c.S.root x with
    | some tp =>
      rw [hp] at htc
      cases htc
      obtain ⟨v, hv, _⟩ := h.clsSome 0 c.S.root x _ hc.root hp
      rw [hv]
      simp only [Option.isSome_some, if_true]
      exact readProp_ok h hc.root hp
    | none =>
      rw [hp] at htc
      rw [h.clsNone 0 c.S.root x hc.root hp]
      simp only [Option.isSome_none]
      cases hl : c.tys.lookup x with
      | some tv =>
        rw [hl] at htc
        cases htc
        obtain ⟨v, hv, hvt⟩ := h.env x _ hl
        simp only [State.lookup, hv]
        exact EP.here h hvt
      | none =>
        rw [hl] at htc
        cases htc
  | .call f args, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨ts, hts, hf⟩ := bind_ok htc
    simp only [evalExpr]
    refine Sound.bind (evalList_sound c hc args st lt ts h hts) ?_
    rintro ⟨vs, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    dsimp only at hv1 h1 ⊢
    simp only [h1.schema, h1.tys, hts]
    apply Sound.mono _ (fun r hr => EP.weaken hr he1 henv1 hopt1)
    split at hf
    · rename_i tb hb
      cases hf
      simp only [hb, Option.isSome_some]
      exact callFn_builtin h1 hb hv1
    · rename_i hb
      split at hf
      · rename_i th hs
        cases hf
        simp only [hb, Option.isSome_none]
        exact callFn_host hc h1 hs
      · cases hf
  | .member e p, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨te, hte, hm⟩ := bind_ok htc
    simp only [evalExpr]
    refine Sound.bind (evalExpr_sound c hc e st lt te h hte) ?_
    rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    apply Sound.mono _ (fun r hr => EP.weaken hr he1 henv1 hopt1)
    cases te <;> simp [memberTy, argEx] at hm
    rename_i cl
    split at hm
    · rename_i tp hp
      cases hm
      rcases v with _ | _ | _ | _ | _ | (_ | o) <;> (try (revert hv1; simp [VT]; done))
      · simp only []
        rw [staticNullRead_member_eq h1 hte hp]
        exact EP.here h1 (VT.nullRead _ _ _ _)
      · simp only []
        exact readProp_ok h1 hv1 hp
    · cases hm
  | .index e i, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨te, hte, htc⟩ := bind_ok htc
    obtain ⟨ti, hti, hix⟩ := bind_ok htc
    simp only [evalExpr]
    refine Sound.bind (evalExpr_sound c hc e st lt te h hte) ?_
    rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    refine Sound.bind (evalExpr_sound c hc i st1 lt1 ti h1 hti) ?_
    rintro ⟨iv, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
    apply Sound.mono _ (fun r hr => EP.weaken (EP.weaken hr he2 henv2 hopt2) he1 henv1 hopt1)
    simp only []
    cases te <;> simp [indexTy, notFound, ioe] at hix
    · rename_i u
      split at hix <;> simp at hix
      subst_vars
      rw [staticNullRead_list_eq h2 hte]
      exact indexRead_sound h2 (by simp [indexTy, *]) (hv1.mono he2) hv2 (VT.missing _ _ _)
        (fun _ _ => rfl)
    · rename_i u vt
      split at hix <;> simp at hix
      subst_vars
      rw [staticNullRead_dict_eq h2 hte]
      exact indexRead_sound h2 (by simp [indexTy]) (hv1.mono he2) hv2 (VT.nullRead _ _ _ _)
        (fun _ hu => by cases hu)
  | .hasValue e, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨te, hte, htc⟩ := bind_ok htc
    cases htc
    simp only [evalExpr]
    refine Sound.bind (evalExpr_sound c hc e st lt te h hte) ?_
    rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    exact (EP.here h1 (by simp [VT])).weaken he1 henv1 hopt1
  | .unary op e, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨te, hte, hu⟩ := bind_ok htc
    simp only [evalExpr]
    refine Sound.bind (evalExpr_sound c hc e st lt te h hte) ?_
    rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    refine Sound.bind (unOp_sound hu hv1) fun w hw => ?_
    exact (EP.here h1 hw).weaken he1 henv1 hopt1
  | .percent e, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨te, hte, hp⟩ := bind_ok htc
    split at hp
    · rename_i heq
      subst heq; cases hp
      simp only [evalExpr]
      refine Sound.bind (evalExpr_sound c hc e st lt .num h hte) ?_
      rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
      rcases v with _ | _ | _ | _ | _ | _ <;> (try (revert hv1; simp [VT]; done))
      simp only [Value.isUntyped, checkedNum_eq]
      simp
      split
      · exact (EP.here h1 (by simp [VT])).weaken he1 henv1 hopt1
      · exact trivial
    · simp [ioe] at hp
  | .binary op l r, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨tl, htl, htc⟩ := bind_ok htc
    obtain ⟨tr, htr, hb⟩ := bind_ok htc
    simp only [evalExpr]
    refine Sound.bind (evalExpr_sound c hc l st lt tl h htl) ?_
    rintro ⟨lv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    refine Sound.bind (evalExpr_sound c hc r st1 lt1 tr h1 htr) ?_
    rintro ⟨rv, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
    apply Sound.mono _ (fun r hr => EP.weaken (EP.weaken hr he2 henv2 hopt2) he1 henv1 hopt1)
    exact binOp_ok c hc h2 hb (hv1.mono he2) hv2
  | .chained e lo a conj ro b, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨ta, hta, htc⟩ := bind_ok htc
    obtain ⟨te, hte, htc⟩ := bind_ok htc
    obtain ⟨tb, htb, hch⟩ := bind_ok htc
    split at hch
    · rename_i hs
      cases hch
      simp only [Bool.and_eq_true] at hs
      simp only [evalExpr]
      refine Sound.bind (evalExpr_sound c hc e st lt te h hte) ?_
      rintro ⟨m, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
      refine Sound.bind (evalExpr_sound c hc a st1 lt1 ta h1 hta) ?_
      rintro ⟨av, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
      refine Sound.bind (chainCmp_sound (op := lo) hs.1 (hv1.mono he2) hv2) fun bo _ => ?_
      split
      · exact (EP.here h2 (by simp [VT])).weaken (he1.trans he2) (henv2.trans henv1) (hopt2.trans hopt1)
      · refine Sound.bind (evalExpr_sound c hc e st2 lt2 te h2 hte) ?_
        rintro ⟨m2, st3⟩ ⟨lt3, he3, h3, hv3, henv3, hopt3⟩
        refine Sound.bind (evalExpr_sound c hc b st3 lt3 tb h3 htb) ?_
        rintro ⟨bv, st4⟩ ⟨lt4, he4, h4, hv4, henv4, hopt4⟩
        refine Sound.bind (chainCmp_sound (op := ro) hs.2 (hv3.mono he4) hv4) fun bo' _ => ?_
        exact (EP.here h4 (by simp [VT])).weaken (he1.trans (he2.trans (he3.trans he4)))
          (henv4.trans (henv3.trans (henv2.trans henv1)))
          (hopt4.trans (hopt3.trans (hopt2.trans hopt1)))
    · simp [ioe] at hch
  | .cmp op l r, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨tl, htl, htc⟩ := bind_ok htc
    obtain ⟨tr, htr, hcm⟩ := bind_ok htc
    have ht : t = .rbool := by
      unfold cmpTy at hcm; split at hcm
      · cases hcm; rfl
      · split at hcm <;> simp [argEx, notFound] at hcm
    subst ht
    simp only [evalExpr]
    refine Sound.bind (evalExpr_sound c hc l st lt tl h htl) ?_
    rintro ⟨lv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    refine Sound.bind (evalExpr_sound c hc r st1 lt1 tr h1 htr) ?_
    rintro ⟨rv, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
    refine Sound.bind (compareVals_sound (op := op) hcm (hv1.mono he2) hv2) fun bo _ => ?_
    exact (EP.here h2 (by simp [VT])).weaken (he1.trans he2) (henv2.trans henv1) (hopt2.trans hopt1)
  | .and l r, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨tl, htl, htc⟩ := bind_ok htc
    obtain ⟨tr, htr, hb⟩ := bind_ok htc
    split at hb
    · rename_i hs
      cases hb
      simp only [Bool.and_eq_true] at hs
      simp only [evalExpr]
      refine Sound.bind (evalExpr_sound c hc l st lt tl h htl) ?_
      rintro ⟨lv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
      refine Sound.bind (toBool_sound hs.1 hv1) fun bo _ => ?_
      split
      · exact (EP.here h1 (by simp [VT])).weaken he1 henv1 hopt1
      · refine Sound.bind (evalExpr_sound c hc r st1 lt1 tr h1 htr) ?_
        rintro ⟨rv, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
        refine Sound.bind (toBool_sound hs.2 hv2) fun bo' _ => ?_
        exact (EP.here h2 (by simp [VT])).weaken (he1.trans he2) (henv2.trans henv1) (hopt2.trans hopt1)
    · simp [ioe] at hb
  | .or l r, st, lt, t, h, htc => by
    simp only [tcExpr] at htc
    obtain ⟨tl, htl, htc⟩ := bind_ok htc
    obtain ⟨tr, htr, hb⟩ := bind_ok htc
    split at hb
    · rename_i hs
      cases hb
      simp only [Bool.and_eq_true] at hs
      simp only [evalExpr]
      refine Sound.bind (evalExpr_sound c hc l st lt tl h htl) ?_
      rintro ⟨lv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
      refine Sound.bind (toBool_sound hs.1 hv1) fun bo _ => ?_
      split
      · exact (EP.here h1 (by simp [VT])).weaken he1 henv1 hopt1
      · refine Sound.bind (evalExpr_sound c hc r st1 lt1 tr h1 htr) ?_
        rintro ⟨rv, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
        refine Sound.bind (toBool_sound hs.2 hv2) fun bo' _ => ?_
        exact (EP.here h2 (by simp [VT])).weaken (he1.trans he2) (henv2.trans henv1) (hopt2.trans hopt1)
    · simp [ioe] at hb
  | .when arms els, st, lt, t, h, htc => by
    have harms : ArmsOk c arms t ∧ tcExpr c.h c.S c.tys els = .ok t := by
      cases arms with
      | nil =>
        simp only [tcExpr] at htc
        exact ⟨fun p hp => (by cases hp), htc⟩
      | cons a rest =>
        obtain ⟨c0, t0⟩ := a
        simp only [tcExpr] at htc
        obtain ⟨tc, htc0, htc⟩ := bind_ok htc
        obtain ⟨tt, htt, htc⟩ := bind_ok htc
        obtain ⟨te, hte, htc⟩ := bind_ok htc
        obtain ⟨nested, hn, htc⟩ := bind_ok htc
        split at htc
        · simp [ioe] at htc
        · split at htc
          · simp [argEx] at htc
          · rename_i hb hne
            simp at hne htc
            subst hne; cases htc
            obtain ⟨hb1, hb2⟩ := tcWhenRev_ok hn
            subst hb1
            refine ⟨?_, hte⟩
            intro p hp
            simp only [List.mem_cons] at hp
            rcases hp with rfl | hp
            · exact ⟨⟨tc, htc0, by simpa using hb⟩, htt⟩
            · exact hb2 p hp
    simp only [evalExpr]
    refine Sound.bind (evalArms_sound c hc arms st lt t h harms.1) ?_
    rintro ⟨r, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    simp only []
    split
    · rename_i v
      exact (EP.here h1 (hv1 v rfl)).weaken he1 henv1 hopt1
    · exact (evalExpr_sound c hc els st1 lt1 t h1 harms.2).mono
        (fun r hr => EP.weaken hr he1 henv1 hopt1)
termination_by structural e => e

theorem evalList_sound (c : Ctx) (hc : CtxOk c) : ∀ (es : List Expr) (st : State) (lt : LT)
    (ts : List Ty), Inv c lt st → tcExprs c.h c.S c.tys es = .ok ts →
    Sound (LP c lt st ts) (evalList c.h es st)
  | [], st, lt, ts, h, htc => by
    simp only [tcExprs] at htc; cases htc
    exact ⟨lt, LtExt.refl lt, h, trivial, rfl, rfl⟩
  | e :: es, st, lt, ts, h, htc => by
    simp only [tcExprs] at htc
    obtain ⟨t, ht, htc⟩ := bind_ok htc
    obtain ⟨ts', hts, htc⟩ := bind_ok htc
    cases htc
    simp only [evalList]
    refine Sound.bind (evalExpr_sound c hc e st lt t h ht) ?_
    rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    refine Sound.bind (evalList_sound c hc es st1 lt1 ts' h1 hts) ?_
    rintro ⟨vs, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
    exact ⟨lt2, he1.trans he2, h2, ⟨hv1.mono he2, hv2⟩, henv2.trans henv1, hopt2.trans hopt1⟩
termination_by structural es => es

theorem evalArms_sound (c : Ctx) (hc : CtxOk c) : ∀ (arms : List (Expr × Expr)) (st : State)
    (lt : LT) (T : Ty), Inv c lt st → ArmsOk c arms T →
    Sound (AP c lt st T) (evalArms c.h arms st)
  | [], st, lt, T, h, _ => by
    simp only [evalArms]
    exact ⟨lt, LtExt.refl lt, h, fun v hv => (by cases hv), rfl, rfl⟩
  | (ce, te) :: rest, st, lt, T, h, ha => by
    obtain ⟨⟨tc, htc, hb⟩, htt⟩ := ha (ce, te) (by simp)
    simp only [evalArms]
    refine Sound.bind (evalExpr_sound c hc ce st lt tc h htc) ?_
    rintro ⟨cv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    refine Sound.bind (toBool_sound hb hv1) fun bo _ => ?_
    split
    · refine Sound.bind (evalExpr_sound c hc te st1 lt1 T h1 htt) ?_
      rintro ⟨v, st2⟩ ⟨lt2, he2, h2, hv2, henv2, hopt2⟩
      exact ⟨lt2, he1.trans he2, h2, fun w hw => (by cases hw; exact hv2), henv2.trans henv1,
        hopt2.trans hopt1⟩
    · exact (evalArms_sound c hc rest st1 lt1 T h1 (fun p hp => ha p (by simp [hp]))).mono
        (fun r ⟨lt2, he2, h2, hv2, henv2, hopt2⟩ =>
          ⟨lt2, he1.trans he2, h2, hv2, henv2.trans henv1, hopt2.trans hopt1⟩)
termination_by structural arms => arms

end

end Simpra
