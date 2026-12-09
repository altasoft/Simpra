import Simpra.Eval
/-!
# Evaluation cost (G5, G7)

Two measures of one evaluation: the number of evaluator frames (**steps**, G5) and the nesting
depth of evaluator frames (**depth**, G7). Both come from one companion function, `measE` and
its siblings, parametrised by how the costs of two consecutive sub-evaluations combine: `+` for
steps and `max` for depth.

**Why a companion rather than an instrumented copy of the evaluator.** `measE` does not
evaluate anything itself. Wherever the evaluator runs a sub-evaluation and continues with its
result state, `measE` calls the real `evalExpr`/`evalArms`/`execStmt`/`execArms` from
`Simpra.Eval` to obtain that state, and branches exactly where the evaluator branches:
* `and`/`or` short-circuit (`toBool`);
* a chained comparison stops after its first comparison when that decides it (false for `and`,
  true for `or`), and otherwise evaluates the right bound (the operand `e` is evaluated once);
* `when` and `if` pick an arm by `toBool`;
* a block stops at `return`;
* everything stops at the first error (`thenN` gives 0 after an error).

So it needs no agreement lemma: the results and intermediate states are those of the evaluator
by construction. What remains a matter of inspection is that every recursive call of the
evaluator has a matching term here; the `#guard`s at the end check hand-counted examples.

**Frames.** One `evalExpr` call or one `execStmt` call is one frame and costs 1. The spines
(`evalList`, `evalArms`, `execBlock`, `execArms`, `execOpt`) are loops over a list: they cost
nothing themselves and combine their elements. A host-function call or a regex match is part of
its `call`/`matches` frame, so it counts as one step whatever it costs in reality (H1/H2).
-/
namespace Simpra

/-- Continue a cost computation after a sub-evaluation: `k` on the result, 0 after an error
(the evaluator stops). -/
def thenN {α} (m : Except Err (α × State)) (k : α → State → Nat) : Nat :=
  match m with
  | .ok (a, s) => k a s
  | .error _ => 0

section
variable (h : Host) (comb : Nat → Nat → Nat)

mutual
/-- Cost of `evalExpr h e st` (see the module doc). -/
def measE : Expr → State → Nat
  | .bool _, _ | .num _, _ | .str _, _ | .var _, _ => 1
  | .list es, st => 1 + measL es st
  | .call _ args, st => 1 + measL args st
  | .member e _, st => 1 + measE e st
  | .index e i, st => 1 + comb (measE e st) (thenN (evalExpr h e st) fun _ st1 => measE i st1)
  | .hasValue e, st | .unary _ e, st | .percent e, st => 1 + measE e st
  | .binary _ l r, st | .cmp _ l r, st =>
    1 + comb (measE l st) (thenN (evalExpr h l st) fun _ st1 => measE r st1)
  | .chained e lo a conj _ b, st =>
    1 + comb (measE e st) (thenN (evalExpr h e st) fun m st1 =>
      comb (measE a st1) (thenN (evalExpr h a st1) fun av st2 =>
        match chainCmp lo m av with
        | .ok first => if first = (conj == .or) then 0 else measE b st2
        | .error _ => 0))
  | .and l r, st =>
    1 + comb (measE l st) (thenN (evalExpr h l st) fun lv st1 =>
      match toBool lv with
      | .ok true => measE r st1
      | _ => 0)
  | .or l r, st =>
    1 + comb (measE l st) (thenN (evalExpr h l st) fun lv st1 =>
      match toBool lv with
      | .ok false => measE r st1
      | _ => 0)
  | .when arms els, st =>
    1 + comb (measA arms st) (match evalArms h arms st with
      | .ok (none, st1) => measE els st1
      | _ => 0)
termination_by structural e => e
/-- Cost of `evalList h es st`. -/
def measL : List Expr → State → Nat
  | [], _ => 0
  | e :: es, st => comb (measE e st) (thenN (evalExpr h e st) fun _ st1 => measL es st1)
termination_by structural es => es
/-- Cost of `evalArms h arms st`. -/
def measA : List (Expr × Expr) → State → Nat
  | [], _ => 0
  | (c, t) :: rest, st =>
    comb (measE c st) (thenN (evalExpr h c st) fun cv st1 =>
      match toBool cv with
      | .ok true => measE t st1
      | .ok false => measA rest st1
      | .error _ => 0)
termination_by structural as => as
end

/-- Cost of `execAssign h lhs rhs st` (without its own statement frame). -/
def measAssign (lhs rhs : Expr) (st : State) : Nat :=
  let isRoot (x : String) : Bool := (st.heap.objs 0 x).isSome
  if !st.opts.isMutable && isMemberLhs isRoot lhs then 0
  else match lhs with
  | .var _ => measE h comb rhs st
  | .member e _ => comb (measE h comb e st) (thenN (evalExpr h e st) fun _ st1 => measE h comb rhs st1)
  | .index e i =>
    comb (measE h comb e st) (thenN (evalExpr h e st) fun _ st1 =>
      comb (measE h comb i st1) (thenN (evalExpr h i st1) fun _ st2 => measE h comb rhs st2))
  | _ => 0

/-- Cost of `execCompound h lhs op rhs st` (without its own statement frame). -/
def measCompound (lhs rhs : Expr) (st : State) : Nat :=
  comb (measE h comb lhs st) (thenN (evalExpr h lhs st) fun _ st1 => measE h comb rhs st1)

mutual
/-- Cost of `execStmt h s st`. -/
def measS : Stmt → State → Nat
  | .letDecl _ e, st | .ret e, st => 1 + measE h comb e st
  | .assign lhs e, st => 1 + measAssign h comb lhs e st
  | .compound lhs _ e, st => 1 + measCompound h comb lhs e st
  | .directive _ _, _ => 1
  | .ifElse arms els, st =>
    let ce := st.opts.canEnableMutable
    let m0 := st.opts.isMutable
    match arms with
    | [] => 1 + measO els st
    | (c0, b0) :: rest =>
      let mAfterEls := Stmt.mutAfterOpt ce els (Stmt.mutAfterBlock ce b0 m0)
      1 + comb (measE h comb c0 st) (thenN (evalExpr h c0 st) fun cv st1 =>
        match toBool cv with
        | .ok true => measB b0 st1
        | .ok false =>
          comb (measAS rest mAfterEls st1) (match execArms h rest mAfterEls st1 with
            | .ok (none, st2) => measO els (st2.setMutable (Stmt.mutAfterBlock ce b0 m0))
            | _ => 0)
        | .error _ => 0)
termination_by structural s => s
/-- Cost of `execBlock h ss st`: stops after a `return` or an error. -/
def measB : List Stmt → State → Nat
  | [], _ => 0
  | s :: ss, st =>
    comb (measS s st) (match execStmt h s st with
      | .ok (none, st1) => measB ss st1
      | _ => 0)
termination_by structural ss => ss
/-- Cost of `execArms h arms mBase st`. -/
def measAS : List (Expr × List Stmt) → Bool → State → Nat
  | [], _, _ => 0
  | (c, b) :: rest, mBase, st =>
    comb (measE h comb c st) (thenN (evalExpr h c st) fun cv st1 =>
      match toBool cv with
      | .ok true =>
        measB b (st1.setMutable (Stmt.mutAfterArmsRev st1.opts.canEnableMutable rest mBase))
      | .ok false => measAS rest mBase st1
      | .error _ => 0)
termination_by structural as => as
/-- Cost of `execOpt h o st`. -/
def measO : Option (List Stmt) → State → Nat
  | none, _ => 0
  | some b, st => measB b st
termination_by structural o => o
end

/-- Cost of `run h S o heap p`: 0 when `typecheck` rejects the program (nothing runs),
otherwise the cost of evaluating it from `run`'s initial state. -/
def measRun (S : Schema) (o : Opts) (heap : Heap) (p : Program) : Nat :=
  match typecheck h S o p with
  | .error _ => 0
  | .ok vars =>
    let st : State :=
      { env := vars.map (fun (x, t) => (x, t.missing)), heap, opts := ActiveOpts.ofOpts o,
        trace := [], schema := S, tys := vars }
    match p with
    | .block ss => measB h comb ss st
    | .expr e => measE h comb e st

end

/-- **Steps** of a run (G5): the number of `evalExpr` and `execStmt` frames. -/
def runSteps (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program) : Nat :=
  measRun h (· + ·) S o heap p

/-- **Depth** of a run (G7): the nesting depth of `evalExpr` and `execStmt` frames. -/
def runDepth (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program) : Nat :=
  measRun h Nat.max S o heap p

/-! ### Static cost

Equal to `size` (`Expr.cost_eq_size`). It used to count the left operand of a chained comparison
twice, when the evaluator evaluated it twice (finding F5, fixed). -/

mutual
def Expr.cost : Expr → Nat
  | .bool _ | .num _ | .str _ | .var _ => 1
  | .list es => 1 + Expr.costList es
  | .call _ args => 1 + Expr.costList args
  | .member e _ => 1 + e.cost
  | .index e i => 1 + e.cost + i.cost
  | .hasValue e | .unary _ e | .percent e => 1 + e.cost
  | .binary _ l r | .cmp _ l r | .and l r | .or l r => 1 + l.cost + r.cost
  | .chained e _ a _ _ b => 1 + e.cost + a.cost + b.cost
  | .when arms els => 1 + Expr.costArms arms + els.cost
def Expr.costList : List Expr → Nat
  | [] => 0
  | e :: es => e.cost + Expr.costList es
def Expr.costArms : List (Expr × Expr) → Nat
  | [] => 0
  | (c, t) :: rest => c.cost + t.cost + Expr.costArms rest
end

mutual
def Stmt.cost : Stmt → Nat
  | .letDecl _ e | .ret e => 1 + e.cost
  | .assign l e | .compound l _ e => 1 + l.cost + e.cost
  | .ifElse arms els => 1 + Stmt.costArms arms + Stmt.costOpt els
  | .directive _ _ => 1
def Stmt.costList : List Stmt → Nat
  | [] => 0
  | s :: ss => s.cost + Stmt.costList ss
def Stmt.costArms : List (Expr × List Stmt) → Nat
  | [] => 0
  | (c, b) :: rest => c.cost + Stmt.costList b + Stmt.costArms rest
def Stmt.costOpt : Option (List Stmt) → Nat
  | none => 0
  | some b => Stmt.costList b
end

def Program.cost : Program → Nat
  | .block ss => Stmt.costList ss
  | .expr e => e.cost

mutual
/-- No chained comparison anywhere in the expression. -/
def Expr.noChained : Expr → Bool
  | .bool _ | .num _ | .str _ | .var _ => true
  | .list es | .call _ es => Expr.noChainedList es
  | .member e _ | .hasValue e | .unary _ e | .percent e => e.noChained
  | .index l r | .binary _ l r | .cmp _ l r | .and l r | .or l r => l.noChained && r.noChained
  | .chained _ _ _ _ _ _ => false
  | .when arms els => Expr.noChainedArms arms && els.noChained
def Expr.noChainedList : List Expr → Bool
  | [] => true
  | e :: es => e.noChained && Expr.noChainedList es
def Expr.noChainedArms : List (Expr × Expr) → Bool
  | [] => true
  | (c, t) :: rest => c.noChained && t.noChained && Expr.noChainedArms rest
end

mutual
def Stmt.noChained : Stmt → Bool
  | .letDecl _ e | .ret e => e.noChained
  | .assign l e | .compound l _ e => l.noChained && e.noChained
  | .ifElse arms els => Stmt.noChainedArms arms && Stmt.noChainedOpt els
  | .directive _ _ => true
def Stmt.noChainedList : List Stmt → Bool
  | [] => true
  | s :: ss => s.noChained && Stmt.noChainedList ss
def Stmt.noChainedArms : List (Expr × List Stmt) → Bool
  | [] => true
  | (c, b) :: rest => c.noChained && Stmt.noChainedList b && Stmt.noChainedArms rest
def Stmt.noChainedOpt : Option (List Stmt) → Bool
  | none => true
  | some b => Stmt.noChainedList b
end

def Program.noChained : Program → Bool
  | .block ss => Stmt.noChainedList ss
  | .expr e => e.noChained

/-! ### Value size (G6) -/

/-- Size of a list element: a string's length, 1 for anything else. A list inside a list counts
1: lists of lists are rejected at compile time (`Ty.isNestedList`, `Ty.propOk`). -/
def Value.elemSize : Value → Nat
  | .str (some s) => s.length
  | _ => 1

/-- Size of a value in a heap: a string's length; a present list is 1 plus the sizes of its
elements (`Value.elemSize`); every other value is 1. -/
def Value.size (hp : Heap) : Value → Nat
  | .str (some s) => s.length
  | .list (some r) => 1 + ((hp.lists r).map Value.elemSize).sum
  | _ => 1

/-- Size of the value a run returns, in its final heap; 0 for an error or no value. -/
def resultSize : Except Err (Option Value × State) → Nat
  | .ok (some v, st) => v.size st.heap
  | _ => 0

/-! ### Hand-counted examples -/

namespace CostTests

def opts : Opts := { caseSensitive := true, mutability := .immutable }
def steps (p : Program) : Nat := runSteps Host.sample Schema.sample opts Heap.sample p
def depth (p : Program) : Nat := runDepth Host.sample Schema.sample opts Heap.sample p

-- `1 + 2`: binary, two literals.
#guard steps (.expr (.binary .add (.num 1) (.num 2))) = 3
#guard depth (.expr (.binary .add (.num 1) (.num 2))) = 2
-- `false and (1 < 2)`: the right side is not evaluated (short circuit).
#guard steps (.expr (.and (.bool false) (.cmp .lt (.num 1) (.num 2)))) = 2
#guard steps (.expr (.and (.bool true) (.cmp .lt (.num 1) (.num 2)))) = 5
-- `(1 // 0) + 2`: evaluation stops at the division by zero, `2` is never evaluated.
#guard steps (.expr (.binary .add (.binary .idiv (.num 1) (.num 0)) (.num 2))) = 4
-- `Amount < 100 and > 10` (chained, both comparisons hold): `Amount` is evaluated once.
#guard steps (.expr (.chained (.var "Amount") .lt (.num 100) .and .gt (.num 10))) = 4
-- `Amount < 10 and > 1`: the first comparison fails, so `Amount` is evaluated once.
#guard steps (.expr (.chained (.var "Amount") .lt (.num 10) .and .gt (.num 1))) = 3
-- `let x = 1; return x; let y = 2`: the block stops at `return` (two statement frames, two
-- expression frames).
#guard steps (.block [.letDecl "x" (.num 1), .ret (.var "x"), .letDecl "y" (.num 2)]) = 4
-- Blocks are loops: three statements nest no deeper than one.
#guard depth (.block [.letDecl "x" (.num 1), .letDecl "y" (.num 2), .ret (.var "x")]) = 2
-- `if false then return 1 else return 2 end`: condition, `else` block.
#guard steps (.block [.ifElse [(.bool false, [.ret (.num 1)])] (some [.ret (.num 2)])]) = 4
-- A program that fails to typecheck never runs.
#guard steps (.expr (.unary .not (.num 5))) = 0

end CostTests

end Simpra
