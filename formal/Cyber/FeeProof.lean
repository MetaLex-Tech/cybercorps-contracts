import Cyber.PaymentFee

/-! The caller's ABI bounds do not have to be assumed to prove equivalence.
    The term is extracted by a restricted translator. The semantics of casts,
    checked arithmetic, the translator and Solidity compiler are trust points. -/
namespace Cyber.Checked

theorem agrees (t : Fees.Terms) : run payment t = Fees.computeFee t := by
  by_cases free : Fees.exempt t
  · unfold Fees.exempt at free
    simp [run, payment, test, read, Fees.computeFee, Fees.exempt, or_assoc, free]
  unfold Fees.exempt at free
  by_cases over : t.amount * t.bps ≥ 2 ^ 256
  · have no := Nat.not_lt.mpr over
    simp [run, payment, test, read, eval, Fees.computeFee, Fees.exempt, Fees.limit,
      or_assoc, free, over, no]
  have yes := Nat.lt_of_not_ge over
  by_cases sub : t.amount < t.amount * t.bps / 10000 <;>
    simp [run, payment, test, read, eval, Fees.computeFee, Fees.exempt, Fees.limit,
      Fees.quoted, or_assoc, free, over, yes, sub]

theorem exactPayout {t : Fees.Terms} {p : Fees.Payout} (valid : Fees.Valid t)
    (result : run payment t = some p) :
    Fees.exactSplit t p ∧ p.2 ≤ t.amount / 10 := by
  rw [agrees] at result
  exact ⟨Fees.exact _ valid _ result, (Fees.payout _ valid _ result).2.1⟩

end Cyber.Checked
