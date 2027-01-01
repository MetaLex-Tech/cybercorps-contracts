import Std

/-! KillSwitchCondition. The same gate logic serves the global switch and
    each settlement. Both administrator addresses are shared across gates.
    "Current" refers to address equality at confirmation, including rotation. -/
namespace Cyber.Switch

structure Admins where
  left : Nat
  right : Nat
  deriving DecidableEq

def distinct (a : Admins) : Prop := a.left ≠ 0 ∧ a.right ≠ 0 ∧ a.left ≠ a.right
def authorized (a : Admins) (x : Nat) : Bool := x == a.left || x == a.right

def rotate (a : Admins) (caller replacement : Nat) : Option Admins :=
  if !authorized a caller || replacement == 0 || authorized a replacement then none
  else if caller == a.left then some ⟨replacement, a.right⟩
  else some ⟨a.left, replacement⟩

theorem rotation {a b : Admins} {x y : Nat} (valid : distinct a)
    (ok : rotate a x y = some b) : distinct b ∧ authorized b x = false ∧ authorized b y := by
  unfold rotate at ok
  split at ok
  · contradiction
  next allowed =>
    simp [authorized] at allowed
    unfold distinct at valid
    split at ok <;> cases ok <;> simp [distinct, authorized] at * <;> omega

structure Gate where
  killed : Bool
  proposer : Nat
  deriving DecidableEq

def clear : Gate := ⟨false, 0⟩
def raised : Gate := ⟨true, 0⟩

inductive Action where | raise | propose | confirm
  deriving DecidableEq

def run (a : Admins) (g : Gate) (caller : Nat) (action : Action) : Option Gate :=
  if !authorized a caller then none else
  match action with
  | .raise => if g.killed then none else some raised
  | .propose => if g.killed then some ⟨true, caller⟩ else none
  | .confirm =>
    if !g.killed || g.proposer == 0 || !authorized a g.proposer || caller == g.proposer
    then none else some clear

theorem lowering (a : Admins) (g : Gate) (x : Nat) :
    run a g x .confirm = some clear ↔ authorized a x ∧ g.killed ∧
      g.proposer ≠ 0 ∧ authorized a g.proposer ∧ x ≠ g.proposer := by
  simp [run, and_assoc]

theorem both {a : Admins} {g : Gate} {x : Nat} (ok : run a g x .confirm = some clear) :
    (x = a.left ∧ g.proposer = a.right) ∨ (x = a.right ∧ g.proposer = a.left) := by
  have h := (lowering _ _ _).mp ok
  simp [authorized] at h
  omega

theorem stale {a b : Admins} {g : Gate} {y : Nat} (valid : distinct a)
    (rotated : rotate a g.proposer y = some b) (x : Nat) : run b g x .confirm = none := by
  simp [run, (rotation valid rotated).2.1]

theorem twoSteps (a : Admins) (x : Nat) (op : Action) : run a raised x op ≠ some clear := by
  cases op <;> simp [run, clear, raised]

-- An inactive gate cannot carry a proposal through a raise/clear cycle.
inductive Reach : Admins → Gate → Prop
  | start {a} (init : distinct a) : Reach a clear
  | rotationStep {a b g} (prev : Reach a g) (x y : Nat) (ok : rotate a x y = some b) : Reach b g
  | change {a g h} (prev : Reach a g) (x : Nat) (op : Action) (ok : run a g x op = some h) :
      Reach a h

theorem sound {a g} (reachable : Reach a g) : distinct a ∧ (g.killed = false → g.proposer = 0) := by
  induction reachable with
  | start init => exact ⟨init, fun _ => rfl⟩
  | rotationStep _ _ _ ok ih => exact ⟨(rotation ih.1 ok).1, ih.2⟩
  | change _ x op ok ih =>
    refine ⟨ih.1, ?_⟩
    cases op <;> simp [run] at ok <;> obtain ⟨_, _, rfl⟩ := ok <;> simp [clear, raised]

def permits (globalGate localGate : Gate) := !globalGate.killed && !localGate.killed

theorem permitsIff (g l : Gate) :
    permits g l = true ↔ g.killed = false ∧ l.killed = false := by simp [permits]

end Cyber.Switch
