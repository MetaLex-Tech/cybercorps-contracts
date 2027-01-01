import Std

/-! Projection of one extant agreement in CyberAgreementRegistry. The date and
    count predicates are executable. The transition relation forgets signature
    bytes, authority, party uniqueness, the open-slot search and evidence checks.
    It admits extra sequences, so the safety proofs do not rely on those checks.
    Requests can still be appended after void. Only the terminal flags freeze. -/
namespace Cyber.Registry

def expired (expiry now : Nat) := decide (expiry > 0 ∧ expiry < now)
def delegated (delegate expiry now : Nat) :=
  decide (delegate ≠ 0 ∧ (expiry = 0 ∨ expiry > now))

theorem boundary (t : Nat) : expired t t = false ∧ expired 0 t = false := by
  simp [expired]

theorem delegateBoundary (t : Nat) (h : t > 0) (d : Nat) :
    delegated d t t = false ∧ (delegated d 0 t = true ↔ d ≠ 0) := by
  simp [delegated, Nat.ne_of_gt h]

def voidTest (expiry now priorRequests allocated signatures : Nat) (first : Bool) :=
  expired expiry now || decide (priorRequests + 1 = allocated) ||
    (first && decide (signatures = 1))

theorem voidCriterion (e t r a n : Nat) (first : Bool) :
    voidTest e t r a n first = true ↔
      (0 < e ∧ e < t) ∨ r + 1 = a ∨ first = true ∧ n = 1 := by
  simp [voidTest, expired, or_assoc]

theorem loneRequest (t a n : Nat) (first : Bool) (ha : 1 < a) :
    voidTest 0 t 0 a n first = true ↔ first = true ∧ n = 1 := by
  rw [voidCriterion]
  simp [show 1 ≠ a by omega]

structure Terms where
  parties : Nat
  expiry : Nat
  managed : Bool

structure State where
  signatures : Nat := 0
  requests : Nat := 0
  final : Bool := false
  voided : Bool := false
  deriving DecidableEq

inductive Step (p : Terms) : State → State → Prop
  | sign (s : State) (now : Nat)
      (openF : s.final = false) (openV : s.voided = false)
      (time : expired p.expiry now = false) :
      Step p s {s with
        signatures := s.signatures + 1
        final := !p.managed && decide (s.signatures + 1 = p.parties)}
  | request (s : State) (now allocated : Nat) (first : Bool)
      (openF : s.final = false) :
      Step p s {s with
        requests := s.requests + 1
        voided := s.voided || voidTest p.expiry now s.requests allocated s.signatures first}
  | finalize (s : State) (now : Nat)
      (openF : s.final = false) (openV : s.voided = false)
      (time : expired p.expiry now = false) (full : s.signatures = p.parties)
      (exists_ : 0 < p.parties) :
      Step p s {s with final := true}

inductive Reach (p : Terms) : State → Prop
  | init : Reach p {}
  | next {s t : State} : Reach p s → Step p s t → Reach p t

theorem finalSound {p : Terms} {s : State} (h : Reach p s) (hf : s.final = true) :
    s.voided = false ∧ s.signatures = p.parties ∧ 0 < p.parties := by
  cases h with
  | init => contradiction
  | next _ st =>
    cases st with
    | sign _ _ hv _ =>
      simp at hf
      exact ⟨hv, hf.2, by omega⟩
    | request _ _ _ ho => simp [ho] at hf
    | finalize _ _ hv _ full pos => exact ⟨hv, full, pos⟩

theorem voidPersists {p : Terms} {s t : State} (h : Step p s t) (hv : s.voided = true) :
    t.voided = true ∧ t.final = false ∧ t.signatures = s.signatures := by
  cases h with
  | request _ _ _ ho => simp [hv, ho]
  | sign _ _ h | finalize _ _ h => simp [hv] at h

theorem finalStops {p : Terms} {s t : State} (hf : s.final = true) : ¬Step p s t := by
  intro h
  cases h <;> simp_all

theorem autoFinalizes (p : Terms) (s : State) (hm : p.managed = false)
    (full : s.signatures + 1 = p.parties) :
    (!p.managed && decide (s.signatures + 1 = p.parties)) = true := by
  simp [hm, full]

end Cyber.Registry
