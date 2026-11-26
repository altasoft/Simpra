import Simpra.Eval.Prims
import Simpra.Syntax
/-!
Compile-time behaviour of the C# visitor: it visits the whole program *before* anything
runs, in visit order and ignoring control flow, and throws `SimpraException` on the first
reject. `check` mirrors the rejects that do not need static types (scoping, mutability,
directives, empty array literal). It is used only by `evalProgram`, the entry without static
types. `run` uses `typecheck` (Eval/Typecheck.lean) instead: one pass in C# visit order that
performs these rejects and the type rejects together. Note: `checkExpr` visits `when` arms in
source order; C# visits condition 0, value 0, the `else` value, then the other arms last to
first. `typecheck` follows the C# order.

Visit order of `if` (Visitor/SimpraParserVisitor.cs:379-411): condition, then-block,
else-block, then the `else if` arms in **reverse** order. `mutAfter*` computes the
compile-time `IsMutable` after visiting a statement in that order; the evaluator uses it so
that a `$mutable` directive takes effect exactly where the C# compiler would see it.
-/
namespace Simpra

/-- `$mutable on|off` (SimpraParserVisitor.cs:505-510). `on` without `CanEnableMutable` is a
compile error (reported by `check` / the evaluator); here it leaves the flag unchanged. -/
def directiveMut (ce : Bool) (d : Directive) (on : Bool) (m : Bool) : Bool :=
  match d with
  | .mutable => if on then (ce || m) else false
  | .caseSensitive => m

mutual
def Stmt.mutAfter (ce : Bool) : Stmt → Bool → Bool
  | .directive d on, m => directiveMut ce d on m
  | .ifElse arms els, m =>
    match arms with
    | [] => Stmt.mutAfterOpt ce els m
    | (_, b0) :: rest => Stmt.mutAfterArmsRev ce rest (Stmt.mutAfterOpt ce els (Stmt.mutAfterBlock ce b0 m))
  | _, m => m
termination_by structural s => s
def Stmt.mutAfterBlock (ce : Bool) : List Stmt → Bool → Bool
  | [], m => m
  | s :: ss, m => Stmt.mutAfterBlock ce ss (Stmt.mutAfter ce s m)
termination_by structural ss => ss
/-- Visits the arms last-to-first (the C# loop at SimpraParserVisitor.cs:395). -/
def Stmt.mutAfterArmsRev (ce : Bool) : List (Expr × List Stmt) → Bool → Bool
  | [], m => m
  | (_, b) :: rest, m => Stmt.mutAfterBlock ce b (Stmt.mutAfterArmsRev ce rest m)
termination_by structural as => as
def Stmt.mutAfterOpt (ce : Bool) : Option (List Stmt) → Bool → Bool
  | none, m => m
  | some b, m => Stmt.mutAfterBlock ce b m
termination_by structural o => o
end

/-- Compile-time scope: is `x` resolvable (root model property or declared variable)? -/
structure CState where
  isMutable : Bool
  canEnable : Bool
  vars : List String

mutual
/-- Identifier resolution (SimpraParserVisitor.cs:518-548) and the empty array literal, which
throws `InvalidOperationException` at compile time (tools.cs:499-500, unlisted). -/
def checkExpr (root : String → Bool) (vars : List String) : Expr → Except Err Unit
  | .var x =>
    if root x || vars.contains x then .ok ()
    else .error (.compile s!"Identifier '{x}' not found. Neither property of a model nor local variable")
  | .bool _ | .num _ | .str _ => .ok ()
  | .list [] => .error (Err.unlisted "InvalidOperationException")
  | .list es => checkExprs root vars es
  | .call _ args => checkExprs root vars args
  | .member e _ | .hasValue e | .unary _ e | .percent e => checkExpr root vars e
  | .index e i | .binary _ e i | .cmp _ e i | .and e i | .or e i => do
    checkExpr root vars e
    checkExpr root vars i
  | .chained e _ a _ _ b => do
    checkExpr root vars a
    checkExpr root vars e
    checkExpr root vars b
  | .when arms els => do
    checkArms root vars arms
    checkExpr root vars els
termination_by structural e => e
def checkExprs (root : String → Bool) (vars : List String) : List Expr → Except Err Unit
  | [] => .ok ()
  | e :: es => do
    checkExpr root vars e
    checkExprs root vars es
termination_by structural es => es
def checkArms (root : String → Bool) (vars : List String) : List (Expr × Expr) → Except Err Unit
  | [] => .ok ()
  | (c, t) :: rest => do
    checkExpr root vars c
    checkExpr root vars t
    checkArms root vars rest
termination_by structural as => as
end

/-- Is the assignment target a C# `MemberExpression` (root property or `a.b`)? Those are the
only targets checked for mutability (Visitor/SimpraParserVisitor.assign.cs:11). -/
def isMemberLhs (root : String → Bool) : Expr → Bool
  | .var x => root x
  | .member _ _ => true
  | _ => false

mutual
def checkStmt (root : String → Bool) : Stmt → CState → Except Err CState
  | .letDecl x e, cs => do
    -- SimpraParserVisitor.cs:433-461: right side first, then name clashes.
    checkExpr root cs.vars e
    if root x then throw (.compile s!"Property '{x}' is already declared in model")
    if cs.vars.contains x then throw (.compile s!"Variable '{x}' is already declared")
    pure { cs with vars := x :: cs.vars }
  | .assign lhs e, cs => do
    checkExpr root cs.vars lhs
    checkExpr root cs.vars e
    if !cs.isMutable && isMemberLhs root lhs then
      throw (.compile "Cannot mutate state when it's in immutable state")
    -- `f(x) = 1`: `Expression.Assign` on a call → ArgumentException "Expression must be
    -- writeable". (If `f` does not resolve, C# throws SimpraException first while visiting the
    -- call; `typecheck` models that through `Host.fnSig`.)
    if lhs matches .call _ _ then throw (.unlisted "ArgumentException")
    pure cs
  | .ret e, cs => do
    checkExpr root cs.vars e
    pure cs
  | .compound lhs _ e, cs => do
    -- No mutability check for `+=`/`-=` (Visitor/SimpraParserVisitor.binary.cs:94-104).
    checkExpr root cs.vars lhs
    checkExpr root cs.vars e
    pure cs
  | .directive d on, cs =>
    match d with
    | .mutable =>
      if on && !cs.canEnable then .error (.compile "Cannot enable mutable state in this context")
      else .ok { cs with isMutable := on }
    | .caseSensitive => .ok cs
  | .ifElse arms els, cs =>
    match arms with
    | [] => checkOpt root els cs
    | (c0, b0) :: rest => do
      checkExpr root cs.vars c0
      let cs ← checkBlock root b0 cs
      let cs ← checkOpt root els cs
      checkArmsRev root rest cs
termination_by structural s => s
def checkBlock (root : String → Bool) : List Stmt → CState → Except Err CState
  | [], cs => .ok cs
  | s :: ss, cs => do
    let cs ← checkStmt root s cs
    checkBlock root ss cs
termination_by structural ss => ss
/-- `else if` arms, visited last-to-first (SimpraParserVisitor.cs:395). -/
def checkArmsRev (root : String → Bool) : List (Expr × List Stmt) → CState → Except Err CState
  | [], cs => .ok cs
  | (c, b) :: rest, cs => do
    let cs ← checkArmsRev root rest cs
    checkExpr root cs.vars c
    checkBlock root b cs
termination_by structural as => as
def checkOpt (root : String → Bool) : Option (List Stmt) → CState → Except Err CState
  | none, cs => .ok cs
  | some b, cs => checkBlock root b cs
termination_by structural o => o
end

/-- The compile-time pass; returns every declared variable (C# declares them all up front with
their type's default, SimpraParserVisitor.cs:63-65). -/
def check (root : String → Bool) (o : ActiveOpts) : Program → Except Err (List String)
  | .expr e => do
    checkExpr root [] e
    pure []
  | .block ss => do
    let cs ← checkBlock root ss ⟨o.isMutable, o.canEnableMutable, []⟩
    pure cs.vars

end Simpra
