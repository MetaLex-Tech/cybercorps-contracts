import Cyber.Fees

/-! Semantics for the small fragment used by computeFee. Test operands
    cannot revert. Assignments use checked uint256 arithmetic and floor
    division. A failure has no return values. ABI types are checked during
    extraction. The input fields are interpreted as unsigned ABI values. -/
namespace Cyber.Checked

inductive Arg where
  | amount | bps | recipient | platform | fee | literal (value : Nat)

inductive Test where
  | eq (l r : Arg)
  | either (l r : Test)

inductive Expr where
  | arg (a : Arg)
  | mul (l r : Expr)
  | sub (l r : Expr)
  | div (l r : Expr)

structure Program where
  guard : Test
  earlyNet : Arg
  earlyFee : Arg
  fee : Expr
  net : Expr

def read (t : Fees.Terms) (fee : Nat) : Arg → Nat
  | .amount => t.amount
  | .bps => t.bps
  | .recipient => t.recipient
  | .platform => t.platform
  | .fee => fee
  | .literal n => n

def test (t : Fees.Terms) : Test → Bool
  | .eq x y => decide (read t 0 x = read t 0 y)
  | .either l r => test t l || test t r

def eval (t : Fees.Terms) (fee : Nat) : Expr → Option Nat
  | .arg a => some (read t fee a)
  | .mul l r => do
    let x ← eval t fee l
    let y ← eval t fee r
    if x * y < 2 ^ 256 then some (x * y) else none
  | .sub l r => do
    let x ← eval t fee l
    let y ← eval t fee r
    if x < y then none else some (x-y)
  | .div l r => do
    let x ← eval t fee l
    let y ← eval t fee r
    if y = 0 then none else some (x / y)

def run (p : Program) (t : Fees.Terms) : Option Fees.Payout :=
  if test t p.guard then some (read t 0 p.earlyNet, read t 0 p.earlyFee)
  else do
    let f ← eval t 0 p.fee
    let n ← eval t f p.net
    some (n, f)

end Cyber.Checked
