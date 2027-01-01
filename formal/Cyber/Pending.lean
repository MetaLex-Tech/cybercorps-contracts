import Std

/-! INV-7. At a transaction boundary, project the pending prefix to its allocated
    and signed addresses. The registry supplies one signature per distinct
    address (positive block timestamps). Zero slots do not occur in allocated.
    The payer paths leave Pending, so they are absent from this prefix. -/
namespace Cyber.Pending

private theorem count {xs ys : List Nat} (nd : xs.Nodup) (sub : xs ⊆ ys) :
    xs.length ≤ ys.length := by
  induction xs generalizing ys with
  | nil => simp
  | cons a xs ih =>
    obtain ⟨fresh, tail⟩ := List.nodup_cons.mp nd
    obtain ⟨inY, inside⟩ := List.cons_subset.mp sub
    have small : xs ⊆ ys.erase a := by
      intro b hb
      have ne : b ≠ a := fun e => fresh (e ▸ hb)
      simpa [ne, Ne.symm ne] using (inside hb : b ∈ ys)
    have h := ih tail small
    rw [List.length_erase_of_mem inY] at h
    have := List.length_pos_of_mem inY
    simp only [List.length_cons]
    omega

-- An open payer is none. A named payer has an allocated slot from the start.
inductive Prefix (n : Nat) (payer : Option Nat) : List Nat → List Nat → Prop
  | propose (xs : List Nat) (fit : xs.length ≤ n)
      (reserved : payer = none → xs.length < n)
      (named : ∀ p, payer = some p → p ∈ xs) : Prefix n payer xs []
  | sign {xs signed : List Nat} (prev : Prefix n payer xs signed)
      (who : Nat) (member : who ∈ xs) (fresh : who ∉ signed)
      (other : payer ≠ some who) : Prefix n payer xs (who :: signed)
  | fill {xs signed : List Nat} (prev : Prefix n payer xs signed)
      (who : Nat) (newParty : who ∉ xs) (vacant : xs.length < n)
      (reserve : payer = none → 1 < n - xs.length) :
      Prefix n payer (who :: xs) (who :: signed)

theorem reserved {n payer xs signed} (h : Prefix n payer xs signed) :
    signed.Nodup ∧ signed ⊆ xs ∧ xs.length ≤ n ∧
    (payer = none → xs.length < n) ∧ (∀ p, payer = some p → p ∈ xs ∧ p ∉ signed) := by
  induction h with
  | propose xs fit openSlot named => simp [fit]; exact ⟨openSlot, named⟩
  | sign prev who member fresh other ih =>
    obtain ⟨nd, sub, fit, gap, missing⟩ := ih
    refine ⟨List.nodup_cons.mpr ⟨fresh, nd⟩, List.cons_subset.mpr ⟨member, sub⟩, fit, gap, ?_⟩
    intro p hp
    have diff : p ≠ who := fun eq => other (eq ▸ hp)
    exact ⟨(missing p hp).1, by simp [diff, (missing p hp).2]⟩
  | fill prev who newParty vacant reserve ih =>
    obtain ⟨nd, sub, _, _, missing⟩ := ih
    refine ⟨List.nodup_cons.mpr ⟨fun h => newParty (sub h), nd⟩, ?_, vacant, ?_, ?_⟩
    · intro x hx
      exact List.mem_cons.mpr ((List.mem_cons.mp hx).imp_right fun h => sub h)
    · intro openPayer
      have := reserve openPayer
      simp only [List.length_cons]
      omega
    · intro p hp
      obtain ⟨inside, absent⟩ := missing p hp
      have diff : p ≠ who := fun eq => newParty (eq ▸ inside)
      simp [inside, absent, diff]

theorem notFull {n payer xs signed} (h : Prefix n payer xs signed) :
    signed.length < n := by
  obtain ⟨nd, sub, fit, gap, missing⟩ := reserved h
  cases payer with
  | none => exact Nat.lt_of_le_of_lt (count nd sub) (gap rfl)
  | some p =>
    obtain ⟨inside, absent⟩ := missing p rfl
    have bound := count (List.nodup_cons.mpr ⟨absent, nd⟩) (List.cons_subset.mpr ⟨inside, sub⟩)
    exact Nat.le_trans bound fit

-- Wallet checks are external inputs, separate from the registry's signature.
def canPay (direct sameCaller payerAuthorization : Bool) (deadline now : Nat) :=
  if direct then sameCaller else payerAuthorization && decide (0 < deadline ∧ now ≤ deadline)

theorem payerRequired (direct : Bool) (deadline now : Nat) :
    canPay direct false false deadline now = false := by
  cases direct <;> rfl

end Cyber.Pending
