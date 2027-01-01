import Cyber.Index

/-! IssuanceManagerStorage. A list represents the certificate snapshots for
    one printer in the current epoch. A reset excludes all old snapshots.
    Null snapshots are absent. An own-first withdrawal consists of zero or
    more checkpoints followed by at most one shared loss or reset.
    Arithmetic describes successful writes starting from an empty pool. -/
namespace Cyber.Vault
open Index

structure Position where
  units : Nat
  snapshot : Nat
  scale : Nat
  deriving DecidableEq

structure Pool where
  assets : Nat
  nominal : Nat
  index : Nat
  scale : Nat
  rows : List Position
  deriving DecidableEq

def empty : Pool := ⟨0, 0, one, 0, []⟩

def claim (m s : Nat) (e : Position) : Nat :=
  balance e.units m e.snapshot (s - e.scale)

-- Strengthen the claim for every integer multiplier, *before* flooring.
-- This retains fractions that could otherwise add up across many reductions.
def scaled (k m s : Nat) (e : Position) : Nat :=
  k * e.units * 2 ^ e.scale * m / (e.snapshot * 2 ^ s)

def exposure (p : Pool) (k : Nat) := (p.rows.map (scaled k p.index p.scale)).sum

def Valid (s : Nat) (e : Position) :=
  e.units < limit ∧ Normal e.snapshot ∧ e.scale ≤ s

def Sound (p : Pool) :=
  Normal p.index ∧ (∀ e ∈ p.rows, Valid p.scale e) ∧
  ∀ k, exposure p k ≤ k * p.assets

theorem represented (e : Position) (m s : Nat) (hm : Normal m) (he : Valid s e) :
    claim m s e = scaled 1 m s e := by
  unfold claim scaled
  rw [exactBalance _ _ _ _ he.1 hm he.2.1, Nat.div_div_eq_div_mul, Nat.one_mul]
  have eq : 2 ^ s = 2 ^ (s - e.scale) * 2 ^ e.scale := by
    rw [← Nat.pow_add, Nat.sub_add_cancel he.2.2]
  rw [eq, ← Nat.mul_assoc, Nat.mul_right_comm e.units, Nat.mul_div_mul_right _ _
    (Nat.pow_pos (by decide : 0 < 2))]

private theorem scaledCurrent (k n m s : Nat) (hm : Normal m) :
    scaled k m s ⟨n, m, s⟩ = k * n := by
  have pos := Nat.mul_pos (Nat.lt_of_lt_of_le (by decide : 0 < one) hm.1)
    (Nat.pow_pos (n := s) (by decide : 0 < 2))
  simp only [scaled, Nat.mul_assoc, Nat.mul_comm (2 ^ s) m]
  rw [← Nat.mul_assoc, Nat.mul_div_cancel _ pos]

private theorem lower (k m s : Nat) (e : Position) (hm : Normal m) (he : Valid s e) :
    k * claim m s e ≤ scaled k m s e := by
  rw [represented _ _ _ hm he]
  have pos := Nat.mul_pos (Nat.lt_of_lt_of_le (by decide : 0 < one) he.2.1.1)
    (Nat.pow_pos (n := s) (by decide : 0 < 2))
  unfold scaled
  rw [Nat.one_mul, Nat.le_div_iff_mul_le pos, Nat.mul_assoc k]
  simpa only [Nat.mul_assoc] using
    Nat.mul_le_mul_left k (Nat.div_mul_le_self (e.units * 2 ^ e.scale * m) (e.snapshot * 2 ^ s))

private theorem reducedRow (k m s r a : Nat) (e : Position) (he : Normal e.snapshot) :
    scaled k (reduce m s r a).1 (reduce m s r a).2 e * a ≤ scaled (k*r) m s e := by
  have pos := Nat.lt_of_lt_of_le (by decide : 0 < one) he.1
  let i := reduce m s r a
  let d := e.snapshot * 2 ^ i.2
  let num := k * e.units * 2 ^ e.scale
  let q := num * i.1 / d
  apply (Nat.le_div_iff_mul_le (Nat.mul_pos pos (Nat.pow_pos (by decide : 0 < 2)))).mpr
  apply Nat.le_of_mul_le_mul_right _ (Nat.pow_pos (n := i.2) (by decide : 0 < 2))
  calc
    _ = q * d * (a * 2 ^ s) := by unfold q num d i; simp only [scaled]; ac_rfl
    _ ≤ num * i.1 * (a * 2 ^ s) := Nat.mul_le_mul_right _ (Nat.div_mul_le_self _ _)
    _ = num * (i.1 * a * 2 ^ s) := by ac_rfl
    _ ≤ num * (m * r * 2 ^ i.2) := Nat.mul_le_mul_left _ (conservative m s r a)
    _ = _ := by unfold num; ac_rfl

private theorem reducedSum (k m s r a : Nat) (rows : List Position)
    (valid : ∀ e ∈ rows, Valid s e) :
    (rows.map (scaled k (reduce m s r a).1 (reduce m s r a).2)).sum * a ≤
    (rows.map (scaled (k*r) m s)).sum := by
  induction rows with
  | nil => simp
  | cons e es ih =>
    simp only [List.map_cons, List.sum_cons, Nat.add_mul]
    exact Nat.add_le_add (reducedRow _ _ _ _ _ e (valid e (by simp)).2.1)
      (ih (fun x hx => valid x (by simp [hx])))

def deposit (p : Pool) (n : Nat) : Pool :=
  {p with assets := p.assets + n, nominal := p.assets + n, rows := ⟨n, p.index, p.scale⟩ :: p.rows}

def checkpoint (p : Pool) (l : List Position) (e : Position) (u : List Position)
    (add take : Nat) : Pool :=
  let n := claim p.index p.scale e + add - take
  {p with
    assets := p.assets + add - take
    nominal := p.assets + add - take
    rows := l ++ ⟨n, p.index, p.scale⟩ :: u}

def loss (p : Pool) (r : Nat) : Pool :=
  let i := reduce p.index p.scale r p.assets
  ⟨r, r, i.1, i.2, p.rows⟩

-- A fresh deposit adds a row. A later deposit or direct debit replaces exactly
-- one row and discards its fractional part. A shared loss leaves rows alone.
inductive Reach : Pool → Prop
  | start : Reach empty
  | fresh {p} (prev : Reach p) (n : Nat) (fit : n < limit) : Reach (deposit p n)
  | write {p} (prev : Reach p) (l : List Position) (e : Position) (u : List Position)
      (atRow : p.rows = l ++ e :: u) (add take : Nat)
      (owned : take ≤ claim p.index p.scale e)
      (fit : claim p.index p.scale e + add - take < limit) :
      Reach (checkpoint p l e u add take)
  | share {p} (prev : Reach p) (r : Nat) (positive : 0 < r) (within : r ≤ p.assets) :
      Reach (loss p r)
  | reset {p} (prev : Reach p) : Reach empty

def price (p : Pool) : Nat :=
  if p.nominal = 0 then 0 else p.assets * 10^27 / p.nominal

theorem nominalEquals {p} (reach : Reach p) :
    p.nominal = p.assets ∧ price p = (if p.assets = 0 then 0 else 10^27) := by
  have same : p.nominal = p.assets := by cases reach <;> rfl
  refine ⟨same, ?_⟩
  simp only [price, same]
  split
  · rfl
  next h => rw [Nat.mul_comm, Nat.mul_div_cancel _ (Nat.pos_of_ne_zero h)]

theorem sound {p} (reach : Reach p) : Sound p := by
  induction reach with
  | start | reset => exact ⟨by unfold Normal; decide, by simp [empty], by simp [exposure, empty]⟩
  | @fresh p _ n fit ih =>
    refine ⟨ih.1, ?_, ?_⟩
    · intro e mem
      rcases List.mem_cons.mp mem with rfl | old
      · exact ⟨fit, ih.1, Nat.le_refl _⟩
      · exact ih.2.1 _ old
    · intro k
      have bound := ih.2.2 k
      simp [exposure, deposit, scaledCurrent _ _ _ _ ih.1, Nat.mul_add] at bound ⊢
      omega
  | @write p _ l e u atRow add take owned fit ih =>
    have he := ih.2.1 e (by simp [atRow])
    refine ⟨ih.1, ?_, ?_⟩
    · intro x mem
      simp only [checkpoint, List.mem_append, List.mem_cons] at mem
      rcases mem with h | rfl | h
      · exact ih.2.1 _ (by simp [atRow, h])
      · exact ⟨fit, ih.1, Nat.le_refl _⟩
      · exact ih.2.1 _ (by simp [atRow, h])
    · intro k
      have bound := ih.2.2 k
      have step := lower k p.index p.scale e ih.1 he
      have takeLe := Nat.mul_le_mul_left k owned
      simp [exposure, checkpoint, atRow, scaledCurrent _ _ _ _ ih.1, Nat.mul_sub,
        Nat.mul_add] at bound ⊢
      omega
  | @share p _ r positive within ih =>
    obtain ⟨hm, hs⟩ := normalized p.index p.scale r p.assets ih.1 positive within
    refine ⟨hm, ?_, ?_⟩
    · intro e mem
      have x := ih.2.1 e mem
      exact ⟨x.1, x.2.1, Nat.le_trans x.2.2 hs⟩
    · intro k
      exact Nat.le_of_mul_le_mul_right
        (Nat.le_trans (reducedSum k p.index p.scale r p.assets p.rows ih.2.1)
          (ih.2.2 (k*r))) (Nat.lt_of_lt_of_le positive within)

-- A loss can only decrease an untouched position's claim. We compare
-- rational indices before flooring so that an old zero cannot become one.
theorem afterLoss {p} (reach : Reach p) (r : Nat) (positive : 0 < r) (within : r ≤ p.assets)
    (e : Position) (mem : e ∈ p.rows) :
    claim (loss p r).index (loss p r).scale e ≤ claim p.index p.scale e := by
  have valid := (sound reach).2.1 e mem
  have next := sound (Reach.share reach r positive within)
  rw [represented e _ _ next.1 (next.2.1 e mem), represented e _ _ (sound reach).1 valid]
  let a := 1 * e.units * 2 ^ e.scale
  let b := (loss p r).index
  let s := (loss p r).scale
  have pos := Nat.lt_of_lt_of_le positive within
  have hs := Nat.lt_of_lt_of_le (by decide : 0 < one) valid.2.1.1
  have change : b * p.assets * 2 ^ p.scale ≤ p.index * p.assets * 2 ^ s :=
    Nat.le_trans (conservative p.index p.scale r p.assets)
      (Nat.mul_le_mul_right _ (Nat.mul_le_mul_left _ within))
  let q := a * b / (e.snapshot * 2 ^ s)
  apply (Nat.le_div_iff_mul_le (Nat.mul_pos hs (Nat.pow_pos (by decide : 0 < 2)))).mpr
  apply Nat.le_of_mul_le_mul_right _ (Nat.mul_pos pos (Nat.pow_pos (n := s) (by decide : 0 < 2)))
  calc
    _ = q * (e.snapshot * 2 ^ s) * (p.assets * 2 ^ p.scale) := by
      change q * (e.snapshot * 2 ^ p.scale) * (p.assets * 2 ^ s) = _
      ac_rfl
    _ ≤ a * b * (p.assets * 2 ^ p.scale) := Nat.mul_le_mul_right _ (Nat.div_mul_le_self _ _)
    _ = a * (b * p.assets * 2 ^ p.scale) := by ac_rfl
    _ ≤ a * (p.index * p.assets * 2 ^ s) := Nat.mul_le_mul_left _ change
    _ = _ := by unfold a; ac_rfl

private theorem checkpointExact {n m s} (fit : n < limit) (hm : Normal m) :
    claim m s ⟨n, m, s⟩ = n := by
  rw [represented ⟨n,m,s⟩ m s hm ⟨fit, hm, Nat.le_refl _⟩, scaledCurrent _ _ _ _ hm, Nat.one_mul]

-- The zero-shift mulDiv branch can overflow on arbitrary normalized
-- arguments. At a reachable snapshot the result always fits a uint256.
theorem claimFits {p} (reach : Reach p) :
    ∀ e ∈ p.rows, claim p.index p.scale e ≤ e.units ∧ e.units < limit := by
  induction reach with
  | start | reset => simp [empty]
  | @fresh p prev n fit ih =>
    intro e mem
    rcases List.mem_cons.mp mem with rfl | old
    · exact ⟨Nat.le_of_eq (checkpointExact fit (sound prev).1), fit⟩
    · exact ih _ old
  | @write p prev l e u atRow add take _ fit ih =>
    intro x mem
    simp only [checkpoint, List.mem_append, List.mem_cons] at mem
    rcases mem with h | rfl | h
    · exact ih _ (by simp [atRow, h])
    · exact ⟨Nat.le_of_eq (checkpointExact fit (sound prev).1), fit⟩
    · exact ih _ (by simp [atRow, h])
  | share prev r positive within ih =>
    intro e mem
    exact ⟨Nat.le_trans (afterLoss prev r positive within e mem) (ih _ mem).1, (ih _ mem).2⟩

-- The stored, individually rounded claims need not exhaust the assets.
theorem backing {p} (reach : Reach p) :
    (p.rows.map (claim p.index p.scale)).sum ≤ p.assets := by
  obtain ⟨hm, valid, bound⟩ := sound reach
  have h : p.rows.map (claim p.index p.scale) = p.rows.map (scaled 1 p.index p.scale) :=
    List.map_congr_left (fun e he => represented e _ _ hm (valid e he))
  rw [h]
  simpa [exposure] using bound 1

theorem dust :
    ∃ p, Reach p ∧ p.assets = 1 ∧ (p.rows.map (claim p.index p.scale)).sum = 0 := by
  have first := Reach.fresh .start 1 (by decide)
  have second := Reach.fresh first 1 (by decide)
  exact ⟨_, Reach.share second 1 (by decide) (by decide), rfl, by decide⟩

end Cyber.Vault
