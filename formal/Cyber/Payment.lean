import Cyber.Escrow
import Cyber.Registry

/-! Direct, two-party paid agreements. Alice is first, Bob is the named payer.
    Signatures, approvals and token transfers are valid, and there are no
    conditions. A refusal rolls back the whole transaction. A direct registry
    request and a request through the finalizer have different local effects.
    The general pool proof in Escrow does not need the two-party restriction. -/
namespace Cyber.Payment
open Escrow

structure Agreement where
  phase : Status := .pending
  signedA : Bool := false
  signedB : Bool := false
  askedA : Bool := false
  askedB : Bool := false
  voided : Bool := false
  deriving DecidableEq

inductive Command where
  | sign | pay | atomic | finish | askA | askB | revoke | directA | directB | sync | expire
  deriving DecidableEq

def active (s : Agreement) := s.phase == .pending || s.phase == .paid

def request (s : Agreement) (expiry now : Nat) (first throughFinalizer : Bool) : Option Agreement :=
  if (if first then s.askedA else s.askedB) || s.phase == .finalized then none
  else
    let decision := s.voided || Registry.voidTest expiry now
      (s.askedA.toNat + s.askedB.toNat) 2 (s.signedA.toNat + s.signedB.toNat) first
    some {s with
      askedA := s.askedA || first
      askedB := s.askedB || !first
      voided := decision
      phase := if throughFinalizer && decision then .voided else s.phase}

def run (s : Agreement) (expiry now : Nat) (cmd : Command) : Option Agreement :=
  let past := Registry.expired expiry now
  let live := active s && !s.voided && !past
  let eligible := live && s.phase == .pending && !s.askedB && !s.signedB
  match cmd with
  | .sign => if live && !s.askedA && !s.signedA then some {s with signedA := true} else none
  | .pay => if eligible then some {s with phase := .paid, signedB := true} else none
  | .atomic => if eligible && s.signedA then some {s with phase := .finalized, signedB := true} else none
  | .finish =>
    if live && s.phase == .paid && s.signedA && s.signedB then some {s with phase := .finalized}
    else none
  | .askA | .askB => if active s then request s expiry now (cmd == .askA) true else none
  | .revoke => if s.phase == .pending then request s expiry now true true else none
  | .directA | .directB => request s expiry now (cmd == .directA) false
  | .sync => if active s && s.voided then some {s with phase := .voided} else none
  | .expire =>
    if !active s || !past then none
    else if s.voided then some {s with phase := .voided}
    else request s expiry now (!s.askedA) true

theorem requestNeedsVoid {s t : Agreement} {e n : Nat} {first via : Bool}
    (h : request s e n first via = some t) (stillLive : t.voided = false) : t.phase = s.phase := by
  unfold request at h
  split at h <;> split at h <;> try contradiction
  all_goals
    obtain rfl := Option.some.inj h
    simp only at stillLive
    simp [stillLive]

theorem directKeepsPhase {s t : Agreement} {e n : Nat} {first : Bool}
    (h : request s e n first false = some t) : t.phase = s.phase := by
  unfold request at h
  split at h <;> split at h <;> try contradiction
  all_goals
    obtain rfl := Option.some.inj h
    simp

theorem blocked (s : Agreement) (e t : Nat) :
    (s.askedA → run s e t .sign = none) ∧
    (s.askedB → run s e t .pay = none ∧ run s e t .atomic = none) := by
  constructor <;> intro h <;> simp [run, h]

theorem paidNoRevoke (s : Agreement) (e t : Nat) (h : s.phase = .paid) :
    run s e t .revoke = none := by simp [run, h]

theorem expiresOnlyAfter (s : Agreement) (e t : Nat) (early : e = 0 ∨ t ≤ e) :
    run s e t .expire = none := by
  have x : Registry.expired e t = false := by simp [Registry.expired]; omega
  simp [run, x]

-- Compare two terminal paths for the same fully signed paid agreement.
-- An external void strands the payment until cleanup. It does not burn it.
theorem delayedRefund :
    let paid : Agreement := {phase := .paid, signedA := true, signedB := true}
    let requested := {paid with askedA := true}
    let external := {requested with askedB := true, voided := true}
    run paid 0 1 .directA = some requested ∧
    run requested 0 1 .directB = some external ∧
    external.phase = .paid ∧ run external 0 1 .finish = none ∧
    run external 0 1 .sync = some {external with phase := .voided} ∧
    run requested 0 1 .askB = some {external with phase := .voided} := by decide

-- Project the change onto per-agreement cash movements. A failed external
-- transfer leaves both the signature and status changes uncommitted.
def commitPull (s : Agreement) (trial : Option Agreement) (before after amount : Nat) : Agreement :=
  if exactPull before after amount then trial.getD s else s

theorem mismatchRollback (s : Agreement) (trial : Option Agreement) (x y a : Nat) (bad : y ≠ x + a) :
    commitPull s trial x y a = s := by
  simp [commitPull, pullIff, bad]

-- Every successful call is represented, even one that leaves an unpaid
-- proposal pending. Dates can vary independently on every step.
inductive Reach (expiry : Nat) : Agreement → Prop
  | start : Reach expiry {}
  | next {s t} (prev : Reach expiry s) (now : Nat) (cmd : Command)
      (h : run s expiry now cmd = some t) : Reach expiry t

def Sound (s : Agreement) :=
  (s.phase = .pending → s.signedB = false) ∧ (s.phase = .paid → s.signedB = true) ∧
  (s.phase = .finalized → s.signedA = true ∧ s.signedB = true ∧ s.voided = false) ∧
  (s.phase = .voided → s.voided = true)

private theorem requestSound {s t : Agreement} {e n : Nat} {first via : Bool}
    (prev : Sound s) (h : request s e n first via = some t) : Sound t := by
  cases first <;> simp [request] at h
  all_goals
    obtain ⟨⟨_, openF⟩, rfl⟩ := h
    unfold Sound at *
    split <;> simp_all

theorem sound {e s} (h : Reach e s) : Sound s := by
  induction h with
  | start => simp [Sound]
  | @next s t prev now cmd h ih =>
    cases cmd <;> simp only [run] at h
    all_goals
      repeat' first | exact requestSound ih h | split at h | contradiction
    all_goals
      obtain rfl := Option.some.inj h
      simp [Sound, active] at * <;> grind

end Cyber.Payment
