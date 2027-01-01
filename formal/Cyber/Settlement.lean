import Cyber.Payment
import Cyber.FeeProof
import Cyber.Closing

/-! Connect the executable two-party protocol to the general escrow model.
    A signature by the named payer means payment was collected. The three
    historical flags here are ghost data, recovered from the control state.
    A finalized call requires a successful execution of the extracted fee
    calculation. Other calls do not need the fee calculation to succeed. -/
namespace Cyber.Settlement
open Payment Escrow

def entry (f : Fees.Terms) (s : Agreement) : Entry :=
  { terms := f, status := s.phase, pulls := s.signedB.toNat
    payouts := (s.phase == .finalized).toNat
    refunds := (s.phase == .voided && s.signedB).toNat }

def credit (cmd : Command) (f : Fees.Terms) : Nat :=
  if cmd == .pay || cmd == .atomic then f.amount else 0

def debit (cmd : Command) (f : Fees.Terms) (p : Fees.Payout) (s t : Agreement) : Nat :=
  if cmd == .finish || cmd == .atomic then p.1 + p.2
  else if s.phase == .paid && t.phase == .voided then f.amount else 0

def Accounting (a b : Entry) (i o : Nat) : Prop :=
  (a = b ∧ i = 0 ∧ o = 0) ∨ Move a b i o

private theorem unchanged (f : Fees.Terms) (s t : Agreement)
    (phase : t.phase = s.phase) (sig : t.signedB = s.signedB) :
    Accounting (entry f s) (entry f t) 0 0 :=
  .inl ⟨by simp [entry, phase, sig], rfl, rfl⟩

private theorem cleanup (f : Fees.Terms) (s t : Agreement)
    (prior : Payment.Sound s) (same : t.signedB = s.signedB)
    (phase : s.phase = t.phase ∨ t.phase = .voided ∧ s.phase ≠ .finalized) :
    Accounting (entry f s) (entry f t) 0
      (if s.phase == .paid && t.phase == .voided then f.amount else 0) := by
  rcases phase with eq | ⟨after, ne⟩
  · have zero : (s.phase == .paid && t.phase == .voided) = false := by
      rw [eq]; cases t.phase <;> rfl
    rw [zero]
    exact unchanged f s t eq.symm same
  cases h : s.phase with
  | pending =>
    right
    simpa [entry, h, after, same, prior.1 h] using
      Move.cancel (entry f s) h
  | paid =>
    right
    simpa [entry, h, after, same, prior.2.1 h] using
      Move.refund (entry f s) h
  | voided =>
    simp
    exact unchanged _ _ _ (after.trans h.symm) same
  | finalized => contradiction

private theorem asks (f : Fees.Terms) {s t : Agreement} {e n : Nat} {first via : Bool}
    (prior : Payment.Sound s) (ok : request s e n first via = some t) :
    Accounting (entry f s) (entry f t) 0
      (if s.phase == .paid && t.phase == .voided then f.amount else 0) := by
  cases first <;> simp [request] at ok
  all_goals
    obtain ⟨⟨_, h⟩, rfl⟩ := ok
    refine cleanup f s _ prior ?_ ?_
    · rfl
    simp [h]
    grind

-- These are exactly the successful control transitions exercised by
-- Vectors.lean, with arbitrary valid payment terms. The incoming balance
-- delta can be represented by a pull measured from zero, by pullIff.
theorem accounts {s t : Agreement} {e now : Nat} {cmd : Command}
    (prev : Payment.Reach e s) (ok : Payment.run s e now cmd = some t)
    (f : Fees.Terms) (valid : Fees.Valid f) (p : Fees.Payout)
    (computed : cmd = .finish ∨ cmd = .atomic → Checked.run Checked.payment f = some p) :
    Accounting (entry f s) (entry f t) (credit cmd f) (debit cmd f p s t) := by
  have prior := Payment.sound prev
  have paidIn := (pullIff 0 f.amount f.amount).mpr (by simp)
  simp only [Checked.agrees] at computed
  cases cmd with
  | sign =>
    simp [Payment.run] at ok
    obtain ⟨_, rfl⟩ := ok
    cases h : s.phase <;> simp [credit, debit, Accounting, entry, h]
  | pay =>
    simp [Payment.run] at ok
    obtain ⟨⟨⟨⟨_, h⟩,_⟩,_⟩, rfl⟩ := ok
    right
    simpa [credit, debit, entry, h, prior.1 h] using
      Move.fund (entry f s) h 0 f.amount paidIn
  | atomic =>
    simp [Payment.run] at ok
    obtain ⟨⟨⟨⟨⟨_, h⟩,_⟩,_⟩,_⟩, rfl⟩ := ok
    right
    simpa [credit, debit, entry, h, prior.1 h] using
      Move.atomic (entry f s) h 0 f.amount paidIn valid p (computed (.inr rfl))
  | finish =>
    simp [Payment.run] at ok
    obtain ⟨⟨⟨⟨_, h⟩,_⟩,_⟩, rfl⟩ := ok
    right
    simpa [credit, debit, entry, h, prior.2.1 h] using
      Move.settle (entry f s) h valid p (computed (.inl rfl))
  | directA | directB =>
    exact asks f prior ok
  | askA | askB | revoke =>
    simp only [Payment.run] at ok
    split at ok
    · exact asks f prior ok
    · contradiction
  | sync =>
    simp [Payment.run, active] at ok
    obtain ⟨⟨phase, _⟩, rfl⟩ := ok
    refine cleanup f s _ prior ?_ (.inr ⟨?_, by grind⟩) <;> rfl
  | expire =>
    simp only [Payment.run] at ok
    split at ok
    · contradiction
    next live =>
      split at ok
      · obtain rfl := Option.some.inj ok
        simp [active] at live
        refine cleanup f s _ prior ?_ (.inr ⟨?_, by grind⟩) <;> rfl
      · exact asks f prior ok

-- Updating a record without changing its phase, e.g. appending a
-- signature to a paid agreement, never debits the pooled counter.
def replace (pool : Pool) (l r : List Entry) (a b : Entry) (i o : Nat) : Pool :=
  { pool with
    entries := l ++ b :: r
    total := if a.status = b.status then pool.total else posted pool.total a b
    balance := pool.balance + i - o }

private theorem changed {a b i o} (h : Move a b i o) : a.status ≠ b.status := by
  cases h <;> simp_all

theorem pooled {s t : Agreement} {e now : Nat} {cmd : Command}
    (prev : Payment.Reach e s) (ok : Payment.run s e now cmd = some t)
    (f : Fees.Terms) (valid : Fees.Valid f) (p : Fees.Payout)
    (computed : cmd = .finish ∨ cmd = .atomic → Checked.run Checked.payment f = some p)
    (pool : Pool) (l r : List Entry) (consistent : Escrow.Sound pool)
    (atRow : pool.entries = l ++ entry f s :: r) :
    let i := credit cmd f
    let o := debit cmd f p s t
    let next := replace pool l r (entry f s) (entry f t) i o
    Escrow.Sound next ∧ next.balance + o = pool.balance + i ∧
    next.balance - next.total = pool.balance - pool.total := by
  dsimp only
  rcases accounts prev ok f valid p computed with ⟨eq, h, g⟩ | move
  · rw [← eq, h, g]
    simpa [replace, ← atRow] using consistent
  have diff := changed move
  have lower : held (entry f s) ≤ pool.total := by
    rw [consistent.1, atRow]
    simp [due]
    omega
  have flow := posting move pool.total lower
  have solvent := consistent.2.1
  simp only [replace, if_neg diff]
  exact ⟨preserved (.execute pool l r _ _ _ _ atRow move) consistent, by omega, by omega⟩

-- A managed registry needs two signatures and a finalizer call.
def terms (expiry : Nat) : Registry.Terms := ⟨2, expiry, true⟩

def record (s : Agreement) : Registry.State :=
  { signatures := s.signedA.toNat + s.signedB.toNat
    requests := s.askedA.toNat + s.askedB.toNat
    final := decide (s.phase = .finalized)
    voided := s.voided }

def Paired (e : Nat) (s : Agreement) :=
  Closing.Path (terms e) s.phase (record s)

private theorem pay {s : Agreement} {e n : Nat} (prev : Paired e s)
    (phase : s.phase = .pending) (free : s.voided = false) (before : Registry.expired e n = false)
    (fresh : s.signedB = false) :
    Paired e {s with phase := .paid, signedB := true} := by
  have step := Registry.Step.sign (p := terms e) (record s) n (by simp [record, phase]) free before
  unfold Paired at *
  rw [phase] at prev
  simpa [record, terms, fresh] using Closing.Path.pay (.registry prev step)

private theorem finish {s : Agreement} {e n : Nat} (prev : Paired e s)
    (phase : s.phase = .paid) (free : s.voided = false) (before : Registry.expired e n = false)
    (a : s.signedA) (b : s.signedB) : Paired e {s with phase := .finalized} := by
  have step := Registry.Step.finalize (p := terms e) (record s) n (by simp [record, phase]) free before
    (by simp [record, terms, a, b]) (by simp [terms])
  unfold Paired at *
  rw [phase] at prev
  exact Closing.Path.finish (.registry prev step) rfl

private theorem sync {s : Agreement} {e : Nat} (prev : Paired e s)
    (live : active s) (decision : s.voided) : Paired e {s with phase := .voided} := by
  simp [active] at live
  have h := Closing.Path.cleanup prev live decision
  have ne : s.phase ≠ .finalized := by grind
  simpa [Paired, record, ne] using h

private theorem asked {s t : Agreement} {e n : Nat} {first via : Bool}
    (prev : Paired e s) (ok : request s e n first via = some t) : Paired e t := by
  let prior := if first then s.askedA else s.askedB
  unfold request at ok
  by_cases test : (prior || s.phase == .finalized) = true
  · rw [if_pos test] at ok; contradiction
  · rw [if_neg test] at ok
    have h : prior = false ∧ s.phase ≠ .finalized := by simpa using test
    obtain rfl := Option.some.inj ok
    let decision := s.voided || Registry.voidTest e n (record s).requests 2 (record s).signatures first
    let changed := {record s with requests := (record s).requests + 1, voided := decision}
    have step : Registry.Step (terms e) (record s) changed :=
      .request _ n 2 first (by simp [record, h.2])
    have r := Closing.Path.registry prev step
    have both : Closing.Path (terms e) (if via && decision then .voided else s.phase) changed := by
      split
      next choice =>
        have decided : changed.voided := (Bool.and_eq_true_iff.mp choice).2
        cases phase : s.phase with
        | finalized => exact False.elim (h.2 phase)
        | voided => exact phase ▸ r
        | pending => exact .cleanup r (.inl phase) decided
        | paid => exact .cleanup r (.inr phase) decided
      · exact r
    have zero : (if via && decision then Status.voided else s.phase) ≠ .finalized := by
      split <;> simp [h.2]
    unfold Paired
    change Closing.Path (terms e) (if via && decision then .voided else s.phase) _
    suffices ∀ z, z = changed →
        Closing.Path (terms e) (if via && decision then .voided else s.phase) z by
      apply this
      have req : (s.askedA || first).toNat + (s.askedB || !first).toNat =
          s.askedA.toNat + s.askedB.toNat + 1 := by
        cases first <;> simp [prior] at h ⊢ <;> simp [h] <;> omega
      have flag : (decide ((if via && decision then Status.voided else s.phase) = .finalized)) =
          decide (s.phase = .finalized) := by rw [decide_eq_false zero, decide_eq_false h.2]
      simp only [decision, record] at flag
      unfold record changed
      dsimp only
      rw [req, flag]
      rfl
    exact fun _ hz => hz.symm ▸ both

-- Every committed modeled call can be ordered into registry updates and
-- finalizer updates giving exactly the observed state, including direct
-- requests made after a registry void. This is a boundary projection.
theorem paired {e s} (prev : Payment.Reach e s) : Paired e s := by
  induction prev with
  | start => exact Closing.Path.proposal
  | @next a b prev now cmd ok ih =>
    cases cmd with
    | sign =>
      simp [Payment.run, active] at ok
      obtain ⟨⟨⟨⟨⟨live, free⟩, before⟩, _⟩, fresh⟩, rfl⟩ := ok
      have ne : a.phase ≠ .finalized := by grind
      have step := Registry.Step.sign (p := terms e) (record a) now (by simp [record, ne]) free before
      simpa [record, Paired, terms, ne, fresh, Nat.add_comm] using Closing.Path.registry ih step
    | pay =>
      simp [Payment.run] at ok
      obtain ⟨⟨⟨⟨⟨⟨_, free⟩, before⟩, phase⟩, _⟩, fresh⟩, rfl⟩ := ok
      exact pay ih phase free before fresh
    | atomic =>
      simp [Payment.run] at ok
      obtain ⟨⟨⟨⟨⟨⟨⟨_, free⟩, before⟩, phase⟩, _⟩, fresh⟩, signed⟩, rfl⟩ := ok
      exact finish (pay ih phase free before fresh) rfl free before signed rfl
    | finish =>
      simp [Payment.run] at ok
      obtain ⟨⟨⟨⟨⟨⟨_, free⟩, before⟩, phase⟩, sa⟩, sb⟩, rfl⟩ := ok
      exact finish ih phase free before sa sb
    | directA | directB => exact asked ih ok
    | askA | askB | revoke =>
      simp only [Payment.run] at ok
      split at ok
      · exact asked ih ok
      · contradiction
    | sync =>
      simp [Payment.run] at ok
      obtain ⟨⟨live, voided⟩, rfl⟩ := ok
      exact sync ih live voided
    | expire =>
      simp only [Payment.run] at ok
      split at ok
      · contradiction
      next live =>
        split at ok
        next voided =>
          obtain rfl := Option.some.inj ok
          simp at live
          exact sync ih live.1 voided
        · exact asked ih ok

end Cyber.Settlement
