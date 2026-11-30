import Simpra.Cost
import Simpra.Theorems.Core
/-!
# Resource bounds (G5, G7) and the linear-size fragment of G6

These are bounds **of the model**. The C# parser and visitor are recursive too, and a very
deeply nested source can overflow their stack before anything is evaluated; that is not
covered here and is tested on the C# side.

**A step is one evaluator frame, not a unit of time.** G5 bounds the number of frames. It does
not bound running time or memory:
* a host function or a regex match is one step, and its own running time is unbounded (H1/H2);
* a built-in operator is one step whose work is proportional to the size of its operands and
  result: `'x' * k` builds a string of up to `maxValueSize` characters in one step
  (`G6_repeat_bounded`), `a + a` copies its operands, and list `+`, `-`, `*`, `in`,
  `any in`/`all in` and `+=` are linear (or worse) in the lists involved.

Every string or list a script builds has at most `maxValueSize` characters or elements
(`G6_concat_bounded`, `G6_repeat_bounded`; findings F2, F3, fixed), so a run of `n` steps builds at
most about `n * maxValueSize` of data. Before the fix, `a = a + a` repeated `n` times built a
string of length `2^(n+1)` in `O(n)` steps (now `G6_doubling_capped`).
-/
namespace Simpra

theorem thenN_le {α} {m : Except Err (α × State)} {k : α → State → Nat} {B : Nat}
    (hk : ∀ a s, k a s ≤ B) : thenN m k ≤ B := by
  unfold thenN
  split
  · exact hk _ _
  · exact Nat.zero_le _

/-! ## G5: steps -/

section
variable (h : Host)

mutual
theorem stepsE_le : ∀ (e : Expr) (st : State), measE h (· + ·) e st ≤ e.cost
  | .bool _, _ | .num _, _ | .str _, _ | .var _, _ => by simp [measE, Expr.cost]
  | .list es, st => by
    have := stepsL_le es st
    simp only [measE, Expr.cost]; omega
  | .call _ args, st => by
    have := stepsL_le args st
    simp only [measE, Expr.cost]; omega
  | .member e _, st => by
    have := stepsE_le e st
    simp only [measE, Expr.cost]; omega
  | .index e i, st => by
    have h1 := stepsE_le e st
    have h2 : thenN (evalExpr h e st) (fun _ st1 => measE h (· + ·) i st1) ≤ i.cost :=
      thenN_le fun _ s => stepsE_le i s
    simp only [measE, Expr.cost]; omega
  | .hasValue e, st | .unary _ e, st | .percent e, st => by
    have := stepsE_le e st
    simp only [measE, Expr.cost]; omega
  | .binary _ l r, st | .cmp _ l r, st => by
    have h1 := stepsE_le l st
    have h2 : thenN (evalExpr h l st) (fun _ st1 => measE h (· + ·) r st1) ≤ r.cost :=
      thenN_le fun _ s => stepsE_le r s
    simp only [measE, Expr.cost]; omega
  | .chained e lo a _ ro b, st => by
    simp only [measE, Expr.cost]
    refine Nat.le_trans (Nat.add_le_add_left (Nat.add_le_add (stepsE_le e st)
      (thenN_le (B := a.cost + b.cost) fun m s1 => ?_)) 1) (by omega)
    refine Nat.add_le_add (stepsE_le a s1) (thenN_le fun av s2 => ?_)
    split
    · -- the first comparison decides (`and`: false, `or`: true), or the right bound is evaluated
      split
      · exact Nat.zero_le _
      · exact stepsE_le b s2
    · exact Nat.zero_le _
  | .and l r, st => by
    simp only [measE, Expr.cost]
    refine Nat.le_trans (Nat.add_le_add_left (Nat.add_le_add (stepsE_le l st)
      (thenN_le (B := r.cost) fun _ s => ?_)) 1) (by omega)
    split
    · exact stepsE_le r s
    · exact Nat.zero_le _
  | .or l r, st => by
    simp only [measE, Expr.cost]
    refine Nat.le_trans (Nat.add_le_add_left (Nat.add_le_add (stepsE_le l st)
      (thenN_le (B := r.cost) fun _ s => ?_)) 1) (by omega)
    split
    · exact stepsE_le r s
    · exact Nat.zero_le _
  | .when arms els, st => by
    simp only [measE, Expr.cost]
    refine Nat.le_trans (Nat.add_le_add_left (Nat.add_le_add (stepsA_le arms st)
      (?_ : _ ≤ els.cost)) 1) (by omega)
    split
    · exact stepsE_le els _
    · exact Nat.zero_le _
theorem stepsL_le : ∀ (es : List Expr) (st : State), measL h (· + ·) es st ≤ Expr.costList es
  | [], _ => by simp [measL, Expr.costList]
  | e :: es, st => by
    have h1 := stepsE_le e st
    have h2 : thenN (evalExpr h e st) (fun _ st1 => measL h (· + ·) es st1) ≤ Expr.costList es :=
      thenN_le fun _ s => stepsL_le es s
    simp only [measL, Expr.costList]; omega
theorem stepsA_le : ∀ (arms : List (Expr × Expr)) (st : State),
    measA h (· + ·) arms st ≤ Expr.costArms arms
  | [], _ => by simp [measA, Expr.costArms]
  | (c, t) :: rest, st => by
    simp only [measA, Expr.costArms]
    refine Nat.le_trans (Nat.add_le_add (stepsE_le c st)
      (thenN_le (B := t.cost + Expr.costArms rest) fun _ s => ?_)) (by omega)
    split
    · have := stepsE_le t s; omega
    · have := stepsA_le rest s; omega
    · exact Nat.zero_le _
end

theorem stepsAssign_le (lhs rhs : Expr) (st : State) :
    measAssign h (· + ·) lhs rhs st ≤ lhs.cost + rhs.cost := by
  unfold measAssign
  dsimp only
  split
  · exact Nat.zero_le _
  split
  · have := stepsE_le h rhs st; omega
  · rename_i e _ _
    simp only [Expr.cost]
    refine Nat.le_trans (Nat.add_le_add (stepsE_le h e st) (thenN_le fun _ s => stepsE_le h rhs s))
      (by omega)
  · rename_i e i _
    simp only [Expr.cost]
    refine Nat.le_trans (Nat.add_le_add (stepsE_le h e st) (thenN_le (B := i.cost + rhs.cost)
      fun _ s => Nat.add_le_add (stepsE_le h i s) (thenN_le fun _ s' => stepsE_le h rhs s')))
      (by omega)
  · exact Nat.zero_le _

theorem stepsCompound_le (lhs rhs : Expr) (st : State) :
    measCompound h (· + ·) lhs rhs st ≤ lhs.cost + rhs.cost :=
  Nat.add_le_add (stepsE_le h lhs st) (thenN_le fun _ s => stepsE_le h rhs s)

mutual
theorem stepsS_le : ∀ (s : Stmt) (st : State), measS h (· + ·) s st ≤ s.cost
  | .letDecl _ e, st | .ret e, st => by
    have := stepsE_le h e st
    simp only [measS, Stmt.cost]; omega
  | .assign lhs e, st => by
    have := stepsAssign_le h lhs e st
    simp only [measS, Stmt.cost]; omega
  | .compound lhs _ e, st => by
    have := stepsCompound_le h lhs e st
    simp only [measS, Stmt.cost]; omega
  | .directive _ _, _ => by simp [measS, Stmt.cost]
  | .ifElse [] els, st => by
    have := stepsO_le els st
    simp only [measS, Stmt.cost, Stmt.costArms]; omega
  | .ifElse ((c0, b0) :: rest) els, st => by
    simp only [measS, Stmt.cost, Stmt.costArms]
    refine Nat.le_trans (Nat.add_le_add_left (Nat.add_le_add (stepsE_le h c0 st)
      (thenN_le (B := Stmt.costList b0 + (Stmt.costArms rest + Stmt.costOpt els)) fun _ s1 => ?_)) 1)
      (by omega)
    split
    · have := stepsB_le b0 s1; omega
    · refine Nat.le_trans (Nat.add_le_add (stepsAS_le rest _ s1) (?_ : _ ≤ Stmt.costOpt els))
        (by omega)
      split
      · exact stepsO_le els _
      · exact Nat.zero_le _
    · exact Nat.zero_le _
theorem stepsB_le : ∀ (ss : List Stmt) (st : State), measB h (· + ·) ss st ≤ Stmt.costList ss
  | [], _ => by simp [measB, Stmt.costList]
  | s :: ss, st => by
    simp only [measB, Stmt.costList]
    refine Nat.add_le_add (stepsS_le s st) ?_
    split
    · exact stepsB_le ss _
    · exact Nat.zero_le _
theorem stepsAS_le : ∀ (arms : List (Expr × List Stmt)) (mBase : Bool) (st : State),
    measAS h (· + ·) arms mBase st ≤ Stmt.costArms arms
  | [], _, _ => by simp [measAS, Stmt.costArms]
  | (c, b) :: rest, mBase, st => by
    simp only [measAS, Stmt.costArms]
    refine Nat.le_trans (Nat.add_le_add (stepsE_le h c st)
      (thenN_le (B := Stmt.costList b + Stmt.costArms rest) fun _ s => ?_)) (by omega)
    split
    · have := stepsB_le b (s.setMutable (Stmt.mutAfterArmsRev s.opts.canEnableMutable rest mBase))
      omega
    · have := stepsAS_le rest mBase s; omega
    · exact Nat.zero_le _
theorem stepsO_le : ∀ (o : Option (List Stmt)) (st : State), measO h (· + ·) o st ≤ Stmt.costOpt o
  | none, _ => by simp [measO, Stmt.costOpt]
  | some b, st => by simpa [measO, Stmt.costOpt] using stepsB_le b st
end

/-- **G5 (steps).** The number of evaluator frames of a run (`runSteps`: one per `evalExpr`
call and per `execStmt` call) is at most `p.cost`, which is at most `p.size` (`G5_steps_size`).

A step is one evaluator frame, **not bounded time**: a host call or regex match is one step of
unbounded running time (H1/H2), and a built-in operator is one step whose time is proportional to
its operands (string concatenation and repetition, list operations). So `runSteps ≤ p.cost` is
not a time bound: one step can build a value of up to `maxValueSize` characters or elements
(`G6_concat_bounded`, `G6_repeat_bounded`).

Before finding F5 was fixed, the evaluator (like C#) evaluated the left operand of a chained
comparison twice, `p.cost` counted it twice, and `p.cost` could be exponential in `p.size`
(the former `G5_cex_chained`). This is a bound of the model; the C# parser/visitor recursion is
not covered. -/
theorem G5_steps (S : Schema) (o : Opts) (heap : Heap) (p : Program) :
    runSteps h S o heap p ≤ p.cost := by
  unfold runSteps measRun
  split
  · exact Nat.zero_le _
  · cases p with
    | block ss => exact Nat.le_trans (stepsB_le h ss _) (by simp [Program.cost])
    | expr e => exact stepsE_le h e _

end

/-! ### Cost is size -/

mutual
theorem Expr.cost_eq_size : ∀ e : Expr, e.cost = e.size
  | .bool _ | .num _ | .str _ | .var _ => by simp [Expr.cost, Expr.size]
  | .list es | .call _ es => by simp [Expr.cost, Expr.size, Expr.costList_eq_size es]
  | .member e _ | .hasValue e | .unary _ e | .percent e => by
    simp [Expr.cost, Expr.size, Expr.cost_eq_size e]
  | .index l r | .binary _ l r | .cmp _ l r | .and l r | .or l r => by
    simp [Expr.cost, Expr.size, Expr.cost_eq_size l, Expr.cost_eq_size r]
  | .chained e _ a _ _ b => by
    simp [Expr.cost, Expr.size, Expr.cost_eq_size e, Expr.cost_eq_size a, Expr.cost_eq_size b]
  | .when arms els => by
    simp [Expr.cost, Expr.size, Expr.costArms_eq_size arms, Expr.cost_eq_size els]
theorem Expr.costList_eq_size : ∀ es : List Expr, Expr.costList es = Expr.sizeList es
  | [] => rfl
  | e :: es => by simp [Expr.costList, Expr.sizeList, Expr.cost_eq_size e, Expr.costList_eq_size es]
theorem Expr.costArms_eq_size : ∀ arms : List (Expr × Expr), Expr.costArms arms = Expr.sizeArms arms
  | [] => rfl
  | (c, t) :: rest => by
    simp [Expr.costArms, Expr.sizeArms, Expr.cost_eq_size c, Expr.cost_eq_size t,
      Expr.costArms_eq_size rest]
end

mutual
theorem Stmt.cost_eq_size : ∀ s : Stmt, s.cost = s.size
  | .letDecl _ e | .ret e => by simp [Stmt.cost, Stmt.size, Expr.cost_eq_size e]
  | .assign l e | .compound l _ e => by
    simp [Stmt.cost, Stmt.size, Expr.cost_eq_size l, Expr.cost_eq_size e]
  | .directive _ _ => rfl
  | .ifElse arms els => by
    simp [Stmt.cost, Stmt.size, Stmt.costArms_eq_size arms, Stmt.costOpt_eq_size els]
theorem Stmt.costList_eq_size : ∀ ss : List Stmt, Stmt.costList ss = Stmt.sizeList ss
  | [] => rfl
  | s :: ss => by simp [Stmt.costList, Stmt.sizeList, Stmt.cost_eq_size s, Stmt.costList_eq_size ss]
theorem Stmt.costArms_eq_size : ∀ arms : List (Expr × List Stmt),
    Stmt.costArms arms = Stmt.sizeArms arms
  | [] => rfl
  | (c, b) :: rest => by
    simp [Stmt.costArms, Stmt.sizeArms, Expr.cost_eq_size c, Stmt.costList_eq_size b,
      Stmt.costArms_eq_size rest]
theorem Stmt.costOpt_eq_size : ∀ o : Option (List Stmt), Stmt.costOpt o = Stmt.sizeOpt o
  | none => rfl
  | some b => by simp [Stmt.costOpt, Stmt.sizeOpt, Stmt.costList_eq_size b]
end

theorem Program.cost_le_size (p : Program) : p.cost ≤ p.size := by
  cases p with
  | block ss => simp [Program.cost, Program.size, Stmt.costList_eq_size ss]
  | expr e => simp [Program.cost, Program.size, Expr.cost_eq_size e]

/-- **G5 (steps), the brief's bound**: a run takes at most `p.size` evaluator frames, for every
program, chained comparisons included (finding F5 is fixed: the operand is evaluated once). -/
theorem G5_steps_size (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program) :
    runSteps h S o heap p ≤ p.size :=
  Nat.le_trans (G5_steps h S o heap p) p.cost_le_size

/-- The earlier, restricted form of `G5_steps_size`, kept for its name: the bound for programs
without chained comparisons. -/
theorem G5_steps_noChained (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (_hn : p.noChained = true) : runSteps h S o heap p ≤ p.size :=
  G5_steps_size h S o heap p

/-! ## G7: depth -/

theorem nat_max_eq (a b : Nat) : Nat.max a b = max a b := rfl

theorem max_mono {a b x y : Nat} (h1 : a ≤ x) (h2 : b ≤ y) : Nat.max a b ≤ Nat.max x y := by
  simp only [nat_max_eq]; omega

section
variable (h : Host)

mutual
theorem depthE_le : ∀ (e : Expr) (st : State), measE h Nat.max e st ≤ e.depth
  | .bool _, _ | .num _, _ | .str _, _ | .var _, _ => by simp [measE, Expr.depth]
  | .list es, st | .call _ es, st => by
    have := depthL_le es st
    simp only [measE, Expr.depth]; omega
  | .member e _, st | .hasValue e, st | .unary _ e, st | .percent e, st => by
    have := depthE_le e st
    simp only [measE, Expr.depth]; omega
  | .index l r, st | .binary _ l r, st | .cmp _ l r, st => by
    simp only [measE, Expr.depth]
    exact Nat.add_le_add_left (max_mono (depthE_le l st) (thenN_le fun _ s => depthE_le r s)) 1
  | .chained e lo a _ ro b, st => by
    simp only [measE, Expr.depth]
    refine Nat.le_trans (Nat.add_le_add_left (max_mono (depthE_le e st)
      (thenN_le (B := Nat.max a.depth (Nat.max e.depth b.depth)) fun m s1 => ?_)) 1)
      (by simp only [nat_max_eq]; omega)
    refine max_mono (depthE_le a s1) (thenN_le fun av s2 => ?_)
    split
    · split
      · exact Nat.zero_le _
      · exact Nat.le_trans (depthE_le b s2) (by simp only [nat_max_eq]; omega)
    · exact Nat.zero_le _
  | .and l r, st => by
    simp only [measE, Expr.depth]
    refine Nat.add_le_add_left (max_mono (depthE_le l st) (thenN_le fun _ s => ?_)) 1
    split
    · exact depthE_le r s
    · exact Nat.zero_le _
  | .or l r, st => by
    simp only [measE, Expr.depth]
    refine Nat.add_le_add_left (max_mono (depthE_le l st) (thenN_le fun _ s => ?_)) 1
    split
    · exact depthE_le r s
    · exact Nat.zero_le _
  | .when arms els, st => by
    simp only [measE, Expr.depth]
    refine Nat.add_le_add_left (max_mono (depthA_le arms st) (?_ : _ ≤ els.depth)) 1
    split
    · exact depthE_le els _
    · exact Nat.zero_le _
theorem depthL_le : ∀ (es : List Expr) (st : State), measL h Nat.max es st ≤ Expr.depthList es
  | [], _ => by simp [measL, Expr.depthList]
  | e :: es, st => by
    simp only [measL, Expr.depthList]
    exact max_mono (depthE_le e st) (thenN_le fun _ s => depthL_le es s)
theorem depthA_le : ∀ (arms : List (Expr × Expr)) (st : State),
    measA h Nat.max arms st ≤ Expr.depthArms arms
  | [], _ => by simp [measA, Expr.depthArms]
  | (c, t) :: rest, st => by
    simp only [measA, Expr.depthArms]
    refine Nat.le_trans (max_mono (depthE_le c st)
      (thenN_le (B := Nat.max t.depth (Expr.depthArms rest)) fun _ s => ?_))
      (by simp only [nat_max_eq]; omega)
    split
    · have := depthE_le t s; simp only [nat_max_eq]; omega
    · have := depthA_le rest s; simp only [nat_max_eq]; omega
    · exact Nat.zero_le _
end

theorem depthAssign_le (lhs rhs : Expr) (st : State) :
    measAssign h Nat.max lhs rhs st ≤ Nat.max lhs.depth rhs.depth := by
  unfold measAssign
  dsimp only
  split
  · exact Nat.zero_le _
  split
  · have := depthE_le h rhs st; simp only [nat_max_eq]; omega
  · rename_i e _ _
    simp only [Expr.depth]
    refine Nat.le_trans (max_mono (depthE_le h e st) (thenN_le fun _ s => depthE_le h rhs s))
      (by simp only [nat_max_eq]; omega)
  · rename_i e i _
    simp only [Expr.depth]
    refine Nat.le_trans (max_mono (depthE_le h e st) (thenN_le (B := Nat.max i.depth rhs.depth)
      fun _ s => max_mono (depthE_le h i s) (thenN_le fun _ s' => depthE_le h rhs s')))
      (by simp only [nat_max_eq]; omega)
  · exact Nat.zero_le _

mutual
theorem depthS_le : ∀ (s : Stmt) (st : State), measS h Nat.max s st ≤ s.depth
  | .letDecl _ e, st | .ret e, st => by
    have := depthE_le h e st
    simp only [measS, Stmt.depth]; omega
  | .assign lhs e, st => by
    have := depthAssign_le h lhs e st
    simp only [measS, Stmt.depth]; omega
  | .compound lhs _ e, st => by
    simp only [measS, Stmt.depth, measCompound]
    exact Nat.add_le_add_left (max_mono (depthE_le h lhs st) (thenN_le fun _ s => depthE_le h e s)) 1
  | .directive _ _, _ => by simp [measS, Stmt.depth]
  | .ifElse [] els, st => by
    have := depthO_le els st
    simp only [measS, Stmt.depth, Stmt.depthArms, nat_max_eq]; omega
  | .ifElse ((c0, b0) :: rest) els, st => by
    simp only [measS, Stmt.depth, Stmt.depthArms]
    refine Nat.le_trans (Nat.add_le_add_left (max_mono (depthE_le h c0 st)
      (thenN_le (B := Nat.max (Stmt.depthList b0) (Nat.max (Stmt.depthArms rest) (Stmt.depthOpt els)))
        fun _ s1 => ?_)) 1)
      (by simp only [nat_max_eq]; omega)
    split
    · have := depthB_le b0 s1; simp only [nat_max_eq]; omega
    · refine Nat.le_trans (max_mono (depthAS_le rest _ s1) (?_ : _ ≤ Stmt.depthOpt els))
        (by simp only [nat_max_eq]; omega)
      split
      · exact depthO_le els _
      · exact Nat.zero_le _
    · exact Nat.zero_le _
theorem depthB_le : ∀ (ss : List Stmt) (st : State), measB h Nat.max ss st ≤ Stmt.depthList ss
  | [], _ => by simp [measB, Stmt.depthList]
  | s :: ss, st => by
    simp only [measB, Stmt.depthList]
    refine max_mono (depthS_le s st) ?_
    split
    · exact depthB_le ss _
    · exact Nat.zero_le _
theorem depthAS_le : ∀ (arms : List (Expr × List Stmt)) (mBase : Bool) (st : State),
    measAS h Nat.max arms mBase st ≤ Stmt.depthArms arms
  | [], _, _ => by simp [measAS, Stmt.depthArms]
  | (c, b) :: rest, mBase, st => by
    simp only [measAS, Stmt.depthArms]
    refine Nat.le_trans (max_mono (depthE_le h c st)
      (thenN_le (B := Nat.max (Stmt.depthList b) (Stmt.depthArms rest)) fun _ s => ?_))
      (by simp only [nat_max_eq]; omega)
    split
    · have := depthB_le b (s.setMutable (Stmt.mutAfterArmsRev s.opts.canEnableMutable rest mBase))
      simp only [nat_max_eq]; omega
    · have := depthAS_le rest mBase s; simp only [nat_max_eq]; omega
    · exact Nat.zero_le _
theorem depthO_le : ∀ (o : Option (List Stmt)) (st : State), measO h Nat.max o st ≤ Stmt.depthOpt o
  | none, _ => by simp [measO, Stmt.depthOpt]
  | some b, st => by simpa [measO, Stmt.depthOpt] using depthB_le b st
end

/-- **G7 (depth).** The nesting depth of evaluator frames of a run (`runDepth`: `evalExpr` and
`execStmt` frames; the list, arm and block spines are loops and add no depth) is at most the
syntactic depth `p.depth`. The evaluator's recursion is bounded by the program's nesting, not by
its length. This is a bound **of the model**: the C# parser and visitor also recurse over the
source, and a deeply nested source may overflow their stack (a `StackOverflowException` cannot
be caught in .NET). That is not covered here; it is tested on the C# side. -/
theorem G7_depth (S : Schema) (o : Opts) (heap : Heap) (p : Program) :
    runDepth h S o heap p ≤ p.depth := by
  unfold runDepth measRun
  split
  · exact Nat.zero_le _
  · cases p with
    | block ss =>
      simp only [Program.depth]
      exact Nat.le_trans (depthB_le h ss _) (Nat.le_add_left _ _)
    | expr e => exact depthE_le h e _

end

/-! ## G6: the linear fragment -/

mutual
/-- The concatenation fragment: string literals, `+`, and `when` whose arm values are in the
fragment (conditions are arbitrary). It has no variables and no property reads, so no value is
read twice. -/
def Expr.concatOnly : Expr → Bool
  | .str _ => true
  | .binary .add l r => l.concatOnly && r.concatOnly
  | .when arms els => Expr.concatOnlyArms arms && els.concatOnly
  | _ => false
def Expr.concatOnlyArms : List (Expr × Expr) → Bool
  | [] => true
  | (_, t) :: rest => t.concatOnly && Expr.concatOnlyArms rest
end

mutual
/-- Total length of the string literals outside `when` conditions. -/
def Expr.litLen : Expr → Nat
  | .str s => s.length
  | .binary _ l r => l.litLen + r.litLen
  | .when arms els => Expr.litLenArms arms + els.litLen
  | _ => 0
def Expr.litLenArms : List (Expr × Expr) → Nat
  | [] => 0
  | (_, t) :: rest => t.litLen + Expr.litLenArms rest
end

mutual
theorem concat_len (h : Host) : ∀ (e : Expr) (st st' : State) (v : Value), e.concatOnly = true →
    evalExpr h e st = .ok (v, st') → ∃ s, v = .str (some s) ∧ s.length ≤ e.litLen
  | .str s, st, st', v, _, he => by
    simp only [evalExpr, ret] at he
    cases he
    exact ⟨s, rfl, by simp [Expr.litLen]⟩
  | .binary op l r, st, st', v, hc, he => by
    cases op <;> simp only [Expr.concatOnly, Bool.and_eq_true, Bool.false_eq_true] at hc
    simp only [evalExpr] at he
    obtain ⟨⟨lv, st1⟩, hl, he⟩ := bind_ok he
    obtain ⟨⟨rv, st2⟩, hr, he⟩ := bind_ok he
    obtain ⟨a, rfl, ha⟩ := concat_len h l st st1 lv hc.1 hl
    obtain ⟨b, rfl, hb⟩ := concat_len h r st1 st2 rv hc.2 hr
    simp only [binOp, Value.unify, Value.isUntyped, ret, strD] at he
    -- the size check (findings F2, F3): either it fails (no value), or the concatenation is returned
    cases hcs : checkSize (a.length + b.length) with
    | error e => simp [hcs] at he
    | ok u =>
    simp [hcs] at he
    obtain ⟨rfl, rfl⟩ := he
    refine ⟨a ++ b, rfl, ?_⟩
    simp only [String.length_append, Expr.litLen]
    omega
  | .when arms els, st, st', v, hc, he => by
    simp only [Expr.concatOnly, Bool.and_eq_true] at hc
    simp only [evalExpr] at he
    obtain ⟨⟨r, st1⟩, ha, he⟩ := bind_ok he
    cases r with
    | some w =>
      simp only [ret] at he
      cases he
      obtain ⟨s, rfl, hs⟩ := concatArms_len h arms st _ _ hc.1 ha
      exact ⟨s, rfl, by simp only [Expr.litLen]; omega⟩
    | none =>
      obtain ⟨s, rfl, hs⟩ := concat_len h els st1 st' v hc.2 he
      exact ⟨s, rfl, by simp only [Expr.litLen]; omega⟩
  | .bool _, _, _, _, hc, _ | .num _, _, _, _, hc, _ | .list _, _, _, _, hc, _
  | .var _, _, _, _, hc, _ | .call _ _, _, _, _, hc, _ | .member _ _, _, _, _, hc, _
  | .index _ _, _, _, _, hc, _ | .hasValue _, _, _, _, hc, _ | .unary _ _, _, _, _, hc, _
  | .percent _, _, _, _, hc, _ | .chained _ _ _ _ _ _, _, _, _, hc, _
  | .cmp _ _ _, _, _, _, hc, _ | .and _ _, _, _, _, hc, _ | .or _ _, _, _, _, hc, _ => by
    simp [Expr.concatOnly] at hc
theorem concatArms_len (h : Host) : ∀ (arms : List (Expr × Expr)) (st st' : State) (v : Value),
    Expr.concatOnlyArms arms = true → evalArms h arms st = .ok (some v, st') →
    ∃ s, v = .str (some s) ∧ s.length ≤ Expr.litLenArms arms
  | [], st, st', v, _, he => by simp [evalArms] at he
  | (c, t) :: rest, st, st', v, hc, he => by
    simp only [Expr.concatOnlyArms, Bool.and_eq_true] at hc
    simp only [evalArms] at he
    obtain ⟨⟨cv, st1⟩, _, he⟩ := bind_ok he
    obtain ⟨b, _, he⟩ := bind_ok he
    cases b with
    | true =>
      simp only [if_true] at he
      obtain ⟨⟨w, st2⟩, ht, he⟩ := bind_ok he
      cases he
      obtain ⟨s, rfl, hs⟩ := concat_len h t st1 st2 w hc.1 ht
      exact ⟨s, rfl, by simp only [Expr.litLenArms]; omega⟩
    | false =>
      simp only [Bool.false_eq_true, if_false] at he
      obtain ⟨s, rfl, hs⟩ := concatArms_len h rest st1 st' v hc.2 he
      exact ⟨s, rfl, by simp only [Expr.litLenArms]; omega⟩
end

/-- **G6 (linear fragment).** A single-expression program in the concatenation fragment
(`Expr.concatOnly`: string literals, `+`, and `when` whose values are in the fragment) returns a
string no longer than the total length of its literals, so the result is linear in the source.

This is deliberately weaker than "no repeated self-concatenation". The growth needs a value
that is read more than once, and that is exactly what the fragment excludes (it has no variables
and no property reads). A bound for programs with variables would need an affine-use condition
and reasoning about list aliasing (`let b = a` shares the list); that is not proved. The
amplifiers are:
* self-concatenation through a variable, `a = a + a` (`G6_doubling_capped`), and likewise
  `a += a` and `l += l` on lists, which double up to `maxValueSize`;
* string repetition `'x' * k`, which is linear in `k` up to `maxValueSize` (`G6_repeat_bounded`);
* inputs of unbounded size: model strings and lists, and host-function results. -/
theorem G6_linear_concatFragment (h : Host) (S : Schema) (o : Opts) (heap : Heap) (e : Expr)
    (hc : e.concatOnly = true) : resultSize (run h S o heap (.expr e)) ≤ e.litLen := by
  unfold run
  cases htc : typecheck h S o (.expr e) with
  | error _ => simp [resultSize]
  | ok vars =>
    simp only [Except.ok_bind']
    cases hev : evalExpr h e
        { env := vars.map (fun (x, t) => (x, t.missing)), heap, opts := ActiveOpts.ofOpts o,
          trace := [], schema := S, tys := vars } with
    | error _ => simp [resultSize]
    | ok r =>
      obtain ⟨v, st'⟩ := r
      obtain ⟨s, rfl, hs⟩ := concat_len h e _ st' v hc hev
      simp [resultSize, Value.size, hs]

end Simpra
