import Cyber.Round

/-! A founder-approved round from the moment it marks its minimum met.
    The event's total counts commitments, not receipts. We track the
    disposition of just that total, excluding any excess EOI deposits
    and amounts raised separately. The three counters below are proof
    history, not additional Solidity fields. -/
namespace Cyber.Minimum
open Round

structure History where
  book : Book
  applied : Nat := 0
  dust : Nat := 0
  released : Nat := 0

def settle (s : History) (rest : List Nat) (amount decimals price : Nat) : History :=
  let debit := used amount decimals price
  {s with
    book := ⟨rest, s.book.total - amount, s.book.raised + debit⟩
    applied := s.applied + debit
    dust := s.dust + (amount - debit)}

def refund (s : History) (rest : List Nat) (amount : Nat) : History :=
  {s with
    book := ⟨rest, s.book.total - amount, s.book.raised⟩
    released := s.released + amount}

-- A pending round may have raised funds before a minimum was set.
-- Once marked, setCommitments no longer permits replacements.
-- The ordered ID check at mark is covered by Round.complete. These
-- transitions forget caller, conditions and list order, and allow
-- unrelated allocation against the remaining free capacity.
inductive After (cap minimum marked : Nat) : History → Prop
  | mark {b} (base : Round.Reach cap b) (positive : 0 < minimum)
      (enough : minimum ≤ b.total) (event : marked = b.total) :
      After cap minimum marked ⟨b,0,0,0⟩
  | pay {s} (before : After cap minimum marked s) (l r : List Nat)
      (amount decimals price now expiry : Nat) (row : s.book.lots = l ++ amount :: r)
      (positive : 0 < amount) (openTime : now ≤ expiry) :
      After cap minimum marked (settle s (l ++ 0 :: r) amount decimals price)
  | release {s} (before : After cap minimum marked s) (l r : List Nat)
      (amount now expiry : Nat) (row : s.book.lots = l ++ amount :: r)
      (positive : 0 < amount) (allowed : releaseAllowed true now expiry = true) :
      After cap minimum marked (refund s (l ++ 0 :: r) amount)
  | other {s} (before : After cap minimum marked s) (candidate decimals price : Nat)
      (fits : candidate ≤ cap - s.book.raised - s.book.total) :
      After cap minimum marked
        {s with book := {s.book with raised := s.book.raised + used candidate decimals price}}

def Accounted (cap minimum marked : Nat) (s : History) :=
  Round.Reach cap s.book ∧ 0 < minimum ∧ minimum ≤ marked ∧ marked ≤ cap ∧
  s.applied ≤ s.book.raised ∧
  s.book.total + s.applied + s.dust + s.released = marked

theorem accounted {cap minimum marked s} (h : After cap minimum marked s) :
    Accounted cap minimum marked s := by
  induction h with
  | mark base pos enough event =>
    have bound := (capacity base).2
    exact ⟨base, pos, by omega, by omega, Nat.zero_le _, by simp [event]⟩
  | @pay s _ l r a d p _ _ row _ _ ih =>
    have sum := (capacity ih.1).1
    simp [row] at sum
    have debit := usedBound a d p
    exact ⟨.settle ih.1 l r a d p row, ih.2.1, ih.2.2.1, ih.2.2.2.1, by
      simp only [settle, Accounted] at *
      constructor <;> omega⟩
  | @release s _ l r a _ _ row _ _ ih =>
    obtain ⟨sum, bound⟩ := capacity ih.1
    simp [row] at sum
    exact ⟨.replace ih.1 l r a 0 row (by omega), ih.2.1, ih.2.2.1, ih.2.2.2.1, by
      simp only [refund, Accounted] at *
      constructor <;> omega⟩
  | other _ a d p fit ih =>
    exact ⟨.allocate ih.1 a d p fit, ih.2.1, ih.2.2.1, ih.2.2.2.1,
      Nat.le_trans ih.2.2.2.2.1 (Nat.le_add_right _ _), ih.2.2.2.2.2⟩

-- Clearing the selected row before allocation frees enough room for
-- that exact commitment. Other open rows still reserve their share.
theorem candidateFits {cap minimum marked s} (h : After cap minimum marked s)
    (l r : List Nat) (amount : Nat) (row : s.book.lots = l ++ amount :: r) :
    amount ≤ cap - s.book.raised - (s.book.total - amount) := by
  obtain ⟨sum, bound⟩ := capacity (accounted h).1
  simp [row] at sum
  omega

theorem shortfall {cap minimum marked s} (h : After cap minimum marked s) :
    minimum - s.book.raised ≤ s.book.total + s.dust + s.released := by
  have facts := accounted h
  unfold Accounted at facts
  omega

theorem allApplied {cap minimum marked s} (h : After cap minimum marked s)
    (done : s.book.total = 0) (exactUnits : s.dust = 0) (noRefund : s.released = 0) :
    minimum ≤ s.book.raised := by
  have := shortfall h
  omega

-- Witnesses use the same minimum, commitment, token precision, price
-- and expiry as the isolated tests. At expiry the row is still locked.
def sample : History := ⟨⟨[100],100,0⟩,0,0,0⟩

private theorem initial : After (10^12) 100 100 sample := by
  have start : Round.Reach (10^12) ⟨[0],0,0⟩ := .start _ rfl
  exact .mark (.replace start [] [] 0 100 rfl (by decide)) (by decide) (by decide) rfl

theorem belowAfterSettlement :
    ∃ s, After (10^12) 100 100 s ∧ s.book.total = 0 ∧ s.book.raised = 99 ∧
      s.dust = 1 ∧ s.released = 0 := by
  exact ⟨_, .pay initial [] [] 100 6 (3 * wad) 604800 604800 rfl (by decide) (by decide),
    rfl, by decide, by decide, rfl⟩

theorem belowAfterExpiry :
    ∃ s, After (10^12) 100 100 s ∧ s.book.total = 0 ∧ s.book.raised = 0 ∧
      s.dust = 0 ∧ s.released = 100 := by
  exact ⟨_, .release initial [] [] 100 604801 604800 rfl (by decide) (by decide),
    rfl, rfl, rfl, rfl⟩

end Cyber.Minimum
