import Std

/-! One initialized LedgerEntryToken lot at successful call boundaries.
    Custody is ERC-721 ownership. Registration is the printer's owner field.
    This model starts after mint, with endorsementRequired true. External
    permission checks and hook results are inputs. The register records the
    latest endorsee first, so head? corresponds to the last Solidity entry. -/
namespace Cyber.Certificate

structure Lot where
  custody : Nat
  owner : Nat
  units : Nat
  reserved : Nat := 0
  endorsements : List Nat := []
  floor : Nat := 0
  voided : Bool := false
  deriving DecidableEq

structure Policy where
  global : Bool
  token : Bool
  manager : Bool
  globalHook : Bool
  tokenHook : Bool
  deriving DecidableEq

def pass (p : Policy) : Bool :=
  (p.global || p.token || p.manager) && p.globalHook && p.tokenHook

def registrable (b : Lot) (p : Policy) : Bool :=
  b.owner == 0 || (!b.voided && pass p)

def freshFor (b : Lot) (recipient : Nat) : Bool :=
  decide (b.endorsements.length > b.floor) && b.endorsements.head? == some recipient

def register (b : Lot) (recipient : Nat) : Lot :=
  if b.owner = recipient then b
  else {b with owner := recipient, floor := b.endorsements.length}

def transfer (b : Lot) (recipient : Nat) (token legal : Policy) : Option Lot :=
  if b.reserved > 0 || recipient == 0 || !pass token then none
  else if freshFor b recipient then
    if registrable b legal then some (register {b with custody := recipient} recipient)
    else none
  else some {b with custody := recipient}

theorem reservedStops (b : Lot) (r : Nat) (a z : Policy) (held : 0 < b.reserved) :
    transfer b r a z = none := by simp [transfer, held]

theorem custodyOnly {b next : Lot} {r : Nat} {a z : Policy}
    (step : transfer b r a z = some next) (no : freshFor b r = false) :
    next = {b with custody := r} := by
  simp [transfer, no] at step
  exact step.2.symm

theorem ownershipChange {b next : Lot} {r : Nat} {a z : Policy}
    (step : transfer b r a z = some next) (change : next.owner ≠ b.owner) :
    next.owner = r ∧ next.custody = r ∧ b.reserved = 0 ∧
    pass a ∧ registrable b z ∧ b.endorsements.length > b.floor ∧
    b.endorsements.head? = some r ∧ next.floor = next.endorsements.length := by
  unfold transfer at step
  split at step
  · contradiction
  next h =>
    split at step
    · next yes =>
      split at step
      · next allowed =>
        simp [register] at step
        split at step
        · subst next
          exact False.elim (change rfl)
        · subst next
          simp [freshFor] at yes
          simp at h
          exact ⟨rfl, rfl, by omega, h.2, allowed, yes.1, yes.2, rfl⟩
      · contradiction
    · simp at step
      subst next
      exact False.elim (change rfl)

theorem cannotReuse {b next : Lot} {r : Nat} {a z : Policy}
    (step : transfer b r a z = some next) (change : next.owner ≠ b.owner) (to : Nat) :
    freshFor next to = false := by
  have h := (ownershipChange step change).2.2.2.2.2.2.2
  simp [freshFor, h]

theorem voidRefuses {b : Lot} (r : Nat) (a z : Policy)
    (v : b.voided) (owner : b.owner ≠ 0) (matchLast : freshFor b r) :
    transfer b r a z = none := by
  simp [transfer, registrable, owner, v, matchLast]

-- The proposed equality custody = owner would rule
-- out ordinary custody changes that leave the registered owner untouched.
theorem distinct :
    let p := Policy.mk true false false true true
    let b : Lot := {custody := 3, owner := 3, units := 1}
    transfer b 4 p p = some {b with custody := 4} ∧ 4 ≠ b.owner := by decide

def Sound (b : Lot) := b.reserved ≤ b.units ∧ b.floor ≤ b.endorsements.length

inductive Reach : Lot → Prop
  | mint (c o n : Nat) : Reach {custody := c, owner := o, units := n}
  | increase {b} (old : Reach b) (u : Nat) (fit : b.reserved + u ≤ b.units) :
      Reach {b with reserved := b.reserved + u}
  | decrease {b} (old : Reach b) (u : Nat) (fit : u ≤ b.reserved) :
      Reach {b with reserved := b.reserved - u}
  | edit {b} (old : Reach b) (u : Nat) (backed : b.reserved ≤ u) : Reach {b with units := u}
  | status {b} (old : Reach b) (v : Bool) : Reach {b with voided := v}
  | endorse {b} (old : Reach b) (r : Nat) : Reach {b with endorsements := r :: b.endorsements}
  | assign {b} (old : Reach b) (r u : Nat) (z : Policy) (free : b.reserved = 0)
      (allowed : registrable b z) : Reach (register {b with units := u} r)
  | move {b next} (old : Reach b) (r : Nat) (a z : Policy) (ok : transfer b r a z = some next) :
      Reach next

private theorem registered {b : Lot} (h : Sound b) (r : Nat) : Sound (register b r) := by
  unfold register
  split
  · exact h
  · exact ⟨h.1, Nat.le_refl _⟩

theorem sound {b} (trace : Reach b) : Sound b := by
  induction trace with
  | mint => simp [Sound]
  | increase _ _ fit ih => exact ⟨fit, ih.2⟩
  | decrease _ _ _ ih => exact ⟨Nat.le_trans (Nat.sub_le _ _) ih.1, ih.2⟩
  | edit _ _ backed ih => exact ⟨backed, ih.2⟩
  | status _ _ ih => exact ih
  | endorse _ _ ih => exact ⟨ih.1, Nat.le_succ_of_le ih.2⟩
  | assign _ _ _ _ free _ ih =>
    apply registered
    exact ⟨by simp [free], ih.2⟩
  | move _ _ _ _ ok ih =>
    unfold transfer at ok
    split at ok
    · contradiction
    · split at ok
      · split at ok
        · cases ok
          apply registered
          exact ih
        · contradiction
      · cases ok
        exact ih

end Cyber.Certificate
