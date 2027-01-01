import Std

/-! BorgAuth projects each adapter call to its outcome for the requested role.
    Absence and revert both deny access when the direct check fails. -/
namespace Cyber.Access

inductive Adapter where
  | absent
  | failed
  | returns (role : Nat)
  deriving DecidableEq

def authorize (direct needed : Nat) (a : Adapter) : Bool :=
  if direct < needed then
    match a with
    | .returns r => decide (r ≥ needed)
    | _ => false
  else true

def exactRole (direct needed : Nat) (a : Adapter) : Bool :=
  if direct != needed then
    match a with
    | .returns r => decide (r = needed)
    | _ => false
  else true

theorem threshold (d r : Nat) (a : Adapter) :
    authorize d r a = true ↔ r ≤ d ∨ ∃ x, a = .returns x ∧ r ≤ x := by
  cases a <;> simp [authorize] <;> omega

theorem equality (d r : Nat) (a : Adapter) :
    exactRole d r a = true ↔ d = r ∨ a = .returns r := by
  cases a <;> simp [exactRole] <;> omega

theorem officer (a : Adapter) : authorize 200 99 a = true ∧ exactRole 200 99 .absent = false := by
  simp [authorize, exactRole]

-- One BorgAuth instance. Key 0 denotes the zero address. A sender is nonzero.
structure Book where
  role : Nat → Nat
  pending : Nat

def write (s : Book) (who value : Nat) : Book :=
  {s with role := fun k => if k = who then value else s.role k}

def accept (s : Book) (who : Nat) : Option Book :=
  if who != s.pending then none else some {write s who 99 with pending := 0}

theorem transfer (s t : Book) (who : Nat) (h : accept s who = some t) :
    who = s.pending ∧ t.pending = 0 ∧ t.role who = 99 ∧
    (∀ k, k ≠ who → t.role k = s.role k) := by
  simp [accept] at h
  obtain ⟨h, rfl⟩ := h
  simp [write, h]
  intro k hk
  simp [hk]

theorem noRepeat (s t : Book) (who next : Nat) (h : accept s who = some t) (nz : next ≠ 0) :
    accept t next = none := by
  simp [accept, (transfer s t who h).2.1, nz]

theorem renounce (s : Book) (who : Nat) :
    (write s who 0).role who = 0 ∧ ∀ k, k ≠ who → (write s who 0).role k = s.role k := by
  simp [write]
  intro k hk
  simp [hk]

def grantOfficer (old : Nat) := if old < 200 then 200 else old
def revokeOfficer (old : Nat) := if old = 200 then 0 else old

theorem grant (r : Nat) : grantOfficer r = max 200 r := by
  unfold grantOfficer
  split <;> omega

theorem higherRoleSurvives (r : Nat) (h : 200 < r) :
    revokeOfficer (grantOfficer r) = r := by
  rw [grant, Nat.max_eq_right (by omega)]
  simp [revokeOfficer, show r ≠ 200 by omega]

end Cyber.Access
