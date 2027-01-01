import Cyber.Holders

/-! HolderLimitTracker. A generation has its own range, lot states and
    counters. Model successful calls with non-overflowing counters. Supply
    can be unavailable on attach. The first successful backfill then fixes
    the target. Readiness says nothing about correctness of the input data. -/
namespace Cyber.Lots

structure Scan where
  generation : Nat := 0
  attached : Bool := false
  started : Bool := false
  cursor : Nat := 0
  target : Nat := 0
  ready : Bool := false

def attach (s : Scan) (supply : Option Nat) : Scan :=
  {generation := s.generation + 1, attached := true, started := supply.isSome,
   target := supply.getD 0, ready := supply == some 0}

def advance (s : Scan) (supply count : Nat) : Scan :=
  let target := if s.started then s.target else supply
  let stop := min (s.cursor + count) target
  {s with started := true, cursor := stop, target, ready := s.ready || stop == target}

def ready (s : Scan) := s.attached && s.ready

inductive Reach : Scan → Prop
  | init : Reach {}
  | start {s} (prev : Reach s) (supply : Option Nat) : Reach (attach s supply)
  | stop {s} (prev : Reach s) : Reach {s with attached := false}
  | backfill {s} (prev : Reach s) (on : s.attached) (supply count : Nat) :
      Reach (advance s supply count)

def Sound (s : Scan) :=
  s.cursor ≤ s.target ∧ (s.started = false → s.target = 0) ∧
  (s.ready = true ↔ s.started = true ∧ s.cursor = s.target)

theorem scanSound {s} (h : Reach s) : Sound s := by
  induction h with
  | init => simp [Sound]
  | start prev supply _ => cases supply <;> simp [Sound, attach] <;> omega
  | stop _ ih => exact ih
  | @backfill s _ _ supply count ih =>
    unfold Sound at ih
    simp [Sound, advance]
    cases h : s.started <;> simp_all <;> omega

theorem readiness {s} (h : Reach s) :
    ready s = true ↔ s.attached = true ∧ s.started = true ∧ s.cursor = s.target := by
  simp [ready, (scanSound h).2.2]

theorem progress {s} (h : Reach s) (started : s.started = true) (supply count : Nat) :
    let t := advance s supply count
    t.generation = s.generation ∧ t.target = s.target ∧ s.cursor ≤ t.cursor ∧
    (count ≥ s.target - s.cursor → t.ready = true) := by
  have hc := (scanSound h).1
  simp [advance, started]
  omega

structure Lot where
  owner : Nat := 0
  live : Bool := false
  label : Nat := 0
  deriving DecidableEq

-- Remember a plan label through a void while the registered owner stays
-- the same. Drop it on an owner change before computing live membership.
def sync (old : Lot) (owner : Nat) (live : Bool) : Lot :=
  ⟨owner, live && owner != 0, if old.label == owner then old.label else 0⟩

theorem idempotent (l : Lot) (owner : Nat) (live : Bool) :
    sync (sync l owner live) owner live = sync l owner live := by
  simp [sync]
  split <;> simp_all

theorem noCarry (l : Lot) (owner : Nat) (live : Bool) (prior : l.label = 0 ∨ l.label = l.owner)
    (changed : owner ≠ l.owner) : (sync l owner live).label = 0 := by
  rcases prior with h | h <;> simp [sync, h, Ne.symm changed]

structure Totals where
  live : Nat := 0
  plan : Nat := 0

def credit (who : Nat) (lot : Lot) : Nat := (lot.live && lot.owner == who).toNat

def labeled (who : Nat) (lot : Lot) : Nat :=
  (lot.live && lot.owner == who && who != 0 && lot.label == who).toNat

def count (who : Nat) (lots : List Lot) : Totals :=
  ⟨(lots.map (credit who)).sum, (lots.map (labeled who)).sum⟩

def update (who : Nat) (c : Totals) (old new : Lot) : Totals :=
  ⟨c.live - credit who old + credit who new, c.plan - labeled who old + labeled who new⟩

theorem recount (who : Nat) (l r : List Lot) (old new : Lot) :
    update who (count who (l ++ old :: r)) old new = count who (l ++ new :: r) := by
  simp [update, count]
  omega

theorem subset (who : Nat) (lots : List Lot) : (count who lots).plan ≤ (count who lots).live := by
  induction lots with
  | nil => exact Nat.le_refl 0
  | cons x xs ih =>
    have h : labeled who x ≤ credit who x := by
      cases eq : x.live && x.owner == who <;> simp [labeled, credit, eq]
      cases who != 0 && x.label == who <;> simp [Bool.toNat] <;> omega
    exact Nat.add_le_add h ih

def classify (c : Totals) (booked : Bool) : Holders.Holder :=
  ⟨c.live > 0, c.live > 0 && booked, c.live > 0 && c.plan == c.live⟩

-- Link per-lot counters to the global four-holder-category update. The
-- old and new booking decisions are independent inputs from the badge.
theorem reclassify (who : Nat) (l r : List Lot) (old new : Lot)
    (left right : List Holders.Holder) (before after : Bool) :
    let a := count who (l ++ old :: r)
    let b := update who a old new
    let h := classify a before
    let totals := Holders.book (left ++ h :: right)
    Holders.report (Holders.add (Holders.remove totals h) (classify b after)) =
      Holders.direct (left ++ classify (count who (l ++ new :: r)) after :: right) := by
  dsimp only
  rw [recount, Holders.resync, Holders.exactCounts]

end Cyber.Lots
