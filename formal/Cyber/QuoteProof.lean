import Cyber.Trade
import Cyber.Quote

/-! Check the extracted price block before the later calls and writes.
    A successful quote is necessary for acceptance. It is not sufficient:
    eligibility, consent, time, funding and the other checks remain separate. -/
namespace Cyber.Trade
open Word

@[local simp] private theorem rejected : (failure : Option Unit) = none := rfl

private theorem floorTest (k n : Nat) :
    both (gt (some n) (some 0)) (ltW (some k) (some n)) = some (decide (k < n)) := by
  by_cases pos : 0 < n
  · simp [both, gt, ltW, pos]
  simp [both, gt, show n = 0 by omega]

theorem floorChecked (k cost minU minP : Nat) :
    checkFloor k cost minU minP = if minU ≤ k ∧ minP ≤ cost then some () else none := by
  by_cases a : k < minU <;> by_cases b : cost < minP <;>
    simp [checkFloor, floorTest, a, b, Nat.le_of_not_lt, ← Nat.not_lt]

private theorem difference (a b : Nat) :
    select (gt (some a) (some b)) (sub (some a) (some b)) (some 0) = some (a - b) := by
  by_cases gt' : a > b
  · simp [select, gt, sub, gt', show ¬a < b by omega]
  simp [select, gt, gt', show a - b = 0 by omega]

def Quoted (t : Terms) (b : Book) (k minU minP : Nat) : Prop :=
  let cost := charge t b.accepted b.paid k
  let total := target t (b.accepted + k)
  0 < k ∧ b.accepted + k ≤ t.units ∧ t.price * (b.accepted + k) < Index.limit ∧
  (0 < t.price → 0 < cost) ∧
  (b.accepted + k < t.units →
    minU ≤ k ∧ minP ≤ cost ∧ minU ≤ t.units - (b.accepted + k) ∧ minP ≤ t.price - total)

def evaluate (t : Terms) (b : Book) (k minU minP : Nat) :=
  Word.quote t.units t.price b.accepted b.paid k minU minP

theorem quoteChecked {t : Terms} {b : Book} (r : Reach t b) (input : t.units < Index.limit)
    (k minU minP q : Nat) :
    evaluate t b k minU minP = some q ↔
      Quoted t b k minU minP ∧ q = charge t b.accepted b.paid k := by
  have ok := (conservation r).1
  have notOver : ¬ t.units < b.accepted := by omega
  by_cases zero : k = 0
  · simp [Quoted, evaluate, Word.quote, eq, zero]
  by_cases high : k > t.units - b.accepted
  · simp [Quoted, evaluate, Word.quote, eq, gt, sub, notOver, high,
      show ¬ b.accepted + k ≤ t.units by omega]
  have fit : b.accepted + k ≤ t.units := by omega
  have fits : b.accepted + k < Index.limit := by omega
  have pos : 0 < t.units := by omega
  have cap : target t (b.accepted + k) ≤ t.price :=
    Nat.div_le_of_le_mul (by rw [Nat.mul_comm t.units]; exact Nat.mul_le_mul_left t.price fit)
  have remaining : sub (some t.units) (some b.accepted) = some (t.units - b.accepted) := by
    simp [sub, notOver]
  have room : sub (some (t.units - b.accepted)) (some k) = some (t.units - (b.accepted + k)) := by
    simp [sub, show ¬ t.units - b.accepted < k by omega, Nat.sub_sub]
  have left : sub (some t.price) (some (target t (b.accepted + k))) =
      some (t.price - target t (b.accepted + k)) := by simp [sub, Nat.not_lt.mpr cap]
  by_cases over : t.price * (b.accepted + k) < Index.limit
  case neg =>
    simp [Quoted, evaluate, Word.quote, eq, gt, remaining, add, mulW, divW, bounded, fits, over]
  have calcPrice : divW (mulW (some t.price) (add (some b.accepted) (some k))) (some t.units) =
      some (target t (b.accepted + k)) := by
    simp [divW, mulW, add, bounded, fits, over, target, Nat.ne_of_gt pos]
  simp only [evaluate, Word.quote, remaining, calcPrice, Option.bind_eq_bind, Option.bind_some, difference,
    left, room, floorChecked, Quoted, charge]
  simp [eq, gt, ltW, both, zero, high, fit, over]
  split <;> simp
  all_goals split <;> simp [Option.bind_eq_some_iff]
  all_goals omega

-- If the other guards pass with the same inputs, successful pricing
-- discharges the arithmetic premises of the inductive acceptance rule.
theorem acceptQuoted {t : Terms} {b : Book} (r : Reach t b) (input : t.units < Index.limit)
    (active : b.cancelled = false) {k minU minP q : Nat}
    (result : evaluate t b k minU minP = some q) :
    Reach t (accept t b k) ∧ b.paid + q = target t (b.accepted + k) := by
  obtain ⟨⟨pos, fits, _, priced, _⟩, rfl⟩ := (quoteChecked r input _ _ _ _).mp result
  exact ⟨.take r k active pos fits priced, afterAcceptance r k priced⟩

-- Minima can change after posting. Neither minimum affects a fill of
-- all remaining units, but the checked multiplication still has to fit.
theorem quoteRemainder {t : Terms} {b : Book} (r : Reach t b) (input : t.units < Index.limit)
    (gap : b.accepted < t.units) (minU minP : Nat) :
    evaluate t b (t.units - b.accepted) minU minP = some (t.price - b.paid) ↔
    t.price * t.units < Index.limit := by
  have eq : b.accepted + (t.units - b.accepted) = t.units := Nat.add_sub_of_le (by omega)
  have cost : charge t b.accepted b.paid (t.units - b.accepted) = t.price - b.paid := by
    unfold charge target
    rw [eq, Nat.mul_div_cancel _ (Nat.zero_lt_of_lt gap)]
  have positive : 0 < t.price → 0 < t.price - b.paid := fun h => (remainingPrice r h gap).2
  rw [quoteChecked r input]
  simp [Quoted, cost, eq]
  omega

end Cyber.Trade
