import Simpra.Theorems.StmtSound
/-!
Type soundness of statements and blocks (mutual induction over `execStmt`/`execBlock`/
`execArms`/`execOpt`), and of whole programs under `run`.
-/
namespace Simpra

/-- The evaluator's mutability flags agree with the compile-time state. -/
def Agree (ts : TState) (st : State) : Prop :=
  st.opts.isMutable = ts.isMutable ∧ st.opts.canEnableMutable = ts.canEnable

/-- Postcondition of executing a statement or block checked from `ts` to `ts'`: the invariant
holds, `canEnable` is unchanged, and if control falls through, the mutability flag is the
compile-time flag after the statement. -/
def XP (c : Ctx) (lt : LT) (ts' : TState) (ce : Bool) (r : Option Value × State) : Prop :=
  ∃ lt', LtExt lt lt' ∧ Inv c lt' r.2 ∧ r.2.opts.canEnableMutable = ce ∧
    (r.1 = none → r.2.opts.isMutable = ts'.isMutable)

/-- Postcondition of `execArms`. -/
def AXP (c : Ctx) (lt : LT) (ce : Bool) (r : Option (Option Value) × State) : Prop :=
  ∃ lt', LtExt lt lt' ∧ Inv c lt' r.2 ∧ r.2.opts.canEnableMutable = ce

theorem XP.weaken {c lt lt0 ts' ce r} (h : XP c lt ts' ce r) (he : LtExt lt0 lt) : XP c lt0 ts' ce r := by
  obtain ⟨lt', h1, h2, h3, h4⟩ := h
  exact ⟨lt', he.trans h1, h2, h3, h4⟩

mutual

theorem execStmt_sound (c : Ctx) (hc : CtxOk c) : ∀ (s : Stmt) (st : State) (lt : LT) (ts : TState)
    (b : BTy) (ts' : TState), Inv c lt st → Agree ts st → tcStmt c.h c.S s ts = .ok (b, ts') →
    VSub ts'.vars c.tys → Sound (XP c lt ts' ts.canEnable) (execStmt c.h s st)
  | .letDecl x e, st, lt, ts, b, ts', h, ha, htc, hs => by
    have hf := tcStmt_facts c.h c.S _ ts b ts' htc
    simp only [tcStmt] at htc
    obtain ⟨t, ht, htc⟩ := bind_ok htc
    by_cases hr : c.S.isRoot x = true
    · simp [hr, throw_eq] at htc
    by_cases hl : (ts.vars.lookup x).isSome = true
    · simp [hr, hl, throw_eq] at htc
    simp [hr, hl] at htc
    obtain ⟨rfl, rfl⟩ := htc
    have hx : c.tys.lookup x = some t := hs x t (by simp [List.lookup])
    have hs0 : VSub ts.vars c.tys := hf.1.trans hs
    simp only [execStmt]
    refine Sound.bind (evalExpr_sound c hc e st lt t h (tcExpr_mono c.h c.S hs0 e t ht)) ?_
    rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    dsimp only at h1 hv1 hopt1 ⊢
    exact ⟨lt1, he1, h1.bind hx hv1, by simp [hopt1, ha.2],
      fun _ => by simp [hopt1, ha.1]⟩
  | .assign lhs e, st, lt, ts, b, ts', h, ha, htc, hs => by
    have hf := tcStmt_facts c.h c.S _ ts b ts' htc
    simp only [tcStmt] at htc
    obtain ⟨tgt, htg, htc⟩ := bind_ok htc
    obtain ⟨tr, htr, htc⟩ := bind_ok htc
    obtain ⟨bt, has, htc⟩ := bind_ok htc
    cases htc
    simp only [execStmt]
    refine Sound.bind (execAssign_sound hc h ha.1 hs htg htr has) ?_
    rintro st1 ⟨lt1, he1, h1, hopt1⟩
    exact ⟨lt1, he1, h1, by simp [hopt1, ha.2], fun _ => by simp [hopt1, ha.1]⟩
  | .ret e, st, lt, ts, b, ts', h, ha, htc, hs => by
    simp only [tcStmt] at htc
    obtain ⟨t, ht, htc⟩ := bind_ok htc
    cases htc
    simp only [execStmt]
    refine Sound.bind (evalExpr_sound c hc e st lt t h (tcExpr_mono c.h c.S hs e t ht)) ?_
    rintro ⟨v, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
    dsimp only at h1 hopt1 ⊢
    exact ⟨lt1, he1, h1, by simp [hopt1, ha.2], fun hn => by cases hn⟩
  | .compound lhs op e, st, lt, ts, b, ts', h, ha, htc, hs => by
    simp only [tcStmt] at htc
    obtain ⟨tl, htl, htc⟩ := bind_ok htc
    obtain ⟨tr, htr, htc⟩ := bind_ok htc
    split at htc
    · rename_i hsig
      cases htc
      simp only [execStmt]
      refine Sound.bind (execCompound_sound hc h hs htl htr hsig) ?_
      rintro st1 ⟨lt1, he1, h1, hopt1⟩
      exact ⟨lt1, he1, h1, by simp [hopt1, ha.2], fun _ => by simp [hopt1, ha.1]⟩
    · simp [notFound] at htc
  | .directive d on, st, lt, ts, b, ts', h, ha, htc, hs => by
    cases d
    · simp only [tcStmt] at htc
      split at htc
      · cases htc
      · rename_i hne
        cases htc
        simp only [execStmt]
        rw [if_neg (by rw [ha.2]; exact hne)]
        exact ⟨lt, LtExt.refl lt, h.setMutable _, by simp [State.setMutable, ha.2],
          fun _ => by simp [State.setMutable]⟩
    · simp only [tcStmt] at htc
      cases htc
      simp only [execStmt]
      exact ⟨lt, LtExt.refl lt, h.withOpts _, by simp [ha.2], fun _ => by simp [ha.1]⟩
  | .ifElse arms els, st, lt, ts, b, ts', h, ha, htc, hs => by
    have hf := tcStmt_facts c.h c.S _ ts b ts' htc
    cases arms with
    | nil =>
      simp only [tcStmt] at htc
      obtain ⟨⟨r, ts1⟩, h1, htc⟩ := bind_ok htc
      cases htc
      simp only [execStmt]
      refine Sound.bind (execOpt_sound c hc els st lt ts r ts1 h ha h1 hs) ?_
      rintro ⟨r, st1⟩ ⟨lt1, he1, h1', hce1, hm1⟩
      dsimp only at h1' hce1 hm1
      refine ⟨lt1, he1, ?_, ?_, ?_⟩
      · dsimp only; split
        · exact h1'
        · exact h1'.setMutable _
      · dsimp only; split
        · exact hce1
        · simp [State.setMutable, hce1]
      · intro hn
        dsimp only at hn ⊢
        rw [hn]
        simp only [Option.isSome_none, Bool.false_eq_true, if_false, State.setMutable]
        rw [hf.2.2, ha.1, ha.2]
    | cons a rest =>
      obtain ⟨c0, b0⟩ := a
      simp only [tcStmt] at htc
      obtain ⟨tc0, htc0, htc⟩ := bind_ok htc
      obtain ⟨⟨tb, ts1⟩, hb0, htc⟩ := bind_ok htc
      obtain ⟨⟨tf, ts2⟩, hel, htc⟩ := bind_ok htc
      obtain ⟨⟨nested, ts3⟩, har, htc⟩ := bind_ok htc
      split at htc
      · simp [ioe] at htc
      split at htc
      · simp [argEx] at htc
      rename_i hbool _
      cases htc
      dsimp only at hel har
      have f1 := tcBlock_facts c.h c.S b0 ts tb ts1 hb0
      have f2 := tcOpt_facts c.h c.S els ts1 tf ts2 hel
      have f3 := tcIfRev_facts c.h c.S rest (tf.getD tb) ts2 nested ts3 har
      have hs2 : VSub ts2.vars c.tys := f3.1.trans hs
      have hs1 : VSub ts1.vars c.tys := f2.1.trans hs2
      have hs0 : VSub ts.vars c.tys := f1.1.trans hs1
      simp only [Bool.not_eq_true', Bool.not_eq_false] at hbool
      simp only [execStmt]
      refine Sound.bind (evalExpr_sound c hc c0 st lt tc0 h (tcExpr_mono c.h c.S hs0 c0 tc0 htc0)) ?_
      rintro ⟨cv, st1⟩ ⟨lt1, he1, h1, hv1, henv1, hopt1⟩
      dsimp only at h1 hv1 hopt1 ⊢
      have ha1 : Agree ts st1 := by unfold Agree; rw [hopt1]; exact ha
      -- the continuation after the branch: restore the compile-time flag on fall-through
      have hk : ∀ y : Option Value × State,
          (∃ lt', LtExt lt1 lt' ∧ Inv c lt' y.2 ∧ y.2.opts.canEnableMutable = ts.canEnable) →
          Sound (XP c lt ts3 ts.canEnable) (pure (y.1, if y.1.isSome = true then y.2 else
            y.2.setMutable (Stmt.mutAfter st.opts.canEnableMutable
              (Stmt.ifElse ((c0, b0) :: rest) els) st.opts.isMutable)) : Except Err _) := by
        rintro ⟨r, st2⟩ ⟨lt2, he2, h2, hce2⟩
        dsimp only at h2 hce2
        refine ⟨lt2, he1.trans he2, ?_, ?_, ?_⟩
        · dsimp only; split
          · exact h2
          · exact h2.setMutable _
        · dsimp only; split
          · exact hce2
          · simp [State.setMutable, hce2]
        · intro hn
          dsimp only at hn ⊢
          rw [hn]
          simp only [Option.isSome_none, Bool.false_eq_true, if_false, State.setMutable]
          rw [hf.2.2, ha.1, ha.2]
      refine Sound.bind (toBool_sound hbool hv1) fun bo _ => ?_
      split
      · exact Sound.bind ((execBlock_sound c hc b0 st1 lt1 ts tb ts1 h1 ha1 hb0 hs1).mono
            (fun r ⟨lt2, he2, h2, hce2, _⟩ => ⟨lt2, he2, h2, hce2⟩)) hk
      · have hmB : ts2.isMutable = Stmt.mutAfterOpt st.opts.canEnableMutable els
            (Stmt.mutAfterBlock st.opts.canEnableMutable b0 st.opts.isMutable) := by
          rw [f2.2.2, f1.2.1, f1.2.2, ha.1, ha.2]
        refine Sound.bind (execArms_sound c hc rest _ st1 lt1 ts2 (tf.getD tb) nested ts3 h1 har
          hmB (by rw [ha1.2, f2.2.1, f1.2.1]) hs) ?_
        rintro ⟨hit, st2⟩ ⟨lt2, he2, h2, hce2⟩
        dsimp only at h2 hce2 ⊢
        split
        · exact hk _ ⟨lt2, he2, h2, by rw [hce2, ha1.2]⟩
        · have ha2 : Agree ts1 (st2.setMutable (Stmt.mutAfterBlock st.opts.canEnableMutable b0
              st.opts.isMutable)) := by
            refine ⟨?_, ?_⟩
            · simp [State.setMutable, f1.2.2, ha.1, ha.2]
            · simp [State.setMutable, hce2, ha1.2, f1.2.1]
          exact Sound.bind ((execOpt_sound c hc els _ lt2 ts1 tf ts2 (h2.setMutable _) ha2 hel hs2).mono
            (fun r ⟨lt3, he3, h3, hce3, _⟩ => ⟨lt3, he2.trans he3, h3, by rw [hce3, f1.2.1]⟩)) hk
termination_by structural s => s

theorem execBlock_sound (c : Ctx) (hc : CtxOk c) : ∀ (ss : List Stmt) (st : State) (lt : LT)
    (ts : TState) (b : BTy) (ts' : TState), Inv c lt st → Agree ts st →
    tcBlock c.h c.S ss ts = .ok (b, ts') → VSub ts'.vars c.tys →
    Sound (XP c lt ts' ts.canEnable) (execBlock c.h ss st)
  | [], st, lt, ts, b, ts', h, ha, htc, hs => by
    simp only [tcBlock] at htc
    cases htc
    exact ⟨lt, LtExt.refl lt, h, ha.2, fun _ => ha.1⟩
  | s :: ss, st, lt, ts, b, ts', h, ha, htc, hs => by
    simp only [tcBlock] at htc
    obtain ⟨⟨t1, ts1⟩, h1, htc⟩ := bind_ok htc
    have f1 := tcStmt_facts c.h c.S s ts t1 ts1 h1
    dsimp only at htc
    simp only [execBlock]
    cases ss with
    | nil =>
      cases htc
      refine Sound.bind (execStmt_sound c hc s st lt ts _ _ h ha h1 hs) ?_
      rintro ⟨r, st1⟩ ⟨lt1, he1, h1', hce1, hm1⟩
      dsimp only at h1' hce1 hm1 ⊢
      split
      · exact ⟨lt1, he1, h1', hce1, fun hn => by cases hn⟩
      · simp only [execBlock]
        exact ⟨lt1, he1, h1', hce1, fun _ => hm1 rfl⟩
    | cons s' ss' =>
      have f2 := tcBlock_facts c.h c.S (s' :: ss') ts1 b ts' htc
      refine Sound.bind (execStmt_sound c hc s st lt ts t1 ts1 h ha h1 (f2.1.trans hs)) ?_
      rintro ⟨r, st1⟩ ⟨lt1, he1, h1', hce1, hm1⟩
      dsimp only at h1' hce1 hm1 ⊢
      split
      · exact ⟨lt1, he1, h1', hce1, fun hn => by cases hn⟩
      · have ha1 : Agree ts1 st1 := ⟨hm1 rfl, by rw [hce1, f1.2.1]⟩
        refine (execBlock_sound c hc (s' :: ss') st1 lt1 ts1 b ts' h1' ha1 htc hs).mono ?_
        rintro r ⟨lt2, he2, h2, hce2, hm2⟩
        exact ⟨lt2, he1.trans he2, h2, by rw [hce2, f1.2.1], hm2⟩
termination_by structural ss => ss

theorem execArms_sound (c : Ctx) (hc : CtxOk c) : ∀ (arms : List (Expr × List Stmt)) (mBase : Bool)
    (st : State) (lt : LT) (ts : TState) (base nb : BTy) (ts' : TState), Inv c lt st →
    tcIfRev c.h c.S arms base ts = .ok (nb, ts') → ts.isMutable = mBase →
    st.opts.canEnableMutable = ts.canEnable → VSub ts'.vars c.tys →
    Sound (AXP c lt st.opts.canEnableMutable) (execArms c.h arms mBase st)
  | [], mBase, st, lt, ts, base, nb, ts', h, htc, hm, hce, hs => by
    simp only [execArms]
    exact ⟨lt, LtExt.refl lt, h, rfl⟩
  | (ce, bl) :: rest, mBase, st, lt, ts, base, nb, ts', h, htc, hm, hce, hs => by
    simp only [tcIfRev] at htc
    obtain ⟨⟨nested, ts1⟩, h1, htc⟩ := bind_ok htc
    obtain ⟨tcd, htcd, htc⟩ := bind_ok htc
    obtain ⟨⟨tb, ts2⟩, h2, htc⟩ := bind_ok htc
    split at htc
    · simp [ioe] at htc
    split at htc
    · simp [argEx] at htc
    rename_i hbool _
    cases htc
    dsimp only at htcd h2
    have f1 := tcIfRev_facts c.h c.S rest base ts nested ts1 h1
    have f2 := tcBlock_facts c.h c.S bl ts1 tb ts2 h2
    have hs1 : VSub ts1.vars c.tys := f2.1.trans hs
    simp only [Bool.not_eq_true', Bool.not_eq_false] at hbool
    simp only [execArms]
    refine Sound.bind (evalExpr_sound c hc ce st lt tcd h (tcExpr_mono c.h c.S hs1 ce tcd htcd)) ?_
    rintro ⟨cv, st1⟩ ⟨lt1, he1, h1', hv1, henv1, hopt1⟩
    dsimp only at h1' hv1 hopt1 ⊢
    refine Sound.bind (toBool_sound hbool hv1) fun bo _ => ?_
    split
    · have ha : Agree ts1 (st1.setMutable (Stmt.mutAfterArmsRev st1.opts.canEnableMutable rest mBase)) := by
        refine ⟨?_, ?_⟩
        · simp [State.setMutable, f1.2.2, hopt1, hce, hm]
        · simp [State.setMutable, hopt1, hce, f1.2.1]
      refine Sound.bind (execBlock_sound c hc bl _ lt1 ts1 tb ts2 (h1'.setMutable _) ha h2 hs) ?_
      rintro ⟨r, st2⟩ ⟨lt2, he2, h2', hce2, _⟩
      exact ⟨lt2, he1.trans he2, h2', by rw [hce2, f1.2.1, hce]⟩
    · refine (execArms_sound c hc rest mBase st1 lt1 ts base nested ts1 h1' h1 hm
        (by rw [hopt1, hce]) (f2.1.trans hs)).mono ?_
      rintro r ⟨lt2, he2, h2', hce2⟩
      exact ⟨lt2, he1.trans he2, h2', by rw [hce2, hopt1]⟩
termination_by structural arms => arms

theorem execOpt_sound (c : Ctx) (hc : CtxOk c) : ∀ (o : Option (List Stmt)) (st : State) (lt : LT)
    (ts : TState) (r : Option BTy) (ts' : TState), Inv c lt st → Agree ts st →
    tcOpt c.h c.S o ts = .ok (r, ts') → VSub ts'.vars c.tys →
    Sound (XP c lt ts' ts.canEnable) (execOpt c.h o st)
  | none, st, lt, ts, r, ts', h, ha, htc, hs => by
    simp only [tcOpt] at htc
    cases htc
    exact ⟨lt, LtExt.refl lt, h, ha.2, fun _ => ha.1⟩
  | some bl, st, lt, ts, r, ts', h, ha, htc, hs => by
    simp only [tcOpt] at htc
    obtain ⟨⟨tb, ts1⟩, h1, htc⟩ := bind_ok htc
    cases htc
    simp only [execOpt]
    exact execBlock_sound c hc bl st lt ts tb ts1 h ha h1 hs
termination_by structural o => o

end

end Simpra
