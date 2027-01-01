import Cyber.Trade
import Cyber.Escrow

/-! A DealManager primary escrow has one fee-bearing ERC-20 payment.
    It uses a live rate at completion. Model one creation with a fresh ID,
    sequential successful transactions, stable registry identity, exact token
    debits and no callbacks into the same escrow. Collection and closing can
    occur consecutively within the same transaction. -/
namespace Cyber.Primary

structure Rates where
  base : Nat
  overrides : Nat → Option Nat

def current (r : Rates) (caller : Nat) : Nat := (r.overrides caller).getD r.base

def set (r : Rates) (caller : Nat) (opt : Option Nat) : Rates :=
  {r with overrides := fun x => if x = caller then opt else r.overrides x}

inductive Configured : Rates → Prop
  | init : Configured ⟨0, fun _ => none⟩
  | base {r} (prev : Configured r) (n : Nat) (cap : n ≤ 10000) :
      Configured {r with base := n}
  | write {r} (prev : Configured r) (x n : Nat) (cap : n ≤ 10000) (enabled : Bool) :
      Configured (set r x (if enabled then some n else none))

theorem bounded {r} (h : Configured r) :
    r.base ≤ 10000 ∧ ∀ x, current r x ≤ 10000 := by
  induction h with
  | init => simp [current]
  | @base r _ n cap ih =>
    refine ⟨cap, fun x => ?_⟩
    have old := ih.2 x
    cases e : r.overrides x <;> simp [current, e] at old ⊢ <;> assumption
  | write _ x n cap enabled ih =>
    refine ⟨ih.1, fun y => ?_⟩
    by_cases eq : y = x
    · cases enabled <;> simp [eq, current, set, cap, ih.1]
    · simpa [current, set, eq] using ih.2 y

theorem zeroOverride (r : Rates) (x : Nat) :
    current (set r x (some 0)) x = 0 ∧ current (set r x none) x = r.base := by
  simp [current, set]

open Escrow
structure Book where
  phase : Status := .pending
  collections : Nat := 0
  balance : Nat := 0
  returned : Nat := 0
  net : Nat := 0
  platform : Nat := 0

inductive Reach (face : Nat) : Book → Prop
  | start : Reach face {}
  | collect {b} (h : Reach face b) (p : b.phase = .pending) (before after : Nat)
      (receipt : exactPull before after face) :
      Reach face {b with
        phase := .paid
        collections := b.collections + 1
        balance := b.balance + (after - before)}
  | close {b} (h : Reach face b) (paid : b.phase = .paid) (rates : Rates)
      (source : Configured rates) (caller : Nat) :
      Reach face {b with
        phase := .finalized
        balance := b.balance - face
        net := b.net + (face - Trade.fee face (current rates caller))
        platform := b.platform + Trade.fee face (current rates caller)}
  | refund {b} (h : Reach face b) (paid : b.phase = .paid) :
      Reach face {b with phase := .voided, balance := b.balance - face, returned := b.returned + face}
  | cancel {b} (h : Reach face b) (p : b.phase = .pending) :
      Reach face {b with phase := .voided}

def Sound (face : Nat) (b : Book) : Prop :=
  match b.phase with
  | .pending => b.collections = 0 ∧ b.balance = 0 ∧ b.returned = 0 ∧ b.net + b.platform = 0
  | .paid => b.collections = 1 ∧ b.balance = face ∧ b.returned = 0 ∧ b.net + b.platform = 0
  | .finalized => b.collections = 1 ∧ b.balance = 0 ∧ b.returned = 0 ∧ b.net + b.platform = face
  | .voided => b.collections ≤ 1 ∧ b.balance = 0 ∧ b.returned = b.collections * face ∧
      b.net + b.platform = 0

theorem sound {face b} (r : Reach face b) : Sound face b := by
  induction r with
  | start => simp [Sound]
  | collect _ p x y receipt ih =>
    have := (pullIff _ _ _).mp receipt
    simp [Sound, p] at ih ⊢
    omega
  | close _ p rates source caller ih =>
    have cap := Trade.feeBound face _ ((bounded source).2 caller)
    simp [Sound, p] at ih ⊢
    omega
  | refund _ p ih | cancel _ p ih =>
    simp [Sound, p] at ih ⊢
    simp [ih]

theorem conservation {face b} (r : Reach face b) :
    b.collections ≤ 1 ∧ b.balance + b.returned + b.net + b.platform = b.collections * face := by
  have ih := sound r
  cases e : b.phase <;> simp [Sound, e] at ih <;> simp [ih] <;> omega

end Cyber.Primary
