import Std

/-! HolderLimitTracker._syncHolder, counts and HolderCapCondition.
    Each slot represents one holder in one attached printer generation.
    Credential status and the live/plan lot classification are inputs. -/
namespace Cyber.Holders

structure Holder where
  live : Bool
  accredited : Bool
  planOnly : Bool

structure Counters where
  total : Nat
  accredited : Nat
  plan : Nat
  both : Nat

def zero : Counters := ⟨0, 0, 0, 0⟩

def add (c : Counters) (h : Holder) : Counters :=
  if h.live then
    ⟨c.total + 1, c.accredited + h.accredited.toNat, c.plan + h.planOnly.toNat,
      c.both + (h.accredited && h.planOnly).toNat⟩
  else c

def remove (c : Counters) (h : Holder) : Counters :=
  if h.live then
    ⟨c.total - 1, c.accredited - h.accredited.toNat, c.plan - h.planOnly.toNat,
      c.both - (h.accredited && h.planOnly).toNat⟩
  else c

def book (rows : List Holder) := rows.foldr (fun h c => add c h) zero

private theorem removeAfterAdd (c : Counters) (h : Holder) :
    remove (add c h) h = c := by cases h with
  | mk l a p => cases l <;> simp [remove, add]

private theorem commute (c : Counters) (h x : Holder) :
    add (add c x) h = add (add c h) x := by
  unfold add
  cases h.live <;> cases x.live <;> simp [Nat.add_right_comm]

private theorem moveFirst (l u : List Holder) (h : Holder) :
    book (l ++ h :: u) = add (book (l ++ u)) h := by
  induction l with
  | nil => rfl
  | cons x l ih =>
    change add (book (l ++ h :: u)) x = add (add (book (l ++ u)) x) h
    rw [ih, commute]

-- The stored totals agree with a complete recount after replacing an
-- arbitrary row, including first receipt, reclassification and departure.
theorem resync (l u : List Holder) (old new : Holder) :
    add (remove (book (l ++ old :: u)) old) new = book (l ++ new :: u) := by
  rw [moveFirst, removeAfterAdd, moveFirst]

structure Counts where
  total : Nat
  nonAccredited : Nat
  excludingPlan : Nat
  nonAccreditedExcludingPlan : Nat

def report (c : Counters) : Counts :=
  let non := c.total - c.accredited
  ⟨c.total, non, c.total - c.plan, non - (c.plan - c.both)⟩

-- Count each kind independently as an oracle for the subtraction formulas.
def direct (rows : List Holder) : Counts :=
  ⟨rows.countP (·.live), rows.countP (fun h => h.live && !h.accredited),
   rows.countP (fun h => h.live && !h.planOnly),
   rows.countP (fun h => h.live && !h.planOnly && !h.accredited)⟩

def Consistent (c : Counters) :=
  c.both ≤ c.plan ∧ c.both ≤ c.accredited ∧ c.plan + c.accredited ≤ c.total + c.both

theorem consistent (rows : List Holder) : Consistent (book rows) := by
  induction rows with
  | nil => exact ⟨by decide, by decide, by decide⟩
  | cons h t ih =>
    change Consistent (add (book t) h)
    unfold Consistent at ih
    cases h with
    | mk l a p => cases l <;> cases a <;> cases p <;> simp [Consistent, add] <;> omega

theorem exactCounts (rows : List Holder) : report (book rows) = direct rows := by
  induction rows with
  | nil => rfl
  | cons h t ih =>
    have bounds := consistent t
    unfold Consistent at bounds
    simp only [direct, report, Counts.mk.injEq] at ih
    change report (add (book t) h) = direct (h :: t)
    cases h with
    | mk l a p =>
      cases l <;> cases a <;> cases p <;>
        simp [report, direct, add] <;> omega

def classAllows (c : Counts) (limit nonLimit : Nat)
    (ready existing exclude plan accredited : Bool) : Bool :=
  if limit == 0 && nonLimit == 0 then true
  else if !ready then false
  else if existing && !(exclude && plan) then true
  else
    let n := if exclude then c.excludingPlan else c.total
    let non := if exclude then c.nonAccreditedExcludingPlan else c.nonAccredited
    (limit == 0 || decide (n + 1 ≤ limit)) &&
      (nonLimit == 0 || accredited || decide (non + 1 ≤ nonLimit))

theorem requiresReady (c : Counts) (limit nonLimit : Nat)
    (existing exclude plan accredited : Bool) (h : 0 < limit ∨ 0 < nonLimit) :
    classAllows c limit nonLimit false existing exclude plan accredited = false := by
  have : ¬(limit = 0 ∧ nonLimit = 0) := by omega
  simp [classAllows, this]

theorem planExit (c : Counts) (limit nonLimit : Nat) (ready accredited : Bool) :
    classAllows c limit nonLimit ready true true true accredited =
    classAllows c limit nonLimit ready false true false accredited := by simp [classAllows]

theorem newNonAccredited (c : Counts) (n m : Nat) (ready x p : Bool)
    (ok : classAllows c n m ready false x p false) (pos : 0 < m) :
    (if x then c.nonAccreditedExcludingPlan else c.nonAccredited) + 1 ≤ m := by
  simp [classAllows, Nat.ne_of_gt pos] at ok
  exact ok.2.2

end Cyber.Holders
