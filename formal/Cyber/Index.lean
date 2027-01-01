import Std

/-! ProportionalVaultMath. All quantities are natural numbers. We model
    full-precision mulDiv by product then floor division, mulmod by remainder,
    and checked addition by its successful result. Powers and shifts are exact.
    The scale addition in reduce must still fit the Solidity word. -/
namespace Cyber.Index

def one : Nat := 2 ^ 255
def limit : Nat := 2 ^ 256
def Normal (m : Nat) := one ≤ m ∧ m < limit

def balance (amount current snapshot diff : Nat) : Nat :=
  if amount = 0 ∨ diff > 256 then 0
  else if diff = 0 then amount * current / snapshot
  else
    let half := amount >>> 1
    let q := half * current / snapshot
    let carry := (amount &&& 1) ≠ 0 ∧ half * current % snapshot ≥ snapshot - (current >>> 1)
    (if carry then q + 1 else q) >>> (diff - 1)

-- The mathematical numerator may be 512 bits. Dividing the amount by two
-- first, then restoring one carry, yields the same floor as the full product.
private theorem halfFloor (a c s : Nat) (hs : 0 < s) (hc : c < 2 * s) :
    (if a % 2 ≠ 0 ∧ a / 2 * c % s ≥ s - c / 2
      then a / 2 * c / s + 1 else a / 2 * c / s) = a * c / (s * 2) := by
  have digit := Nat.mod_add_div a 2
  have rem := Nat.mod_add_div (a / 2 * c) s
  have small := Nat.mod_lt (a / 2 * c) hs
  have shape : a * c = a % 2 * c + 2 * (a / 2 * c) := by
    rw [← Nat.mul_assoc, ← Nat.add_mul, digit]
  have even : a % 2 = 0 ∨ a % 2 = 1 := by omega
  symm
  rcases even with h | h
  · rw [h, Nat.zero_mul, Nat.zero_add] at shape
    simp only [h, ne_eq, not_true_eq_false, false_and, if_false]
    apply Nat.div_eq_of_lt_le <;> rw [← Nat.mul_assoc] <;>
      simp only [Nat.add_mul, Nat.one_mul, Nat.mul_comm (a / 2 * c / s) s] <;> omega
  · rw [h, Nat.one_mul] at shape
    split <;> apply Nat.div_eq_of_lt_le <;> rw [← Nat.mul_assoc] <;>
      simp only [Nat.add_mul, Nat.one_mul, Nat.mul_comm (a / 2 * c / s) s] <;> omega

set_option exponentiation.threshold 512 in
theorem exactBalance (a c s d : Nat) (amount : a < limit) (curr : Normal c) (snap : Normal s) :
    balance a c s d = a * c / s / 2 ^ d := by
  have hs : 0 < s := Nat.lt_of_lt_of_le (by decide : 0 < one) snap.1
  have hc : c < 2 * s := by unfold Normal one limit at *; omega
  unfold balance
  by_cases z : a = 0
  · simp [z]
  by_cases big : d > 256
  · rw [if_pos (Or.inr big)]
    symm
    apply Nat.div_eq_of_lt
    apply (Nat.div_lt_iff_lt_mul hs).mpr
    have hi : a * c < limit * limit :=
      Nat.lt_of_le_of_lt (Nat.mul_le_mul_left a (Nat.le_of_lt curr.2))
        (Nat.mul_lt_mul_of_pos_right amount (by decide : 0 < limit))
    have pow : limit * limit = 2 ^ 257 * one := by
      unfold limit one
      decide
    rw [pow] at hi
    exact Nat.lt_of_lt_of_le hi (Nat.mul_le_mul (Nat.pow_le_pow_right (by decide) big) snap.1)
  rw [if_neg (by simp [z, big])]
  by_cases hd : d = 0
  · simp [hd]
  rw [if_neg hd, Nat.shiftRight_eq_div_pow, Nat.and_one_is_mod, Nat.shiftRight_eq_div_pow]
  simp only [Nat.shiftRight_eq_div_pow, Nat.pow_one]
  rw [halfFloor a c s hs hc, Nat.div_div_eq_div_mul, Nat.div_div_eq_div_mul, Nat.mul_assoc]
  rw [← Nat.pow_succ', show (d - 1).succ = d by omega]

theorem carryFits (a c s : Nat) (amt : a < limit) (curr : Normal c) (snap : Normal s) :
    a * c / (s * 2) < limit := by
  have bound : c ≤ s * 2 := by unfold Normal one limit at *; omega
  have pos : 0 < s * 2 := by unfold Normal one at snap; omega
  exact (Nat.div_lt_iff_lt_mul pos).mpr
    (Nat.lt_of_le_of_lt (Nat.mul_le_mul_left _ bound) (Nat.mul_lt_mul_of_pos_right amt pos))

def shift (r p : Nat) := p.log2 - r.log2 - 1

def reduce (m scale r p : Nat) : Nat × Nat :=
  let k := shift r p
  let q := m * (r <<< k) / p
  let n := 255 - q.log2
  (q <<< n, scale + k + n)

-- After the preliminary shift, r' is between one quarter of p and p.
theorem shifted (r p : Nat) (hr : 0 < r) (hp : r ≤ p) :
    r * 2 ^ shift r p ≤ p ∧ p < 4 * (r * 2 ^ shift r p) := by
  have lp := Nat.log2_self_le (by omega : p ≠ 0)
  have lr := Nat.log2_self_le (by omega : r ≠ 0)
  constructor
  · by_cases small : p.log2 ≤ r.log2 + 1
    · simpa [show shift r p = 0 by unfold shift; omega] using hp
    have h : r.log2 + 1 + shift r p = p.log2 := by unfold shift; omega
    have low := Nat.mul_le_mul_right (2 ^ shift r p) (Nat.le_of_lt (Nat.lt_log2_self (n := r)))
    rw [← Nat.pow_add, h] at low
    exact Nat.le_trans low lp
  · have h : p.log2 + 1 ≤ 2 + (r.log2 + shift r p) := by unfold shift; omega
    have hi := Nat.lt_of_lt_of_le (Nat.lt_log2_self (n := p))
      (Nat.pow_le_pow_right (by decide : 0 < 2) h)
    rw [Nat.pow_add, Nat.pow_add] at hi
    exact Nat.lt_of_lt_of_le hi (Nat.mul_le_mul_left 4 (Nat.mul_le_mul_right _ lr))

theorem quotientRange (m r p : Nat) (hm : Normal m) (hr : 0 < r) (hp : r ≤ p) :
    2 ^ 253 ≤ m * (r <<< shift r p) / p ∧ m * (r <<< shift r p) / p ≤ m := by
  rw [Nat.shiftLeft_eq]
  obtain ⟨lo, hi⟩ := shifted r p hr hp
  constructor
  · apply (Nat.le_div_iff_mul_le (by omega : 0 < p)).mpr
    have h := Nat.mul_le_mul_left (2 ^ 253) (Nat.le_of_lt hi)
    rw [← Nat.mul_assoc, show 2 ^ 253 * 4 = one by decide] at h
    exact Nat.le_trans h (Nat.mul_le_mul_right _ hm.1)
  · apply Nat.div_le_of_le_mul
    rw [Nat.mul_comm p]
    exact Nat.mul_le_mul_left m lo

private theorem normalize (q : Nat) (h : 0 < q) (fit : q < limit) :
    Normal (q <<< (255 - q.log2)) := by
  rw [Nat.shiftLeft_eq]
  have k := (Nat.log2_lt (Nat.ne_of_gt h)).mpr fit
  have lo := Nat.mul_le_mul_right (2 ^ (255 - q.log2)) (Nat.log2_self_le (Nat.ne_of_gt h))
  have hi := Nat.mul_lt_mul_of_pos_right (Nat.lt_log2_self (n := q))
    (Nat.pow_pos (n := 255 - q.log2) (by decide : 0 < 2))
  rw [← Nat.pow_add, show q.log2 + (255 - q.log2) = 255 by omega] at lo
  rw [← Nat.pow_add, show q.log2 + 1 + (255 - q.log2) = 256 by omega] at hi
  exact ⟨lo, hi⟩

theorem normalized (m scale r p : Nat) (hm : Normal m) (hr : 0 < r) (hp : r ≤ p) :
    Normal (reduce m scale r p).1 ∧ scale ≤ (reduce m scale r p).2 := by
  obtain ⟨lo, hi⟩ := quotientRange m r p hm hr hp
  exact ⟨normalize _ (Nat.lt_of_lt_of_le (by decide : 0 < 2 ^ 253) lo)
    (Nat.lt_of_le_of_lt hi hm.2), by simp [reduce]; omega⟩

-- Cross multiply to compare the exact represented index before and after.
theorem conservative (m scale r p : Nat) :
    (reduce m scale r p).1 * p * 2 ^ scale ≤ m * r * 2 ^ (reduce m scale r p).2 := by
  let k := shift r p
  let q := m * (r <<< k) / p
  let n := 255 - q.log2
  change (q <<< n) * p * 2 ^ scale ≤ m * r * 2 ^ (scale + k + n)
  rw [Nat.shiftLeft_eq, Nat.pow_add, Nat.pow_add]
  have h : q * p ≤ m * r * 2 ^ k := by
    rw [Nat.mul_assoc, ← Nat.shiftLeft_eq]
    exact Nat.div_mul_le_self _ _
  calc
    _ = (q * p) * (2 ^ scale * 2 ^ n) := by ac_rfl
    _ ≤ m * r * 2 ^ k * (2 ^ scale * 2 ^ n) := Nat.mul_le_mul_right _ h
    _ = _ := by ac_rfl

end Cyber.Index
