import Simpra.Theorems.Soundness
/-!
Every error `typecheck` can return is a compile-time error (`Err.static`: `compile` or
`reject`).
-/
namespace Simpra

/-- `x` fails, if at all, with a compile-time error. -/
def SE {α} (x : Except Err α) : Prop := ∀ e, x = .error e → e.static

namespace SE

theorem ok {α} (a : α) : SE (Except.ok a : Except Err α) := fun _ h => by cases h

theorem pure' {α} (a : α) : SE (pure a : Except Err α) := fun _ h => by cases h

theorem compile {α} (m : String) : SE (Except.error (.compile m) : Except Err α) :=
  fun _ h => by cases h; trivial

theorem reject {α} (m : String) : SE (Except.error (.reject m) : Except Err α) :=
  fun _ h => by cases h; trivial

theorem bind {α β} {m : Except Err α} {f : α → Except Err β} (hm : SE m) (hf : ∀ a, SE (f a)) :
    SE (m >>= f) := by
  intro e he
  cases m with
  | error e' => cases he; exact hm _ rfl
  | ok a => exact hf a e he

theorem split {α} {p : Prop} [Decidable p] {x y : Except Err α} (h1 : SE x) (h2 : SE y) :
    SE (if p then x else y) := by
  split
  · exact h1
  · exact h2

end SE

macro "se_tac" : tactic => `(tactic| (
  intro e he
  repeat' (first | (split at he) | (simp only [ioe, argEx, notFound] at he))
  all_goals (try (cases he; trivial))
  all_goals (try (simp at he))
  all_goals (try (cases he; trivial))))

theorem SE.binTy (op : BinOp) (l r : Ty) : SE (binTy op l r) := by
  unfold Simpra.binTy; se_tac

theorem SE.unaryTy (op : UnOp) (t : Ty) : SE (unaryTy op t) := by
  unfold Simpra.unaryTy; se_tac

theorem SE.memberTy (S : Schema) (t : Ty) (p : String) : SE (memberTy S t p) := by
  unfold Simpra.memberTy; se_tac

theorem SE.indexTy (t ti : Ty) : SE (indexTy t ti) := by
  unfold Simpra.indexTy; se_tac

theorem SE.listLitTy (ts : List Ty) : SE (listLitTy ts) := by
  unfold Simpra.listLitTy; se_tac

theorem SE.cmpTy (l r : Ty) : SE (cmpTy l r) := by
  unfold Simpra.cmpTy; se_tac

theorem SE.assignTy (ts : TState) (tgt : Target) (tr : Ty) : SE (assignTy ts tgt tr) := by
  unfold Simpra.assignTy; se_tac

theorem SE.ioe {α} : SE (ioe : Except Err α) := SE.reject _
theorem SE.argEx {α} : SE (argEx : Except Err α) := SE.reject _
theorem SE.notFound {α} (w : String) : SE (notFound w : Except Err α) := SE.compile _

mutual

theorem SE.tcExpr (h : Host) (S : Schema) (vars : List (String × Ty)) :
    ∀ e : Expr, SE (Simpra.tcExpr h S vars e)
  | .bool _ => SE.ok _
  | .num _ => SE.ok _
  | .str _ => SE.ok _
  | .list es => by
    simp only [Simpra.tcExpr]; exact SE.bind (SE.tcExprs h S vars es) (fun _ => SE.listLitTy _)
  | .var x => by
    simp only [Simpra.tcExpr]
    split
    · exact SE.ok _
    · split
      · exact SE.ok _
      · exact SE.compile _
  | .call f args => by
    simp only [Simpra.tcExpr]
    refine SE.bind (SE.tcExprs h S vars args) (fun ts => ?_)
    split
    · exact SE.ok _
    · split
      · exact SE.ok _
      · exact SE.compile _
  | .member e p => by
    simp only [Simpra.tcExpr]; exact SE.bind (SE.tcExpr h S vars e) (fun _ => SE.memberTy _ _ _)
  | .index e i => by
    simp only [Simpra.tcExpr]
    exact SE.bind (SE.tcExpr h S vars e) fun _ =>
      SE.bind (SE.tcExpr h S vars i) fun _ => SE.indexTy _ _
  | .hasValue e => by
    simp only [Simpra.tcExpr]; exact SE.bind (SE.tcExpr h S vars e) (fun _ => SE.ok _)
  | .unary op e => by
    simp only [Simpra.tcExpr]; exact SE.bind (SE.tcExpr h S vars e) (fun _ => SE.unaryTy _ _)
  | .percent e => by
    simp only [Simpra.tcExpr]
    exact SE.bind (SE.tcExpr h S vars e) (fun _ => SE.split (SE.ok _) SE.ioe)
  | .binary op l r => by
    simp only [Simpra.tcExpr]
    exact SE.bind (SE.tcExpr h S vars l) fun _ =>
      SE.bind (SE.tcExpr h S vars r) fun _ => SE.binTy _ _ _
  | .chained e _ a _ _ b => by
    simp only [Simpra.tcExpr]
    exact SE.bind (SE.tcExpr h S vars a) fun _ =>
      SE.bind (SE.tcExpr h S vars e) fun _ =>
        SE.bind (SE.tcExpr h S vars b) fun _ => SE.split (SE.ok _) SE.ioe
  | .cmp _ l r => by
    simp only [Simpra.tcExpr]
    exact SE.bind (SE.tcExpr h S vars l) fun _ =>
      SE.bind (SE.tcExpr h S vars r) fun _ => SE.cmpTy _ _
  | .and l r => by
    simp only [Simpra.tcExpr]
    exact SE.bind (SE.tcExpr h S vars l) fun _ =>
      SE.bind (SE.tcExpr h S vars r) fun _ => SE.split (SE.ok _) SE.ioe
  | .or l r => by
    simp only [Simpra.tcExpr]
    exact SE.bind (SE.tcExpr h S vars l) fun _ =>
      SE.bind (SE.tcExpr h S vars r) fun _ => SE.split (SE.ok _) SE.ioe
  | .when arms els => by
    cases arms with
    | nil => simp only [Simpra.tcExpr]; exact SE.tcExpr h S vars els
    | cons a rest =>
      obtain ⟨c0, t0⟩ := a
      simp only [Simpra.tcExpr]
      exact SE.bind (SE.tcExpr h S vars c0) fun _ =>
        SE.bind (SE.tcExpr h S vars t0) fun _ =>
          SE.bind (SE.tcExpr h S vars els) fun _ =>
            SE.bind (SE.tcWhenRev h S vars rest _) fun _ =>
              SE.split SE.ioe (SE.split SE.argEx (SE.ok _))
termination_by structural e => e

theorem SE.tcExprs (h : Host) (S : Schema) (vars : List (String × Ty)) :
    ∀ es : List Expr, SE (Simpra.tcExprs h S vars es)
  | [] => SE.ok _
  | e :: es => by
    simp only [Simpra.tcExprs]
    exact SE.bind (SE.tcExpr h S vars e) fun _ =>
      SE.bind (SE.tcExprs h S vars es) fun _ => SE.ok _
termination_by structural es => es

theorem SE.tcWhenRev (h : Host) (S : Schema) (vars : List (String × Ty)) :
    ∀ (arms : List (Expr × Expr)) (base : Ty), SE (Simpra.tcWhenRev h S vars arms base)
  | [], base => SE.ok _
  | (c, t) :: rest, base => by
    unfold Simpra.tcWhenRev
    exact SE.bind (SE.tcWhenRev h S vars rest base) fun _ =>
      SE.bind (SE.tcExpr h S vars c) fun _ =>
        SE.bind (SE.tcExpr h S vars t) fun _ =>
          SE.split SE.ioe (SE.split SE.argEx (SE.ok _))
termination_by structural arms => arms

end

theorem SE.tcTarget (h : Host) (S : Schema) (vars : List (String × Ty)) (e : Expr) :
    SE (tcTarget h S vars e) := by
  cases e with
  | var x =>
    simp only [Simpra.tcTarget]
    split
    · exact SE.ok _
    · split
      · exact SE.ok _
      · exact SE.compile _
  | member e p =>
    simp only [Simpra.tcTarget]
    refine SE.bind (SE.tcExpr h S vars e) fun t => ?_
    split
    · split
      · exact SE.ok _
      · exact SE.argEx
    · exact SE.argEx
  | index e i =>
    simp only [Simpra.tcTarget]
    refine SE.bind (SE.tcExpr h S vars e) fun t => SE.bind (SE.tcExpr h S vars i) fun _ =>
      SE.bind (SE.indexTy _ _) fun _ => ?_
    split
    · exact SE.ok _
    · exact SE.ok _
  | _ =>
    simp only [Simpra.tcTarget]
    exact SE.bind (SE.tcExpr h S vars _) fun _ => SE.ok _

mutual

theorem SE.tcStmt (h : Host) (S : Schema) : ∀ (s : Stmt) (ts : TState), SE (Simpra.tcStmt h S s ts)
  | .letDecl x e, ts => by
    simp only [Simpra.tcStmt]
    refine SE.bind (SE.tcExpr h S ts.vars e) fun t => ?_
    intro err he
    by_cases hr : S.isRoot x = true
    · simp [hr, throw_eq] at he; subst he; trivial
    by_cases hl : (ts.vars.lookup x).isSome = true
    · simp [hr, hl, throw_eq] at he; subst he; trivial
    simp [hr, hl] at he
    cases he
  | .assign lhs e, ts => by
    simp only [Simpra.tcStmt]
    exact SE.bind (SE.tcTarget h S ts.vars lhs) fun _ =>
      SE.bind (SE.tcExpr h S ts.vars e) fun _ =>
        SE.bind (SE.assignTy _ _ _) fun _ => SE.ok _
  | .ret e, ts => by
    simp only [Simpra.tcStmt]
    exact SE.bind (SE.tcExpr h S ts.vars e) fun _ => SE.ok _
  | .compound lhs op e, ts => by
    simp only [Simpra.tcStmt]
    exact SE.bind (SE.tcExpr h S ts.vars lhs) fun _ =>
      SE.bind (SE.tcExpr h S ts.vars e) fun _ => SE.split (SE.ok _) (SE.notFound _)
  | .directive d on, ts => by
    cases d
    · simp only [Simpra.tcStmt]; exact SE.split (SE.compile _) (SE.ok _)
    · simp only [Simpra.tcStmt]; exact SE.ok _
  | .ifElse arms els, ts => by
    cases arms with
    | nil =>
      simp only [Simpra.tcStmt]
      exact SE.bind (SE.tcOpt h S els ts) fun _ => SE.ok _
    | cons a rest =>
      obtain ⟨c0, b0⟩ := a
      simp only [Simpra.tcStmt]
      exact SE.bind (SE.tcExpr h S ts.vars c0) fun _ =>
        SE.bind (SE.tcBlock h S b0 ts) fun _ =>
          SE.bind (SE.tcOpt h S els _) fun _ =>
            SE.bind (SE.tcIfRev h S rest _ _) fun _ =>
              SE.split SE.ioe (SE.split SE.argEx (SE.ok _))
termination_by structural s => s

theorem SE.tcBlock (h : Host) (S : Schema) : ∀ (ss : List Stmt) (ts : TState), SE (Simpra.tcBlock h S ss ts)
  | [], ts => SE.ok _
  | s :: ss, ts => by
    simp only [Simpra.tcBlock]
    refine SE.bind (SE.tcStmt h S s ts) fun p => ?_
    cases ss with
    | nil => exact SE.ok _
    | cons s' ss' => exact SE.tcBlock h S (s' :: ss') _
termination_by structural ss => ss

theorem SE.tcIfRev (h : Host) (S : Schema) : ∀ (arms : List (Expr × List Stmt)) (base : BTy) (ts : TState),
    SE (Simpra.tcIfRev h S arms base ts)
  | [], base, ts => SE.ok _
  | (c, b) :: rest, base, ts => by
    simp only [Simpra.tcIfRev]
    exact SE.bind (SE.tcIfRev h S rest base ts) fun _ =>
      SE.bind (SE.tcExpr h S _ c) fun _ =>
        SE.bind (SE.tcBlock h S b _) fun _ =>
          SE.split SE.ioe (SE.split SE.argEx (SE.ok _))
termination_by structural arms => arms

theorem SE.tcOpt (h : Host) (S : Schema) : ∀ (o : Option (List Stmt)) (ts : TState), SE (Simpra.tcOpt h S o ts)
  | none, ts => SE.ok _
  | some b, ts => by
    simp only [Simpra.tcOpt]
    exact SE.bind (SE.tcBlock h S b ts) fun _ => SE.ok _
termination_by structural o => o

end

/-- Every error `typecheck` returns is a compile-time error. -/
theorem typecheck_static (h : Host) (S : Schema) (o : Opts) (p : Program) :
    SE (typecheck h S o p) := by
  cases p with
  | block ss =>
    simp only [typecheck]
    split
    · -- a nested `$mutable on` (finding F6): a compile-time error
      intro e he; cases he; trivial
    · refine SE.bind (SE.ok _) fun _ => SE.bind (SE.tcBlock h S ss _) fun r => ?_
      -- the F10 post-check: an in-place write to a non-local list is a compile-time error
      simp only [bind, Except.bind, pure, Except.pure]
      split
      · intro e he; cases he; trivial
      · exact SE.ok _
  | expr e =>
    simp only [typecheck]
    exact SE.bind (SE.tcExpr h S [] e) fun _ => SE.ok _

end Simpra
