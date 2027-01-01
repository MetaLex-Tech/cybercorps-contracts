import Cyber.Fees

/-! One fungible payment token, arbitrarily many agreements, transaction boundaries.
    The vault starts empty. A successful token pull credits the measured delta.
    Transfers debit their stated amount. Donations are allowed. The model drops
    eligibility tests unrelated to accounting. It does not model reentrancy,
    rebases, malicious balance queries, or intermediate callback states. -/
namespace Cyber.Escrow
open Fees

inductive Status where
  | pending | paid | finalized | voided
  deriving DecidableEq

-- The three counters are ghost history, absent from Solidity storage.
structure Entry where
  terms : Terms
  status : Status := .pending
  pulls : Nat := 0
  payouts : Nat := 0
  refunds : Nat := 0

def held (s : Entry) : Nat := if s.status = .paid then s.terms.amount else 0

def Once (s : Entry) : Prop :=
  s.pulls ≤ 1 ∧ s.payouts + s.refunds + (if s.status = .paid then 1 else 0) = s.pulls ∧
  (s.status = .pending → s.pulls = 0)

def exactPull (before after amount : Nat) : Bool :=
  if after < before then false else decide (after - before = amount)

theorem pullIff (x y a : Nat) : exactPull x y a = true ↔ y = x + a := by
  unfold exactPull
  split <;> simp <;> omega

-- The last two arguments are the token credit and debit for this call.
inductive Move : Entry → Entry → Nat → Nat → Prop
  | fund (s : Entry) (p : s.status = .pending) (x y : Nat)
      (ok : exactPull x y s.terms.amount = true) :
      Move s {s with status := .paid, pulls := s.pulls + 1} (y - x) 0
  | settle (s : Entry) (p : s.status = .paid) (v : Valid s.terms) (split : Payout)
      (h : computeFee s.terms = some split) :
      Move s {s with status := .finalized, payouts := s.payouts + 1} 0 (split.1 + split.2)
  | atomic (s : Entry) (p : s.status = .pending) (x y : Nat)
      (ok : exactPull x y s.terms.amount = true) (v : Valid s.terms) (split : Payout)
      (h : computeFee s.terms = some split) :
      Move s {s with status := .finalized, pulls := s.pulls + 1, payouts := s.payouts + 1}
        (y - x) (split.1 + split.2)
  | cancel (s : Entry) (p : s.status = .pending) :
      Move s {s with status := .voided} 0 0
  | refund (s : Entry) (p : s.status = .paid) :
      Move s {s with status := .voided, refunds := s.refunds + 1} 0 s.terms.amount

theorem termsStable {a b i o} (h : Move a b i o) : b.terms = a.terms := by
  cases h <;> rfl

theorem terminal {a b i o} (h : Move a b i o) :
    a.status ≠ .finalized ∧ a.status ≠ .voided := by
  cases h <;> simp_all

theorem preservesOnce {a b i o} (h : Move a b i o) (ha : Once a) : Once b := by
  cases h <;> simp_all [Once] <;> omega

theorem flow {a b i o} (h : Move a b i o) : held a + i = held b + o := by
  cases h with
  | fund p x y ok =>
    rw [(pullIff _ _ _).mp ok]
    simp [held, p]
  | settle p v split h =>
    rw [(Fees.exact _ v split h).1]
    simp [held, p]
  | atomic p x y ok v split h =>
    rw [(pullIff _ _ _).mp ok, (Fees.exact _ v split h).1]
    simp [held, p]
  | cancel p | refund p => simp [held, p]

-- Solidity posts the face amount to totalEscrowed. It does not post the
-- token balance delta, and the atomic path does not touch the total.
def posted (total : Nat) (a b : Entry) :=
  if a.status = .paid then total - a.terms.amount
  else if b.status = .paid then total + a.terms.amount
  else total

theorem posting {a b i o} (h : Move a b i o) (total : Nat) (enough : held a ≤ total) :
    posted total a b + o = total + i := by
  have f := flow h
  cases h <;> simp_all [held, posted] <;> omega

def due (xs : List Entry) := (xs.map held).sum

structure Pool where
  entries : List Entry := []
  total : Nat := 0
  balance : Nat := 0
  fee : Nat := 0
  platform : Nat := 0

def Sound (p : Pool) :=
  p.total = due p.entries ∧ p.total ≤ p.balance ∧ ∀ e ∈ p.entries, Once e

-- Prefix and suffix select a single existing row without reordering any other row.
inductive Action : Pool → Pool → Prop
  | propose (p : Pool) (t : Terms) (v : Valid t) (rate : t.bps = p.fee)
      (payee : t.platform = p.platform) :
      Action p {p with entries := {terms := t} :: p.entries}
  | configure (p : Pool) (fee platform : Nat) :
      Action p {p with fee, platform}
  | donate (p : Pool) (amount : Nat) :
      Action p {p with balance := p.balance + amount}
  | execute (p : Pool) (pre post : List Entry) (a b : Entry) (i o : Nat)
      (atEntry : p.entries = pre ++ a :: post) (step : Move a b i o) :
      Action p {p with
        entries := pre ++ b :: post
        total := posted p.total a b
        balance := p.balance + i - o}

theorem configStable (p : Pool) (fee platform : Nat) :
    ({p with fee, platform} : Pool).entries = p.entries := rfl

theorem preserved {p q} (h : Action p q) (hp : Sound p) : Sound q := by
  obtain ⟨eq, solvent, once⟩ := hp
  cases h with
  | propose t _ _ _ =>
    simp [Sound, due, held, Once] at *
    exact ⟨eq, solvent, once⟩
  | configure | donate => exact ⟨eq, by simp; omega, once⟩
  | execute pre post a b i o atEntry step =>
    rw [atEntry] at eq once
    have conservation := flow step
    have covered : held a ≤ p.total := by
      simp [due] at eq
      omega
    have changed := posting step p.total covered
    refine ⟨?_, ?_, ?_⟩
    · simp [due] at eq ⊢
      omega
    · simp only
      omega
    · intro e he
      simp only [List.mem_append, List.mem_cons] at he
      rcases he with left | rfl | right
      · exact once e (List.mem_append_left _ left)
      · exact preservesOnce step (once a (by simp))
      · exact once e (List.mem_append_right _ (List.mem_cons_of_mem _ right))

inductive Reach : Pool → Prop
  | init : Reach {}
  | next {p q} : Reach p → Action p q → Reach q

theorem solvency {p} (reach : Reach p) : Sound p := by
  induction reach with
  | init => simp [Sound, due]
  | next _ h ih => exact preserved h ih

end Cyber.Escrow
