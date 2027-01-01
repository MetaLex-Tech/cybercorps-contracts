import Cyber.Round
import Cyber.Holders

/-! LedgerEntryTokenStorage's look-through tally. One slot per holder.
    An empty slot contributes zero and is not foreign. After a new lot the
    seed weight is one. Samples and live-lot membership are caller inputs.
    A foreign sample needs a positive jurisdiction expiry. This model starts
    after migration and assumes non-overflowing counters. -/
namespace Cyber.Tally

structure Row where
  weight : Nat := 0
  foreign : Bool := false
  expiry : Nat := 0
  deriving Inhabited

def sample (r : Row) (owners : Nat) (isUS : Bool) (expiry : Nat) : Row :=
  if r.weight == 0 then r else
  ⟨if owners > 0 then owners else r.weight, !isUS, if isUS then 0 else expiry⟩

theorem unknown (r : Row) (isUS : Bool) (expiry : Nat) :
    (sample r 0 isUS expiry).weight = r.weight := by simp [sample]; split <;> rfl

def us (r : Row) := if r.foreign then 0 else r.weight
def non (r : Row) := r.foreign.toNat

structure Totals where
  weight : Nat := 0
  domestic : Nat := 0
  foreign : Nat := 0
  deriving BEq

def sum (xs : List Row) : Totals :=
  ⟨(xs.map Row.weight).sum, (xs.map us).sum, (xs.map non).sum⟩

-- Only the previous booking tests for an expiry. A migrated book
-- never has a zero-expiry foreign booking.
def delta (b : Totals) (x y : Row) : Totals :=
  ⟨b.weight - x.weight + y.weight, b.domestic - us x + us y,
    b.foreign - (x.foreign && x.expiry != 0).toNat + non y⟩

def earlier (d : Nat) (r : Row) :=
  if r.foreign ∧ (d = 0 ∨ r.expiry < d) then r.expiry else d

def deadline (d : Nat) (total : Totals) (y : Row) :=
  if total.foreign = 0 then 0 else earlier d y

def read (c : Totals) (d now : Nat) :=
  if d = 0 ∨ now < d then c.domestic else c.weight

def Early (d : Nat) (rows : List Row) :=
  ∀ r ∈ rows, r.foreign → 0 < d ∧ d ≤ r.expiry

def Sound (rows : List Row) (b : Totals) (d : Nat) :=
  b = sum rows ∧ (b.foreign = 0 → d = 0) ∧ Early d rows

theorem recount (l u : List Row) (x y : Row) (h : x.foreign → 0 < x.expiry) :
    delta (sum (l ++ x :: u)) x y = sum (l ++ y :: u) := by
  have track : (x.foreign && x.expiry != 0).toNat = non x := by
    cases f : x.foreign
    · simp [non, f]
    · simp [non, f, Nat.ne_of_gt (h f)]
  simp [delta, sum, track]
  omega

private theorem upper (r : Row) (d : Nat) (f : r.foreign) (h : 0 < r.expiry) :
    0 < earlier d r ∧ earlier d r ≤ r.expiry := by
  simp only [earlier, f, true_and]
  split <;> omega

private theorem conservative (r : Row) (d : Nat) (hd : 0 < d)
    (valid : r.foreign → 0 < r.expiry) :
    0 < earlier d r ∧ earlier d r ≤ d := by
  unfold earlier
  split
  · next h => have := valid h.1; omega
  · exact ⟨hd, Nat.le_refl _⟩

private theorem present {rows : List Row} {r : Row} (mem : r ∈ rows) (fr : r.foreign) :
    0 < (sum rows).foreign := by
  obtain ⟨l, u, rfl⟩ := List.append_of_mem mem
  simp [sum, non, fr]
  omega

theorem rebook {b d} (l u : List Row) (x y : Row)
    (before : Sound (l ++ x :: u) b d) (valid : y.foreign → 0 < y.expiry) :
    Sound (l ++ y :: u) (delta b x y) (deadline d (delta b x y) y) := by
  obtain ⟨rfl, _, bound⟩ := before
  have hx : x.foreign → 0 < x.expiry := by
    intro hx
    have := bound x (by simp) hx
    omega
  rw [recount _ _ _ _ hx]
  refine ⟨rfl, by intro h; simp [deadline, h], ?_⟩
  intro r mem fr
  have pos := present mem fr
  rw [deadline, if_neg (Nat.ne_of_gt pos)]
  by_cases new : r = y
  · subst r
    exact upper y d fr (valid fr)
  have old := bound r (by simp [new] at mem ⊢; grind) fr
  have := conservative y d old.1 valid
  omega

def minimum (rows : List Row) := rows.foldl earlier 0

private theorem attained (xs : List Row) (d : Nat) :
    xs.foldl earlier d = d ∨ ∃ r ∈ xs, r.foreign ∧ xs.foldl earlier d = r.expiry := by
  induction xs generalizing d with
  | nil => exact .inl rfl
  | cons a xs ih =>
    simp only [List.foldl_cons]
    rcases ih (earlier d a) with h | ⟨r, mem, fr, eq⟩
    · rw [h]
      unfold earlier
      split
      · next f => exact .inr ⟨a, by simp, f.1, rfl⟩
      · exact .inl rfl
    · exact .inr ⟨r, by simp [mem], fr, eq⟩

private theorem lowers (xs : List Row) (d : Nat)
    (valid : ∀ r ∈ xs, r.foreign → 0 < r.expiry) :
    Early (xs.foldl earlier d) xs ∧
    (0 < d → 0 < xs.foldl earlier d ∧ xs.foldl earlier d ≤ d) := by
  induction xs generalizing d with
  | nil => simp [Early]
  | cons a xs ih =>
    have good := valid a (by simp)
    obtain ⟨rest, step⟩ := ih (earlier d a) (by intro r h; exact valid r (by simp [h]))
    simp only [List.foldl_cons]
    constructor
    · intro r h f
      rcases List.mem_cons.mp h with eq | mem
      · subst r
        have := upper a d f (good f)
        have := step this.1
        omega
      · exact rest r mem f
    · intro hd
      have := conservative a d hd good
      have := step this.1
      omega

private theorem existsForeign (xs : List Row) (h : 0 < (sum xs).foreign) :
    ∃ r ∈ xs, r.foreign := by
  induction xs with
  | nil => exact False.elim (Nat.lt_irrefl 0 h)
  | cons x xs ih =>
    cases eq : x.foreign with
    | true => exact ⟨x, by simp, eq⟩
    | false =>
      obtain ⟨r, mem, f⟩ := ih (by simpa [sum, non, eq] using h)
      exact ⟨r, by simp [mem], f⟩

-- The post-batch book includes one slot for every address involved, even
-- any inactive ones. Strict order and equality of positive counts prove
-- that no foreign slot was skipped. The resulting deadline is tight.
theorem batch {b d} (row : Nat → Row) (listed allIds : List Nat)
    (before : Sound (allIds.map row) b d)
    (ascending : listed.Pairwise (· < ·)) (members : listed ⊆ allIds)
    (count : (sum (listed.map row)).foreign = b.foreign) (some : 0 < b.foreign) :
    let next := minimum (listed.map row)
    Sound (allIds.map row) b next ∧ d ≤ next ∧
      ∃ r ∈ allIds.map row, r.foreign ∧ next = r.expiry := by
  obtain ⟨rfl, _, prior⟩ := before
  have full := Round.complete (fun i => non (row i)) listed allIds ascending members
    (by simpa [sum, List.map_map, Function.comp_def] using count)
  have subset : listed.map row ⊆ allIds.map row := List.map_subset _ members
  have valid : ∀ r ∈ listed.map row, r.foreign → 0 < r.expiry := by
    intro r mem f
    have := prior r (subset mem) f
    omega
  have localBound := (lowers _ 0 valid).1
  have bound : Early (minimum (listed.map row)) (allIds.map row) := by
    intro r mem f
    obtain ⟨i, hi, rfl⟩ := List.mem_map.mp mem
    exact localBound _ (List.mem_map_of_mem (full i hi (by simp [non, f]))) f
  obtain ⟨r, mem, f⟩ := existsForeign _ some
  have pos := (bound r mem f).1
  rcases attained (listed.map row) 0 with h | ⟨a, ha, fa, eq⟩
  · exact False.elim ((Nat.ne_of_gt pos) h)
  have seen := subset ha
  have le : d ≤ minimum (listed.map row) := by
    unfold minimum
    rw [eq]
    exact (prior a seen fa).2
  exact ⟨⟨rfl, by omega, bound⟩, le, a, seen, fa, eq⟩

inductive Reach : List Row → Totals → Nat → Prop
  | start (n : Nat) : Reach (List.replicate n {}) {} 0
  | change {b d} (l u : List Row) (x y : Row) (prev : Reach (l ++ x :: u) b d)
      (valid : y.foreign → 0 < y.expiry) :
      Reach (l ++ y :: u) (delta b x y) (deadline d (delta b x y) y)
  | reset {b d} (row : Nat → Row) (listed ids : List Nat)
      (prev : Reach (ids.map row) b d) (asc : listed.Pairwise (· < ·)) (mem : listed ⊆ ids)
      (count : (sum (listed.map row)).foreign = b.foreign) (pos : 0 < b.foreign) :
      Reach (ids.map row) b (minimum (listed.map row))

theorem sound {xs b d} (h : Reach xs b d) : Sound xs b d := by
  induction h with
  | start n =>
    have zero : sum (List.replicate n {}) = {} := by
      induction n with
      | zero => rfl
      | succ n ih =>
        simp [sum] at ih
        simp [List.replicate_succ, sum, us, non] at * <;> omega
    rw [Sound, zero]
    simp [Early]
  | change l u x y _ valid ih => exact rebook l u x y ih valid
  | reset row listed ids _ asc mem count pos ih =>
    exact (batch row listed ids ih asc mem count pos).1

theorem lapsed {xs b d} (h : Reach xs b d) (now : Nat) (r : Row)
    (mem : r ∈ xs) (foreign : r.foreign) (expired : r.expiry ≤ now) :
    read b d now = (sum xs).weight := by
  obtain ⟨rfl, _, early⟩ := sound h
  have := early r mem foreign
  simp [read, show d ≠ 0 by omega, show ¬now < d by omega]

-- Comparing fresh books requires that the same population is counted.
theorem coversClass (rows : List (Holders.Holder × Row))
    (consistent : ∀ x ∈ rows, x.1.live → 0 < x.2.weight) :
    (Holders.direct (rows.map Prod.fst)).total ≤ (sum (rows.map Prod.snd)).weight := by
  induction rows with
  | nil => exact Nat.le_refl 0
  | cons x rows ih =>
    have first := consistent x (by simp)
    have tail := ih (by intro y mem; exact consistent y (by simp [mem]))
    cases h : x.1.live <;> simp [Holders.direct, sum, h] at * <;> omega

-- Compare the two sampled jurisdictions after the string classifier.
-- Missing facts have expiry 0. A nonempty fact is still valid at the
-- expiry second and has a positive expiry at any positive timestamp.
inductive Country where | unknown | domestic | other
  deriving DecidableEq, BEq

def policy (reg phys : Country) (a b : Nat) : Bool × Nat :=
  if (reg = .unknown ∧ phys = .unknown) ∨ reg = .domestic ∨ phys = .domestic then
    (true, 0)
  else (false, if a = 0 then b else if b = 0 then a else min a b)

theorem jurisdiction (reg phys : Country) (a b now : Nat)
    (time : 0 < now)
    (hr : if reg = .unknown then a = 0 else now ≤ a)
    (hp : if phys = .unknown then b = 0 else now ≤ b)
    (outside : (policy reg phys a b).1 = false) :
    let e := (policy reg phys a b).2
    now ≤ e ∧ (e = a ∨ e = b) ∧ (0 < a → e ≤ a) ∧ (0 < b → e ≤ b) := by
  cases reg <;> cases phys <;> simp [policy] at *
  all_goals grind

def within (b : Totals) (d now cap owners : Nat) (existing onlyUS buyerUS : Bool) :=
  if cap = 0 ∨ existing ∨ (onlyUS ∧ !buyerUS) then true else
  let current := if onlyUS then read b d now else b.weight
  decide (current + (if owners > 0 then owners else 1) ≤ cap)

-- At expiry even the US-only path must allow room for the entire book
-- before admitting a new US buyer. A missing count charges one slot.
theorem capAfterExpiry {xs b d} (h : Reach xs b d) (now cap owners : Nat) (r : Row)
    (mem : r ∈ xs) (foreign : r.foreign) (expired : r.expiry ≤ now) (limit : 0 < cap) :
    within b d now cap owners false true true =
      decide ((sum xs).weight + max owners 1 ≤ cap) := by
  have eq : (if 0 < owners then owners else 1) = max owners 1 := by split <;> omega
  simp [within, Nat.ne_of_gt limit, lapsed h now r mem foreign expired, eq]

end Cyber.Tally
