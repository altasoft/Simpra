import Simpra.Decimal
/-!
Abstract syntax of Simpra, mirroring `SimpraParser.g4`.
Parentheses are not modelled (they only affect parsing). `CSTRING`/`PASCALSTRING`
both become `Expr.str`. Comments are skipped by the lexer and not modelled.
-/
namespace Simpra

/-- Binary operators of the `Binary` alternatives (arithmetic, min/max, `is`, membership, `like`, `matches`). -/
inductive BinOp where
  | add | sub | mul | div | idiv | min | max
  | is | isNot
  | in_ | notIn | anyIn | allIn | anyNotIn | allNotIn
  | like | matches
  deriving DecidableEq, BEq, Repr

/-- Unary prefix operators (`not`, `-`, `+`). Postfix `%` is `Expr.percent`. -/
inductive UnOp where
  | not | neg | pos
  deriving DecidableEq, BEq, Repr

/-- Comparison operators `<`, `>`, `<=`, `>=`. -/
inductive CmpOp where
  | lt | gt | le | ge
  deriving DecidableEq, BEq, Repr

/-- Connective of a chained comparison (`a < b and < c`). -/
inductive Conj where
  | and | or
  deriving DecidableEq, BEq, Repr

/-- `+=` / `-=`. -/
inductive AddSub where
  | add | sub
  deriving DecidableEq, BEq, Repr

/-- `$mutable` / `$casesensitive`-style directives. -/
inductive Directive where
  | mutable | caseSensitive
  deriving DecidableEq, BEq, Repr

/-- Expressions. `var`, `call`, `member`, `index` are the `objectref` alternatives. -/
inductive Expr where
  | bool (b : Bool)
  | num (q : Dec)
  | str (s : String)
  | list (es : List Expr)
  | var (x : String)
  | call (f : String) (args : List Expr)
  | member (e : Expr) (p : String)
  | index (e i : Expr)
  | hasValue (e : Expr)
  | unary (op : UnOp) (e : Expr)
  | percent (e : Expr)
  | binary (op : BinOp) (l r : Expr)
  | chained (e : Expr) (l : CmpOp) (a : Expr) (conj : Conj) (r : CmpOp) (b : Expr)
  | cmp (op : CmpOp) (l r : Expr)
  | and (l r : Expr)
  | or (l r : Expr)
  | when (arms : List (Expr × Expr)) (els : Expr)
  deriving Repr, Inhabited

inductive Stmt where
  | letDecl (x : String) (e : Expr)
  | assign (lhs : Expr) (e : Expr)
  | ret (e : Expr)
  | ifElse (arms : List (Expr × List Stmt)) (els : Option (List Stmt))
  | compound (lhs : Expr) (op : AddSub) (e : Expr)
  | directive (d : Directive) (on : Bool)
  deriving Repr, Inhabited

inductive Program where
  | block (ss : List Stmt)
  | expr (e : Expr)
  deriving Repr, Inhabited

mutual
def Expr.size : Expr → Nat
  | .bool _ | .num _ | .str _ | .var _ => 1
  | .list es => 1 + Expr.sizeList es
  | .call _ args => 1 + Expr.sizeList args
  | .member e _ => 1 + e.size
  | .index e i => 1 + e.size + i.size
  | .hasValue e | .unary _ e | .percent e => 1 + e.size
  | .binary _ l r | .cmp _ l r | .and l r | .or l r => 1 + l.size + r.size
  | .chained e _ a _ _ b => 1 + e.size + a.size + b.size
  | .when arms els => 1 + Expr.sizeArms arms + els.size
def Expr.sizeList : List Expr → Nat
  | [] => 0
  | e :: es => e.size + Expr.sizeList es
def Expr.sizeArms : List (Expr × Expr) → Nat
  | [] => 0
  | (c, t) :: rest => c.size + t.size + Expr.sizeArms rest
end

mutual
def Expr.depth : Expr → Nat
  | .bool _ | .num _ | .str _ | .var _ => 1
  | .list es => 1 + Expr.depthList es
  | .call _ args => 1 + Expr.depthList args
  | .member e _ => 1 + e.depth
  | .index e i => 1 + Nat.max e.depth i.depth
  | .hasValue e | .unary _ e | .percent e => 1 + e.depth
  | .binary _ l r | .cmp _ l r | .and l r | .or l r => 1 + Nat.max l.depth r.depth
  | .chained e _ a _ _ b => 1 + Nat.max e.depth (Nat.max a.depth b.depth)
  | .when arms els => 1 + Nat.max (Expr.depthArms arms) els.depth
def Expr.depthList : List Expr → Nat
  | [] => 0
  | e :: es => Nat.max e.depth (Expr.depthList es)
def Expr.depthArms : List (Expr × Expr) → Nat
  | [] => 0
  | (c, t) :: rest => Nat.max (Nat.max c.depth t.depth) (Expr.depthArms rest)
end

mutual
def Stmt.size : Stmt → Nat
  | .letDecl _ e | .ret e => 1 + e.size
  | .assign l e | .compound l _ e => 1 + l.size + e.size
  | .ifElse arms els => 1 + Stmt.sizeArms arms + Stmt.sizeOpt els
  | .directive _ _ => 1
def Stmt.sizeList : List Stmt → Nat
  | [] => 0
  | s :: ss => s.size + Stmt.sizeList ss
def Stmt.sizeArms : List (Expr × List Stmt) → Nat
  | [] => 0
  | (c, b) :: rest => c.size + Stmt.sizeList b + Stmt.sizeArms rest
def Stmt.sizeOpt : Option (List Stmt) → Nat
  | none => 0
  | some b => Stmt.sizeList b
end

mutual
def Stmt.depth : Stmt → Nat
  | .letDecl _ e | .ret e => 1 + e.depth
  | .assign l e | .compound l _ e => 1 + Nat.max l.depth e.depth
  | .ifElse arms els => 1 + Nat.max (Stmt.depthArms arms) (Stmt.depthOpt els)
  | .directive _ _ => 1
def Stmt.depthList : List Stmt → Nat
  | [] => 0
  | s :: ss => Nat.max s.depth (Stmt.depthList ss)
def Stmt.depthArms : List (Expr × List Stmt) → Nat
  | [] => 0
  | (c, b) :: rest => Nat.max (Nat.max c.depth (Stmt.depthList b)) (Stmt.depthArms rest)
def Stmt.depthOpt : Option (List Stmt) → Nat
  | none => 0
  | some b => Stmt.depthList b
end

def Program.size : Program → Nat
  | .block ss => 1 + Stmt.sizeList ss
  | .expr e => e.size

def Program.depth : Program → Nat
  | .block ss => 1 + Stmt.depthList ss
  | .expr e => e.depth

end Simpra
