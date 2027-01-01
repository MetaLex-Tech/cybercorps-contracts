import Std

/-! Successful PaymentAgreementFinalizer payouts. Naturals stand for token base
    units, basis points and opaque addresses. The model checks multiplication
    before division and bypasses it on the three zero-fee branches. -/
namespace Cyber.Fees

structure Terms where
  amount : Nat
  bps : Nat
  ceiling : Nat
  recipient : Nat
  platform : Nat

abbrev Payout := Nat × Nat -- (recipient net, platform fee)
def limit : Nat := 2 ^ 256

-- Preconditions assumed here, not a proof that the caller enforces them.
def Valid (t : Terms) : Prop :=
  0 < t.amount ∧ t.amount < limit ∧ t.bps ≤ t.ceiling ∧ t.ceiling ≤ 1000

def exempt (t : Terms) : Prop :=
  t.bps = 0 ∨ t.platform = 0 ∨ t.recipient = t.platform

instance (t : Terms) : Decidable (exempt t) := by unfold exempt; infer_instance

def quoted (t : Terms) := t.amount * t.bps / 10000

-- None denotes checked arithmetic revert. Exemptions short-circuit multiplication.
def computeFee (t : Terms) : Option Payout :=
  if exempt t then some (t.amount, 0)
  else if t.amount * t.bps ≥ limit then none
  else if quoted t > t.amount then none
  else some (t.amount - quoted t, quoted t)

-- Mathematical inequalities from INV-2 on a successful payout.
def inv2 (t : Terms) (p : Payout) : Prop :=
  p.1 + p.2 = t.amount ∧ p.2 ≤ quoted t ∧
  t.bps ≤ t.ceiling ∧ t.ceiling ≤ 1000 ∧
  ((t.bps = 0 ∨ t.recipient = t.platform) → p = (t.amount, 0))

theorem cap (t : Terms) (v : Valid t) : quoted t ≤ t.amount / 10 := by
  have hb : t.bps ≤ 1000 := Nat.le_trans v.2.2.1 v.2.2.2
  have hm := Nat.mul_le_mul_left t.amount hb
  unfold quoted
  omega

theorem success (t : Terms) (v : Valid t) :
    (∃ p, computeFee t = some p) ↔ exempt t ∨ t.amount * t.bps < limit := by
  have hq := cap t v
  have hs : ¬ quoted t > t.amount := by omega
  unfold computeFee
  by_cases e : exempt t
  · simp [e]
  · simp [e, hs, Nat.not_le]

theorem payout (t : Terms) (v : Valid t) (p : Payout) (h : computeFee t = some p) :
    inv2 t p ∧ p.2 ≤ t.amount / 10 ∧ p.2 = (if exempt t then 0 else quoted t) := by
  have hq := cap t v
  have hs : ¬ quoted t > t.amount := by omega
  by_cases e : exempt t
  · simp [computeFee, e] at h
    subst p
    simp [inv2, e, v.2.2.1, v.2.2.2]
  · have hm := (success t v).mp ⟨p, h⟩
    have hn : ¬ t.amount * t.bps ≥ limit := Nat.not_le.mpr (hm.resolve_left e)
    simp [computeFee, e, hn, hs] at h
    subst p
    have hw : ¬ (t.bps = 0 ∨ t.recipient = t.platform) :=
      fun h' => e (h'.elim Or.inl (fun he => Or.inr (Or.inr he)))
    simp [inv2, e, v.2.2.1, v.2.2.2, hw, hq, Nat.sub_add_cancel (by omega : quoted t ≤ t.amount)]

-- A different policy meets the same written rule for every valid input.
def waiveAll (t : Terms) : Payout := (t.amount, 0)

theorem waiver_satisfies (t : Terms) (v : Valid t) : inv2 t (waiveAll t) := by
  simp [inv2, waiveAll, v.2.2.1, v.2.2.2]

def exampleTerms : Terms := ⟨10000, 100, 100, 1, 2⟩

theorem different_payouts :
    ∃ t a b, Valid t ∧ computeFee t = some a ∧ waiveAll t = b ∧
             inv2 t a ∧ inv2 t b ∧ a ≠ b := by
  have hv : Valid exampleTerms := by unfold Valid exampleTerms limit; decide
  have ha : computeFee exampleTerms = some (9900, 100) := by decide
  exact ⟨exampleTerms, (9900, 100), (10000, 0), hv, ha, rfl,
    (payout _ hv _ ha).1, waiver_satisfies _ hv, by decide⟩

-- Replacing the upper bound with the exact fee fixes uniqueness of the split.
def exactSplit (t : Terms) (p : Payout) : Prop :=
  p.1 + p.2 = t.amount ∧ p.2 = (if exempt t then 0 else quoted t)

theorem unique (t : Terms) (a b : Payout) (ha : exactSplit t a) (hb : exactSplit t b) :
    a = b := by
  have hf := ha.2.trans hb.2.symm
  exact Prod.ext (by have := ha.1; have := hb.1; omega) hf

theorem exact (t : Terms) (v : Valid t) (p : Payout) (h : computeFee t = some p) :
    exactSplit t p := ⟨(payout t v p h).1.1, (payout t v p h).2.2⟩

end Cyber.Fees
