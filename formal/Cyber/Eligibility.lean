import Std

/-! ZKPassportEligibilityCondition, only the bookkeeping after verification.
    Credentials, identifiers, helper responses and time stamps are inputs.
    Overrides are separate from the proof and binding maps. Time may advance,
    maximum validity may change, and expired map entries need not be erased. -/
namespace Cyber.Eligibility

structure Book where
  proof : Nat → Nat
  lock : Nat → Nat
  wallet : Nat → Nat
  ident : Nat → Nat

def empty : Book := ⟨fun _ => 0, fun _ => 0, fun _ => 0, fun _ => 0⟩
def live (now expiry : Nat) := expiry ≠ 0 ∧ now ≤ expiry

def Allowed (b : Book) (now w i : Nat) :=
  (live now (b.lock i) → b.wallet i = w) ∧
  (b.ident w ≠ 0 → b.ident w ≠ i →
    ¬live now (b.proof w) ∧ ¬(live now (b.lock (b.ident w)) ∧ b.wallet (b.ident w) = w))

def put (f : Nat → Nat) (k v x : Nat) := if x = k then v else f x

def submit (b : Book) (now w i duration expiry : Nat) : Book :=
  let p := max expiry (b.proof w)
  let l := max p (max (now + duration) (b.lock i))
  ⟨put b.proof w p, put b.lock i l, put b.wallet i w, put b.ident w i⟩

inductive Reach : Nat → Book → Prop
  | init (now : Nat) : Reach now empty
  | tick {now b} (prev : Reach now b) (t : Nat) (later : now ≤ t) : Reach t b
  | accept {now b} (prev : Reach now b) (w i duration expiry : Nat)
      (sender : w ≠ 0) (id : i ≠ 0) (pos : 0 < duration)
      (valid : now ≤ expiry ∧ expiry ≤ now + duration) (auth : Allowed b now w i) :
      Reach now (submit b now w i duration expiry)

def Sound (now : Nat) (b : Book) :=
  (∀ w, live now (b.proof w) →
    b.ident w ≠ 0 ∧ b.wallet (b.ident w) = w ∧ b.proof w ≤ b.lock (b.ident w)) ∧
  (∀ i, live now (b.lock i) → i ≠ 0 ∧ b.wallet i ≠ 0 ∧ b.ident (b.wallet i) = i)

theorem extendsLock (b : Book) (now w i duration expiry : Nat) :
    let next := submit b now w i duration expiry
    b.proof w ≤ next.proof w ∧ b.lock i ≤ next.lock i ∧
    now + duration ≤ next.lock i ∧ next.proof w ≤ next.lock i := by
  simp [submit, put]
  omega

theorem sound {now b} (trace : Reach now b) : Sound now b := by
  induction trace with
  | init => simp [Sound, empty, live]
  | tick _ _ later ih =>
    exact ⟨fun w h => ih.1 w ⟨h.1, Nat.le_trans later h.2⟩,
           fun i h => ih.2 i ⟨h.1, Nat.le_trans later h.2⟩⟩
  | @accept now b _ w i duration expiry sender id _ _ auth ih =>
    constructor
    · intro x h
      by_cases same : x = w
      · subst x
        simp [submit, put, id]
        omega
      simp [submit, put, same] at h
      obtain ⟨nonzero, wallet, bound⟩ := ih.1 x h
      have other : b.ident x ≠ i := by
        intro clash
        have locked : live now (b.lock (b.ident x)) := by unfold live at *; omega
        have := auth.1 (clash ▸ locked)
        rw [← clash, wallet] at this
        exact same this
      simp [submit, put, same, nonzero, other, wallet, bound]
    · intro j h
      by_cases same : j = i
      · subst j
        simp [submit, put, sender, id]
      simp [submit, put, same] at h
      obtain ⟨jpos, nonzero, owner⟩ := ih.2 j h
      have other : b.wallet j ≠ w := by
        intro clash
        rw [clash] at owner
        have prior := auth.2 (by rwa [owner]) (by rwa [owner])
        rw [owner] at prior
        exact prior.2 ⟨h, clash⟩
      simp [submit, put, same, jpos, nonzero, other, owner]

theorem unique {now b} (trace : Reach now b) {x y : Nat}
    (hx : live now (b.proof x)) (hy : live now (b.proof y))
    (same : b.ident x = b.ident y) : x = y := by
  have h := (sound trace).1
  exact (h x hx).2.1.symm.trans (same ▸ (h y hy).2.1)

end Cyber.Eligibility
