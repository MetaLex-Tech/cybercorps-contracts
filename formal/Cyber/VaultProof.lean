import Cyber.VaultMath
import Cyber.Vault

/-! Equivalence for the terms extracted from the compiler AST. Assumes
    unsigned inputs, the specified OpenZeppelin primitives and faithful
    extraction. Proves intermediate fit and the checked failure branches. -/
namespace Cyber.Word
open Index

private theorem shlFits {x n : Nat} (fit : x <<< n < limit) :
    shl (some x) (some n) = some (x <<< n) := by
  by_cases z : x = 0
  · simp [shl, z]
  have small : n < 256 := by
    apply Nat.lt_of_not_ge
    intro h
    have h1 : limit ≤ 2 ^ n := Nat.pow_le_pow_right (by decide) (by omega)
    rw [Nat.shiftLeft_eq] at fit
    exact Nat.not_le_of_gt fit (Nat.le_trans h1 (Nat.le_mul_of_pos_left _ (Nat.pos_of_ne_zero z)))
  simp [shl, Nat.not_le.mpr small, Nat.mod_eq_of_lt fit]

private theorem shiftStep (r p : Nat) (hr : 0 < r) (hp : r ≤ p) :
    (do
      let v ← sub (log2 (some p)) (log2 (some r))
      select (ne (some v) (some 0)) (sub (some v) (some 1)) (some v)) = some (shift r p) := by
  have le : r.log2 ≤ p.log2 := Nat.le_of_lt_succ
    ((Nat.log2_lt (Nat.ne_of_gt hr)).mpr (Nat.lt_of_le_of_lt hp Nat.lt_log2_self))
  by_cases z : p.log2 - r.log2 = 0
  · simp [log2, select, ne, sub, shift, Nat.not_lt.mpr le, z]
  · simp [log2, select, ne, sub, shift, Nat.not_lt.mpr le, z]

private theorem addTwice (s a b : Nat) :
    add (add (some s) (some a)) (some b) = bounded (s + a + b) := by
  by_cases h : s + a < limit
  · simp [add, bounded, h]
  · have h' : ¬ s + a + b < limit := by omega
    simp [add, bounded, h, h']

theorem reduceChecked (m s r p : Nat) (hm : Normal m) (hr : 0 < r) (hp : r ≤ p) (fit : p < limit) :
    reduce m s r p =
    if (Index.reduce m s r p).2 < limit then some (Index.reduce m s r p) else none := by
  let k := shift r p
  let q := m * (r <<< k) / p
  let n := 255 - q.log2
  have sh : shl (some r) (some k) = some (r <<< k) := shlFits
    (by rw [Nat.shiftLeft_eq]; exact Nat.lt_of_le_of_lt (shifted r p hr hp).1 fit)
  have qp : 0 < q := Nat.lt_of_lt_of_le (by decide : 0 < 2 ^ 253) (quotientRange m r p hm hr hp).1
  have qf : q < limit := Nat.lt_of_le_of_lt (quotientRange m r p hm hr hp).2 hm.2
  have log : ¬ 255 < q.log2 := Nat.not_lt.mpr (Nat.le_of_lt_succ ((Nat.log2_lt (Nat.ne_of_gt qp)).mpr qf))
  have norm : q <<< n < limit := (normalized m s r p hm hr hp).1.2
  have div : mulDiv (some m) (some (r <<< k)) (some p) = some q := by
    have nz : p ≠ 0 := by omega
    simp [mulDiv, nz, bounded, show m * (r <<< k) / p < limit from qf, q]
  have dec : sub (some 255) (log2 (some q)) = some n := by
    simp [sub, log2, log, n]
  have shiftResult := shiftStep r p hr hp
  unfold reduce
  rw [← bind_assoc, shiftResult]
  simp only [Option.bind_eq_bind, Option.bind_some, show shift r p = k from rfl, sh, div, dec, shlFits norm, addTwice]
  change (bounded (s + k + n)).bind (fun x => some (q <<< n, x)) =
    if s + k + n < limit then some (q <<< n, s + k + n) else none
  unfold bounded
  split <;> rfl

private theorem carryStep (a c s : Nat) (ha : a < limit) (hc : Normal c) (hs : Normal s) :
    let half := a >>> 1
    let q := half * c / s
    select (both (ne (band (some a) (some 1)) (some 0))
      (ge (mulMod (some half) (some c) (some s)) (sub (some s) (shr (some c) (some 1)))))
        (add (some q) (some 1)) (some q) = some (a * c / (s * 2)) := by
  have nz : s ≠ 0 := by unfold Normal one at hs; omega
  have fit := carryFits a c s ha hc hs
  have halfBound : ¬ s < c >>> 1 := by
    rw [Nat.shiftRight_eq_div_pow]
    unfold Normal one limit at hc hs
    omega
  have formula := exactBalance a c s 1 ha hc hs
  by_cases zero : a = 0
  · simp [zero, select, both, band, ne]
  simp [Index.balance, zero, Nat.div_div_eq_div_mul] at formula
  simp [both, ne, band, ge, mulMod, nz, sub, shr, halfBound, select, add, bounded]
  split at formula <;> simp_all
  split <;> simp_all [Nat.not_le.mpr]

theorem balanceChecked (a c s d : Nat) (ha : a < limit) (hc : Normal c) (hs : Normal s) :
    balance a c s d = bounded (Index.balance a c s d) := by
  have nz : s ≠ 0 := by unfold Normal one at hs; omega
  by_cases zero : a = 0
  · simp [zero, balance, either, eq, bounded, Index.balance, limit]
  by_cases big : d > 256
  · simp [balance, eq, gt, either, zero, big, bounded, Index.balance, limit]
  by_cases noShift : d = 0
  · simp [balance, either, eq, gt, zero, noShift, mulDiv, nz, Index.balance]
  have halfBound : (a >>> 1) * c / s < limit := by
    have h : (a >>> 1) * c / s ≤ a * c / (s * 2) := by
      rw [Nat.shiftRight_eq_div_pow, Nat.pow_one, Nat.mul_comm s, ← Nat.div_div_eq_div_mul]
      exact Nat.div_le_div_right ((Nat.le_div_iff_mul_le (by decide : 0 < 2)).mpr
        (by rw [Nat.mul_right_comm]; exact Nat.mul_le_mul_right _ (Nat.div_mul_le_self _ _)))
    exact Nat.lt_of_le_of_lt h (carryFits a c s ha hc hs)
  have div : mulDiv (some (a >>> 1)) (some c) (some s) = some ((a >>> 1) * c / s) := by
    simp [mulDiv, nz, bounded, halfBound]
  have sh : shr (some a) (some 1) = some (a >>> 1) := rfl
  have minus : sub (some d) (some 1) = some (d - 1) := by
    simp [sub, noShift]
  have h : (a * c / (s * 2)) >>> (d - 1) < limit :=
    Nat.lt_of_le_of_lt (Nat.shiftRight_le _ _) (carryFits a c s ha hc hs)
  rw [exactBalance a c s d ha hc hs]
  have final : a * c / s / 2 ^ d = (a * c / (s * 2)) >>> (d - 1) := by
    rw [Nat.shiftRight_eq_div_pow, Nat.div_div_eq_div_mul, Nat.div_div_eq_div_mul,
      Nat.mul_assoc, ← Nat.pow_succ', show (d - 1).succ = d by omega]
  rw [final, show bounded _ = some _ from if_pos h]
  simp [balance, either, eq, gt, zero, big, noShift, sh, div, carryStep a c s ha hc hs, minus]
  rfl

theorem claimChecked {p} (reach : Vault.Reach p) (e : Vault.Position) (mem : e ∈ p.rows) :
    balance e.units p.index e.snapshot (p.scale - e.scale) =
      some (Vault.claim p.index p.scale e) := by
  obtain ⟨le, fit⟩ := Vault.claimFits reach e mem
  have h := Vault.sound reach
  rw [balanceChecked _ _ _ _ fit h.1 (h.2.1 e mem).2.1]
  exact if_pos (Nat.lt_of_le_of_lt le fit)

end Cyber.Word
