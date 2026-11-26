import Simpra.Syntax
import Simpra.Value
import Simpra.Decimal

open Simpra

#guard (Expr.binary .add (.num 1) (.num 2)).size == 3
#guard (Expr.binary .add (.num 1) (.num 2)).depth == 2
-- banker's rounding (round half to even)
#guard Dec.round (Dec.ofFrac 5 2) == Dec.ofNat 2
#guard Dec.round (Dec.ofFrac 7 2) == Dec.ofNat 4
#guard Dec.round (Dec.ofFrac (-5) 2) == Dec.ofInt (-2)
#guard Dec.round (Dec.ofFrac 8 5) == Dec.ofNat 2
-- exact rationals, normalized
#guard Dec.ofFrac 2 4 == Dec.ofFrac 1 2
#guard Dec.add (Dec.ofFrac 1 2) (Dec.ofFrac 1 3) == Dec.ofFrac 5 6
#guard Dec.div (Dec.ofNat 1) (Dec.ofNat 0) == none
#guard Dec.idiv (Dec.ofNat 10) (Dec.ofNat 3) == some (Dec.ofNat 3)
#guard Dec.idiv (Dec.ofNat 7) (Dec.ofNat 2) == some (Dec.ofNat 4)
#guard Dec.idiv (Dec.ofNat 5) (Dec.ofNat 2) == some (Dec.ofNat 2)
#guard Dec.idiv (Dec.ofInt (-7)) (Dec.ofNat 2) == some (Dec.ofInt (-4))
#guard Dec.idiv (Dec.ofInt (-5)) (Dec.ofNat 2) == some (Dec.ofInt (-2))
#guard Dec.percent (Dec.ofNat 50) == Dec.ofFrac 1 2
#guard Dec.roundTo (Dec.ofFrac 1234 1000) 2 == Dec.ofFrac 123 100
#guard Dec.cmp (Dec.ofNat 1) (Dec.ofNat 2) == Ordering.lt
-- overflow bound
#guard (Dec.checked (Dec.ofNat Dec.maxAbs)).toOption == some (Dec.ofNat Dec.maxAbs)
#guard (Dec.checked (Dec.ofNat (Dec.maxAbs + 1))).toOption == none
-- program measures
#guard (Program.expr (.num 1)).size == 1
#guard (Program.block [.ret (.num 1)]).size == 3
