import Cyber.Registry
import Cyber.Escrow

/-! Cross-contract projection for the paid document path only. Inside one
    successful transaction, order registry updates before local status changes.
    This represents the result after all external calls return, including the
    combined sign, pay and finalize path. It says nothing about callback reads.
    A registry void can precede a local refund by any number of steps. -/
namespace Cyber.Closing
open Registry Escrow

inductive Path (p : Terms) : Status → State → Prop
  | proposal : Path p .pending {}
  | registry {phase r r'} (h : Path p phase r) (step : Step p r r') : Path p phase r'
  | pay {r} (h : Path p .pending r) : Path p .paid r
  | finish {r} (h : Path p .paid r) (returned : r.final = true) : Path p .finalized r
  | cleanup {phase r} (h : Path p phase r)
      (active : phase = .pending ∨ phase = .paid) (checked : r.voided = true) : Path p .voided r

theorem reachable {p s r} (h : Path p s r) : Registry.Reach p r := by
  induction h with
  | proposal => exact .init
  | registry _ step ih => exact .next ih step
  | pay _ ih | finish _ _ ih | cleanup _ _ _ ih => exact ih

theorem terminalFlags {p s r} (h : Path p s r) :
    (s = .finalized → r.final = true) ∧ (s = .voided → r.voided = true) := by
  induction h with
  | proposal => simp
  | registry _ step ih =>
    constructor
    · intro hf
      exact False.elim (finalStops (ih.1 hf) step)
    · intro hv
      exact (voidPersists step (ih.2 hv)).1
  | pay => simp
  | finish _ returned _ => simp [returned]
  | cleanup _ _ checked _ => simp [checked]

theorem finalized {p r} (h : Path p .finalized r) :
    r.final = true ∧ r.voided = false ∧ r.signatures = p.parties := by
  have hf := (terminalFlags h).1 rfl
  obtain ⟨hv, full, _⟩ := finalSound (reachable h) hf
  exact ⟨hf, hv, full⟩

theorem voided {p r} (h : Path p .voided r) :
    r.voided = true ∧ r.final = false := by
  have hv := (terminalFlags h).2 rfl
  refine ⟨hv, ?_⟩
  cases hf : r.final with
  | false => rfl
  | true => exact hv.symm.trans (finalSound (reachable h) hf).1

end Cyber.Closing
