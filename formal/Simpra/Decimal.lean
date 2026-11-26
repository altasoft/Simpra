/-!
Exact rational numbers standing in for .NET `decimal`.
Invariant (maintained by every smart constructor, `Dec.ofFrac` in particular):
`den > 0` and `Nat.gcd num.natAbs den = 1`. Values must be built with
`Dec.ofFrac`/`Dec.ofInt`/`Dec.ofNat` so that structural equality is rational equality.
-/
namespace Simpra

/-- Runtime errors raised by arithmetic. -/
inductive Err where
  | overflow
  | divByZero
  deriving DecidableEq, Repr

structure Dec where
  num : Int
  den : Nat
  deriving DecidableEq, BEq, Repr

namespace Dec

/-- Largest magnitude representable by .NET `decimal`. -/
def maxAbs : Nat := 79228162514264337593543950335

/-- Normalizing constructor; a zero denominator yields 0 (callers guard against it). -/
def ofFrac (n : Int) (d : Nat) : Dec :=
  if d = 0 then ⟨0, 1⟩
  else
    let g := Nat.gcd n.natAbs d
    ⟨n / (g : Int), d / g⟩

def ofInt (n : Int) : Dec := ⟨n, 1⟩
def ofNat (n : Nat) : Dec := ⟨(n : Int), 1⟩

instance : OfNat Dec n := ⟨Dec.ofNat n⟩
instance : Inhabited Dec := ⟨Dec.ofNat 0⟩

def zero : Dec := ofNat 0
def isZero (a : Dec) : Bool := a.num == 0

def add (a b : Dec) : Dec := ofFrac (a.num * b.den + b.num * a.den) (a.den * b.den)
def neg (a : Dec) : Dec := ⟨-a.num, a.den⟩
def sub (a b : Dec) : Dec := add a (neg b)
def mul (a b : Dec) : Dec := ofFrac (a.num * b.num) (a.den * b.den)

/-- Exact division; `none` on a zero divisor. -/
def div (a b : Dec) : Option Dec :=
  if b.num == 0 then none
  else
    let n := a.num * (b.den : Int)
    let d := a.den * b.num.natAbs
    some (ofFrac (if b.num < 0 then -n else n) d)

/-- Integer division `//`: quotient truncated toward zero; `none` on a zero divisor. -/
def idiv (a b : Dec) : Option Dec :=
  match div a b with
  | none => none
  | some q => some (ofInt (q.num.tdiv (q.den : Int)))

/-- Postfix percent: `x% = x / 100`. -/
def percent (a : Dec) : Dec := mul a (ofFrac 1 100)

def abs (a : Dec) : Dec := ⟨(a.num.natAbs : Int), a.den⟩

def cmp (a b : Dec) : Ordering :=
  compare (a.num * (b.den : Int)) (b.num * (a.den : Int))

def min (a b : Dec) : Dec := if cmp a b == .gt then b else a
def max (a b : Dec) : Dec := if cmp a b == .lt then b else a

/-- Banker's rounding to an integer (round half to even), as .NET `Math.Round(decimal)`. -/
def round (a : Dec) : Dec :=
  let d : Int := a.den
  let fl := a.num / d            -- floor division (denominator is positive)
  let r2 := 2 * (a.num - fl * d) -- twice the fractional remainder, scaled by den
  if r2 < d then ofInt fl
  else if r2 > d then ofInt (fl + 1)
  else if fl % 2 == 0 then ofInt fl else ofInt (fl + 1)

/-- Round to `n` decimal places (banker's rounding). -/
def roundTo (a : Dec) (n : Nat) : Dec :=
  let s := ofNat (10 ^ n)
  mul (round (mul a s)) (ofFrac 1 (10 ^ n))

/-- Overflow check against the `decimal` range. -/
def checked (a : Dec) : Except Err Dec :=
  if a.num.natAbs ≤ maxAbs * a.den then .ok a else .error .overflow

end Dec
end Simpra
