import Simpra.Theorems.ExprSound
/-!
Facts about `typecheck`:
* `tcExpr` is monotone in the variable typing (a larger typing gives the same result), so the
  evaluator's `staticTy` under the final typing agrees with the type seen during `typecheck`;
* statement checking only adds variables, keeps `canEnable`, and leaves `isMutable` equal to
  `Stmt.mutAfter`, the flag the evaluator uses.
-/
namespace Simpra

/-- `vars'` extends `vars`: every lookup that succeeds in `vars` gives the same type in `vars'`. -/
def VSub (vars vars' : List (String × Ty)) : Prop :=
  ∀ x t, vars.lookup x = some t → vars'.lookup x = some t

theorem VSub.refl (v : List (String × Ty)) : VSub v v := fun _ _ h => h

theorem VSub.trans {a b c : List (String × Ty)} (h1 : VSub a b) (h2 : VSub b c) : VSub a c :=
  fun x t h => h2 x t (h1 x t h)

theorem VSub.cons {vars : List (String × Ty)} {x : String} {t : Ty} (hx : vars.lookup x = none) :
    VSub vars ((x, t) :: vars) := by
  intro y u hy
  simp only [List.lookup]
  split
  · rename_i heq
    simp at heq; subst heq
    rw [hx] at hy; cases hy
  · exact hy

mutual

theorem tcExpr_mono (h : Host) (S : Schema) {vars vars' : List (String × Ty)} (hs : VSub vars vars') :
    ∀ (e : Expr) (t : Ty), tcExpr h S vars e = .ok t → tcExpr h S vars' e = .ok t
  | .bool _, t, he => he
  | .num _, t, he => he
  | .str _, t, he => he
  | .list es, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨ts, h1, he⟩ := bind_ok he
    rw [tcExprs_mono h S hs es ts h1]; exact he
  | .var x, t, he => by
    simp only [tcExpr] at he ⊢
    split at he
    · exact he
    · split at he
      · rename_i u hu
        cases he
        rw [hs x _ hu]
      · cases he
  | .call f args, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨ts, h1, he⟩ := bind_ok he
    rw [tcExprs_mono h S hs args ts h1]; exact he
  | .member e p, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs e t1 h1]; exact he
  | .index e i, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    obtain ⟨t2, h2, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs e t1 h1, tcExpr_mono h S hs i t2 h2]; exact he
  | .hasValue e, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs e t1 h1]; exact he
  | .unary op e, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs e t1 h1]; exact he
  | .percent e, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs e t1 h1]; exact he
  | .binary op l r, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    obtain ⟨t2, h2, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs l t1 h1, tcExpr_mono h S hs r t2 h2]; exact he
  | .chained e lo a cj ro b, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    obtain ⟨t2, h2, he⟩ := bind_ok he
    obtain ⟨t3, h3, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs a t1 h1, tcExpr_mono h S hs e t2 h2, tcExpr_mono h S hs b t3 h3]
    exact he
  | .cmp op l r, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    obtain ⟨t2, h2, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs l t1 h1, tcExpr_mono h S hs r t2 h2]; exact he
  | .and l r, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    obtain ⟨t2, h2, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs l t1 h1, tcExpr_mono h S hs r t2 h2]; exact he
  | .or l r, t, he => by
    simp only [tcExpr] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    obtain ⟨t2, h2, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs l t1 h1, tcExpr_mono h S hs r t2 h2]; exact he
  | .when arms els, t, he => by
    cases arms with
    | nil =>
      simp only [tcExpr] at he ⊢
      exact tcExpr_mono h S hs els t he
    | cons a rest =>
      obtain ⟨c0, t0⟩ := a
      simp only [tcExpr] at he ⊢
      obtain ⟨t1, h1, he⟩ := bind_ok he
      obtain ⟨t2, h2, he⟩ := bind_ok he
      obtain ⟨t3, h3, he⟩ := bind_ok he
      obtain ⟨t4, h4, he⟩ := bind_ok he
      rw [tcExpr_mono h S hs c0 t1 h1, tcExpr_mono h S hs t0 t2 h2, tcExpr_mono h S hs els t3 h3]
      simp only [Except.ok_bind']
      rw [tcWhenRev_mono h S hs rest t3 t4 h4]
      exact he
termination_by structural e => e

theorem tcExprs_mono (h : Host) (S : Schema) {vars vars' : List (String × Ty)} (hs : VSub vars vars') :
    ∀ (es : List Expr) (ts : List Ty), tcExprs h S vars es = .ok ts → tcExprs h S vars' es = .ok ts
  | [], ts, he => he
  | e :: es, ts, he => by
    simp only [tcExprs] at he ⊢
    obtain ⟨t1, h1, he⟩ := bind_ok he
    obtain ⟨t2, h2, he⟩ := bind_ok he
    rw [tcExpr_mono h S hs e t1 h1, tcExprs_mono h S hs es t2 h2]; exact he
termination_by structural es => es

theorem tcWhenRev_mono (h : Host) (S : Schema) {vars vars' : List (String × Ty)} (hs : VSub vars vars') :
    ∀ (arms : List (Expr × Expr)) (base t : Ty), tcWhenRev h S vars arms base = .ok t →
      tcWhenRev h S vars' arms base = .ok t
  | [], base, t, he => he
  | (ce, te) :: rest, base, t, he => by
    unfold tcWhenRev at he ⊢
    cases hn : tcWhenRev h S vars rest base with
    | error e => simp [hn] at he
    | ok nested =>
      cases hc' : tcExpr h S vars ce with
      | error e => simp [hn, hc'] at he
      | ok tc =>
        cases ht' : tcExpr h S vars te with
        | error e => simp [hn, hc', ht'] at he
        | ok tt =>
          simp only [hn, hc', ht', Except.ok_bind'] at he
          rw [tcWhenRev_mono h S hs rest base nested hn, tcExpr_mono h S hs ce tc hc',
            tcExpr_mono h S hs te tt ht']
          simpa only [Except.ok_bind'] using he
termination_by structural arms => arms

end


/-- What a successful statement check does to the compile-time state. -/
def TFacts (ts ts' : TState) (m : Bool) : Prop :=
  VSub ts.vars ts'.vars ∧ ts'.canEnable = ts.canEnable ∧ ts'.isMutable = m

theorem TFacts.trans {a b c : TState} {m1 m2 : Bool} (h1 : TFacts a b m1) (h2 : TFacts b c m2) :
    TFacts a c m2 :=
  ⟨h1.1.trans h2.1, h2.2.1.trans h1.2.1, h2.2.2⟩

mutual

theorem tcStmt_facts (h : Host) (S : Schema) : ∀ (s : Stmt) (ts : TState) (b : BTy) (ts' : TState),
    tcStmt h S s ts = .ok (b, ts') → TFacts ts ts' (Stmt.mutAfter ts.canEnable s ts.isMutable)
  | .letDecl x e, ts, b, ts', he => by
    simp only [tcStmt] at he
    obtain ⟨t, _, he⟩ := bind_ok he
    by_cases hr : S.isRoot x = true
    · simp [hr, throw_eq] at he
    by_cases hl : (ts.vars.lookup x).isSome = true
    · simp [hr, hl, throw_eq] at he
    simp [hr, hl] at he
    obtain ⟨rfl, rfl⟩ := he
    have hl' : ts.vars.lookup x = none := by
      cases h' : ts.vars.lookup x <;> simp_all
    refine ⟨VSub.cons hl', rfl, ?_⟩
    simp [Stmt.mutAfter]
  | .assign lhs e, ts, b, ts', he => by
    simp only [tcStmt] at he
    obtain ⟨_, _, he⟩ := bind_ok he
    obtain ⟨_, _, he⟩ := bind_ok he
    obtain ⟨_, _, he⟩ := bind_ok he
    cases he
    exact ⟨VSub.refl _, rfl, by simp [Stmt.mutAfter]⟩
  | .ret e, ts, b, ts', he => by
    simp only [tcStmt] at he
    obtain ⟨_, _, he⟩ := bind_ok he
    cases he
    exact ⟨VSub.refl _, rfl, by simp [Stmt.mutAfter]⟩
  | .compound lhs op e, ts, b, ts', he => by
    simp only [tcStmt] at he
    obtain ⟨_, _, he⟩ := bind_ok he
    obtain ⟨_, _, he⟩ := bind_ok he
    split at he
    · cases he; exact ⟨VSub.refl _, rfl, by simp [Stmt.mutAfter]⟩
    · simp [notFound] at he
  | .directive d on, ts, b, ts', he => by
    cases d
    · simp only [tcStmt] at he
      split at he
      · cases he
      · cases he
        rename_i hne
        refine ⟨VSub.refl _, rfl, ?_⟩
        simp only [Stmt.mutAfter, directiveMut]
        cases on <;> simp_all
    · simp only [tcStmt] at he
      cases he
      exact ⟨VSub.refl _, rfl, by simp [Stmt.mutAfter, directiveMut]⟩
  | .ifElse arms els, ts, b, ts', he => by
    cases arms with
    | nil =>
      simp only [tcStmt] at he
      obtain ⟨⟨r, ts1⟩, h1, he⟩ := bind_ok he
      cases he
      have := tcOpt_facts h S els ts r ts1 h1
      simpa [Stmt.mutAfter] using this
    | cons a rest =>
      obtain ⟨c0, b0⟩ := a
      simp only [tcStmt] at he
      obtain ⟨_, _, he⟩ := bind_ok he
      obtain ⟨⟨tb, ts1⟩, h1, he⟩ := bind_ok he
      obtain ⟨⟨tf, ts2⟩, h2, he⟩ := bind_ok he
      obtain ⟨⟨nested, ts3⟩, h3, he⟩ := bind_ok he
      split at he
      · simp [ioe] at he
      · split at he
        · simp [argEx] at he
        · cases he
          dsimp only at h2 h3 ⊢
          have f1 := tcBlock_facts h S b0 ts tb ts1 h1
          have f2 := tcOpt_facts h S els ts1 tf ts2 h2
          have f3 := tcIfRev_facts h S rest (tf.getD tb) ts2 nested ts3 h3
          have := (f1.trans f2).trans f3
          refine ⟨this.1, this.2.1, ?_⟩
          rw [this.2.2, f2.2.1, f1.2.1, f2.2.2, f1.2.2]
          simp [Stmt.mutAfter, f1.2.1]
termination_by structural s => s

theorem tcBlock_facts (h : Host) (S : Schema) : ∀ (ss : List Stmt) (ts : TState) (b : BTy) (ts' : TState),
    tcBlock h S ss ts = .ok (b, ts') → TFacts ts ts' (Stmt.mutAfterBlock ts.canEnable ss ts.isMutable)
  | [], ts, b, ts', he => by
    simp only [tcBlock] at he
    cases he
    exact ⟨VSub.refl _, rfl, by simp [Stmt.mutAfterBlock]⟩
  | s :: ss, ts, b, ts', he => by
    simp only [tcBlock] at he
    obtain ⟨⟨t1, ts1⟩, h1, he⟩ := bind_ok he
    have f1 := tcStmt_facts h S s ts t1 ts1 h1
    cases ss with
    | nil =>
      cases he
      refine ⟨f1.1, f1.2.1, ?_⟩
      simp [Stmt.mutAfterBlock, f1.2.2]
    | cons s' ss' =>
      have f2 := tcBlock_facts h S (s' :: ss') ts1 b ts' he
      have := f1.trans f2
      refine ⟨this.1, this.2.1, ?_⟩
      rw [this.2.2, f1.2.1, f1.2.2]
      simp [Stmt.mutAfterBlock]
termination_by structural ss => ss

theorem tcIfRev_facts (h : Host) (S : Schema) : ∀ (arms : List (Expr × List Stmt)) (base : BTy)
    (ts : TState) (b : BTy) (ts' : TState), tcIfRev h S arms base ts = .ok (b, ts') →
    TFacts ts ts' (Stmt.mutAfterArmsRev ts.canEnable arms ts.isMutable)
  | [], base, ts, b, ts', he => by
    simp only [tcIfRev] at he
    cases he
    exact ⟨VSub.refl _, rfl, by simp [Stmt.mutAfterArmsRev]⟩
  | (ce, bl) :: rest, base, ts, b, ts', he => by
    simp only [tcIfRev] at he
    obtain ⟨⟨nested, ts1⟩, h1, he⟩ := bind_ok he
    obtain ⟨_, _, he⟩ := bind_ok he
    obtain ⟨⟨tb, ts2⟩, h2, he⟩ := bind_ok he
    split at he
    · simp [ioe] at he
    · split at he
      · simp [argEx] at he
      · cases he
        have f1 := tcIfRev_facts h S rest base ts nested ts1 h1
        have f2 := tcBlock_facts h S bl ts1 tb ts2 h2
        have := f1.trans f2
        refine ⟨this.1, this.2.1, ?_⟩
        rw [this.2.2, f1.2.1, f1.2.2]
        simp [Stmt.mutAfterArmsRev]
termination_by structural arms => arms

theorem tcOpt_facts (h : Host) (S : Schema) : ∀ (o : Option (List Stmt)) (ts : TState)
    (r : Option BTy) (ts' : TState), tcOpt h S o ts = .ok (r, ts') →
    TFacts ts ts' (Stmt.mutAfterOpt ts.canEnable o ts.isMutable)
  | none, ts, r, ts', he => by
    simp only [tcOpt] at he
    cases he
    exact ⟨VSub.refl _, rfl, by simp [Stmt.mutAfterOpt]⟩
  | some bl, ts, r, ts', he => by
    simp only [tcOpt] at he
    obtain ⟨⟨tb, ts1⟩, h1, he⟩ := bind_ok he
    cases he
    have := tcBlock_facts h S bl ts tb ts1 h1
    simpa [Stmt.mutAfterOpt] using this
termination_by structural o => o

end

end Simpra
