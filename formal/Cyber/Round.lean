import Std

/-! RoundManagerStorage. Arithmetic describes successful checked operations,
    in the payment token's smallest unit except for the intermediate 18-decimal
    values. The ticket minimum guards the candidate, before conversion. -/
namespace Cyber.Round

def wad := 10 ^ 18

def scaleIn (amount decimals : Nat) :=
  if decimals < 18 then amount * 10 ^ (18 - decimals)
  else if decimals > 18 then amount / 10 ^ (decimals - 18) else amount

def scaleOut (amount decimals : Nat) :=
  if decimals < 18 then amount / 10 ^ (18 - decimals)
  else if decimals > 18 then amount * 10 ^ (decimals - 18) else amount

def units (amount decimals price : Nat) := scaleIn amount decimals * wad / price

def used (amount decimals price : Nat) :=
  scaleOut (units amount decimals price * price / wad) decimals

theorem scaleBound (a b d : Nat) (h : b ≤ scaleIn a d) : scaleOut b d ≤ a := by
  unfold scaleIn at h
  unfold scaleOut
  split
  next low =>
    rw [if_pos low] at h
    apply Nat.div_le_of_le_mul
    rwa [Nat.mul_comm]
  next high =>
    rw [if_neg high] at h
    split
    next gt =>
      rw [if_pos gt] at h
      exact (Nat.le_div_iff_mul_le (Nat.pow_pos (by decide : 0 < 10))).mp h
    next le => simpa [le] using h

theorem usedBound (a d price : Nat) : used a d price ≤ a := by
  apply scaleBound
  apply Nat.div_le_of_le_mul
  rw [Nat.mul_comm wad]
  exact Nat.div_mul_le_self _ _

theorem refund (escrow candidate decimals price : Nat) (fit : candidate ≤ escrow) :
    let spent := used candidate decimals price
    spent + (escrow - spent) = escrow := by
  have := usedBound candidate decimals price
  dsimp
  omega

-- An arithmetic witness only. It does not assert that specific agreement terms
-- or zero computed amounts pass every other issuance and settlement check.
theorem belowCandidate : used 100 6 (3 * wad) = 99 := by decide

def expiry (timed : Bool) (requested deadline endTime : Nat) :=
  if timed then requested else if deadline = 0 then endTime else max endTime (deadline + 172800)

theorem window (e d t : Nat) (hd : 0 < d) :
    t ≤ expiry false e d t ∧ d + 172800 ≤ expiry false e d t := by
  simp [expiry, Nat.ne_of_gt hd]
  omega

def releaseAllowed (met : Bool) (now expiresAt : Nat) := !(met && decide (now ≤ expiresAt))

theorem locked (t e : Nat) : releaseAllowed true t e = true ↔ e < t := by
  simp [releaseAllowed]

-- Each list position stands for one agreement, including zero entries.
-- Replacements include uncommit and rejection. Settlement clears the entry
-- before adding the actual token amount to raised. No other EOI is consumed.
structure Book where
  lots : List Nat
  total : Nat
  raised : Nat

def Sound (cap : Nat) (b : Book) :=
  b.total = b.lots.sum ∧ b.raised + b.total ≤ cap

inductive Reach (cap : Nat) : Book → Prop
  | start (lots : List Nat) (zero : lots.sum = 0) : Reach cap ⟨lots, 0, 0⟩
  | replace {b} (prev : Reach cap b) (l r : List Nat) (old new : Nat)
      (row : b.lots = l ++ old :: r)
      (fits : b.raised + (b.total - old + new) ≤ cap) :
      Reach cap ⟨l ++ new :: r, b.total - old + new, b.raised⟩
  | settle {b} (prev : Reach cap b) (l r : List Nat) (old d price : Nat)
      (row : b.lots = l ++ old :: r) :
      Reach cap ⟨l ++ 0 :: r, b.total - old, b.raised + used old d price⟩
  | allocate {b} (prev : Reach cap b) (candidate d price : Nat)
      (fits : candidate ≤ cap - b.raised - b.total) :
      Reach cap {b with raised := b.raised + used candidate d price}

theorem capacity {cap b} (h : Reach cap b) : Sound cap b := by
  induction h with
  | start _ zero => simp [Sound, zero]
  | replace _ _ _ _ _ row _ ih => simp [Sound, row] at *; omega
  | settle _ _ _ old d price row ih =>
    have := usedBound old d price
    simp [Sound, row] at *
    omega
  | allocate _ a d price _ ih =>
    have := usedBound a d price
    simp [Sound] at *
    omega

private theorem permSum {xs ys : List Nat} (h : xs.Perm ys) : xs.sum = ys.sum := by
  induction h with
  | nil => rfl
  | cons _ _ ih => simp [ih]
  | swap => simp; omega
  | trans _ _ a b => exact a.trans b

private theorem subsetSum (weight : Nat → Nat) {xs ys : List Nat} (nd : xs.Nodup)
    (sub : xs ⊆ ys) : (xs.map weight).sum ≤ (ys.map weight).sum := by
  induction xs generalizing ys with
  | nil => simp
  | cons a xs ih =>
    obtain ⟨fresh, tail⟩ := List.nodup_cons.mp nd
    obtain ⟨inY, inside⟩ := List.cons_subset.mp sub
    have small : xs ⊆ ys.erase a := by
      intro b hb
      have ne : b ≠ a := fun e => fresh (e ▸ hb)
      exact (List.mem_erase_of_ne ne).mpr (inside hb)
    rw [permSum ((List.perm_cons_erase inY).map weight)]
    simp only [List.map_cons, List.sum_cons]
    exact Nat.add_le_add_left (ih tail small) _

-- The supplied IDs belong to this round. The maintained total equals the
-- sum over its complete ID set. Strict order precludes counting one ID twice.
theorem complete (weight : Nat → Nat) (listed allIds : List Nat)
    (ascending : listed.Pairwise (· < ·)) (members : listed ⊆ allIds)
    (equal : (listed.map weight).sum = (allIds.map weight).sum) :
    ∀ id ∈ allIds, 0 < weight id → id ∈ listed := by
  intro id present positive
  have nd : listed.Nodup := List.nodup_iff_pairwise_ne.mpr (ascending.imp Nat.ne_of_lt)
  by_cases included : id ∈ listed
  · exact included
  · have h := subsetSum weight (List.nodup_cons.mpr ⟨included, nd⟩)
      (List.cons_subset.mpr ⟨present, members⟩)
    simp only [List.map_cons, List.sum_cons] at h
    omega

end Cyber.Round
