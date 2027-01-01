import Cyber.Index

/-! Semantics of unsigned vault and secondary fill arithmetic.
    A failed check returns none. Math.log2 and Math.mulDiv are primitives
    with their mathematical specifications, including the mulDiv fit check.
    The arguments supplied to extracted functions are uint256 inputs. -/
namespace Cyber.Word
open Index

abbrev W := Option Nat
abbrev B := Option Bool

def bounded (n : Nat) : W := if n < limit then some n else none
def add (x y : W) : W := do bounded ((← x) + (← y))
def sub (x y : W) : W := do
  let a ← x
  let b ← y
  if a < b then none else some (a - b)
def mulW (x y : W) : W := do bounded ((← x) * (← y))
def divW (x y : W) : W := do
  let a ← x
  let b ← y
  if b = 0 then none else some (a / b)
def ltW (x y : W) : B := do return decide ((← x) < (← y))
def shl (x y : W) : W := do
  let a ← x
  let b ← y
  return if b ≥ 256 then 0 else (a <<< b) % limit
def shr (x y : W) : W := do return (← x) >>> (← y)
def band (x y : W) : W := do return (← x) &&& (← y)
def log2 (x : W) : W := do return (← x).log2
def mulDiv (x y z : W) : W := do
  let a ← x
  let b ← y
  let c ← z
  if c = 0 then none else bounded (a * b / c)
def mulMod (x y z : W) : W := do
  let a ← x
  let b ← y
  let c ← z
  if c = 0 then none else some (a * b % c)

def eq (x y : W) : B := do return (← x) == (← y)
def ne (x y : W) : B := do return (← x) != (← y)
def gt (x y : W) : B := do return decide ((← x) > (← y))
def ge (x y : W) : B := do return decide ((← x) ≥ (← y))
def both (x y : B) : B := do if ← x then y else some false
def either (x y : B) : B := do if ← x then some true else y
def select (t : B) (yes no : W) : W := do if ← t then yes else no

end Cyber.Word
