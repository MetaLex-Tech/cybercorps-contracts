import Std

/-! Finite arrays with an inverse map. Use one-based reverse positions, so
    zero denotes absence. For legal owners, this encodes tracked plus index.
    Security classes use the array index plus one as class ID. Address zero,
    class type zero and token ID zero are all ordinary values in the array. -/
namespace Cyber.Enumeration

structure Book where
  size : Nat
  item : Nat → Nat
  pos : Nat → Nat

def empty : Book := ⟨0, fun _ => 0, fun _ => 0⟩

def Sound (b : Book) :=
  (∀ i, i < b.size → b.pos (b.item i) = i + 1) ∧
  (∀ x, b.pos x ≠ 0 → b.pos x ≤ b.size ∧ b.item (b.pos x - 1) = x)

def append (b : Book) (x : Nat) : Book :=
  ⟨b.size + 1, fun i => if i = b.size then x else b.item i,
    fun y => if y = x then b.size + 1 else b.pos y⟩

def rename (b : Book) (i x : Nat) : Book :=
  ⟨b.size, fun j => if j = i then x else b.item j,
    fun y => if y = x then i + 1 else if y = b.item i then 0 else b.pos y⟩

def swapPop (b : Book) (i : Nat) : Book :=
  let last := b.item (b.size - 1)
  ⟨b.size - 1, fun j => if j = i then last else b.item j,
    fun y => if y = b.item i then 0 else if y = last then i + 1 else b.pos y⟩

theorem unique {b : Book} (h : Sound b) {i j : Nat} (hi : i < b.size) (hj : j < b.size)
    (eq : b.item i = b.item j) : i = j := by
  have left := h.1 i hi
  rw [eq, h.1 j hj] at left
  omega

private theorem fresh {b : Book} (h : Sound b) {x i : Nat} (absent : b.pos x = 0)
    (inside : i < b.size) : b.item i ≠ x := by
  intro eq
  have := h.1 i inside
  rw [eq, absent] at this
  omega

theorem appended {b : Book} (h : Sound b) (x : Nat) (absent : b.pos x = 0) :
    Sound (append b x) := by
  constructor
  · intro i hi
    simp only [append] at hi
    by_cases eq : i = b.size
    · simp [append, eq]
    have lt : i < b.size := by omega
    simp [append, eq, fresh h absent lt, h.1 i lt]
  · intro y hy
    by_cases eq : y = x
    · simp [append, eq]
    simp [append, eq] at hy
    obtain ⟨bound, rev⟩ := h.2 y hy
    simp [append, eq, show b.pos y - 1 ≠ b.size by omega, rev]
    omega

theorem renamed {b : Book} (h : Sound b) (i x : Nat) (inside : i < b.size)
    (absent : b.pos x = 0) : Sound (rename b i x) := by
  constructor
  · intro j hj
    by_cases eq : j = i
    · simp [rename, eq]
    have other : b.item j ≠ b.item i := fun e => eq (unique h hj inside e)
    simp [rename, eq, fresh h absent hj, other, h.1 j hj]
  · intro y hy
    by_cases eq : y = x
    · simp [rename, eq]
      omega
    by_cases old : y = b.item i
    · simp [rename, old, fresh h absent inside] at hy
    simp [rename, eq, old] at hy
    obtain ⟨bound, rev⟩ := h.2 y hy
    have diff : b.pos y - 1 ≠ i := by intro same; rw [same] at rev; exact old rev.symm
    simp [rename, eq, old, bound, diff, rev]

theorem removed {b : Book} (h : Sound b) (i : Nat) (inside : i < b.size) :
    Sound (swapPop b i) ∧ (swapPop b i).pos (b.item i) = 0 ∧
    ∀ x, x ≠ b.item i → ((swapPop b i).pos x ≠ 0 ↔ b.pos x ≠ 0) := by
  have last : b.size - 1 < b.size := by omega
  refine ⟨⟨?_, ?_⟩, by simp [swapPop], ?_⟩
  · intro j hj
    change j < b.size - 1 at hj
    by_cases same : j = i
    · subst j
      have ne : b.item (b.size - 1) ≠ b.item i := by
        intro eq
        have := unique h last inside eq
        omega
      simp [swapPop, ne]
    · have lt : j < b.size := by omega
      have ne : b.item j ≠ b.item i := fun e => same (unique h lt inside e)
      have endNe : b.item j ≠ b.item (b.size - 1) := fun e => (Nat.ne_of_lt hj) (unique h lt last e)
      simp [swapPop, same, ne, endNe, h.1 j lt]
  · intro x hx
    by_cases old : x = b.item i
    · simp [swapPop, old] at hx
    by_cases moved : x = b.item (b.size - 1)
    · have ne : i ≠ b.size - 1 := by intro eq; rw [eq] at old; contradiction
      subst x
      simp [swapPop, old]
      omega
    simp [swapPop, old, moved] at hx
    obtain ⟨bound, rev⟩ := h.2 x hx
    have diff : b.pos x - 1 ≠ i := by intro same; rw [same] at rev; exact old rev.symm
    have ne : b.pos x - 1 ≠ b.size - 1 := by intro same; rw [same] at rev; exact moved rev.symm
    simp [swapPop, old, moved, diff, rev]
    omega
  · intro x other
    by_cases moved : x = b.item (b.size - 1)
    · subst x
      simp [swapPop, other, h.1 _ last]
    · simp [swapPop, other, moved]

inductive Reach : Book → Prop
  | start : Reach empty
  | fresh {b} (r : Reach b) (x : Nat) (absent : b.pos x = 0) : Reach (append b x)
  | change {b} (r : Reach b) (i x : Nat) (valid : i < b.size) (absent : b.pos x = 0) :
      Reach (rename b i x)
  | erase {b} (r : Reach b) (i : Nat) (valid : i < b.size) : Reach (swapPop b i)

theorem sound {b} (r : Reach b) : Sound b := by
  induction r with
  | start => simp [Sound, empty]
  | fresh _ _ absent ih => exact appended ih _ absent
  | change _ _ _ valid absent ih => exact renamed ih _ _ valid absent
  | erase _ _ valid ih => exact (removed ih _ valid).1

end Cyber.Enumeration
