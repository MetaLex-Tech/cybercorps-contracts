import Std

/-! Local storage for unordered authorizations and agreement-scoped evidence.
    The signature/verifier is an input, and we model only completed writes.
    For secondary actions the key is (principal, nonce), shared by all action
    kinds. For LeXcheX renewal it is the authorization digest. -/
namespace Cyber.Once

variable {Key : Type} [DecidableEq Key]

def consume (used : Key → Bool) (k : Key) (authorized : Bool) : Option (Key → Bool) :=
  if !authorized || used k then none
  else some (fun x => if x = k then true else used x)

inductive Reach : (Key → Bool) → List Key → Prop
  | start : Reach (fun _ => false) []
  | write {used keys next} (prev : Reach used keys) (k : Key) (ok : Bool)
      (success : consume used k ok = some next) : Reach next (k :: keys)

theorem once {used : Key → Bool} {keys} (h : Reach used keys) :
    keys.Nodup ∧ ∀ x, used x = true ↔ x ∈ keys := by
  induction h with
  | start => simp
  | @write used keys next _ k ok success ih =>
    simp [consume] at success
    obtain ⟨⟨_, fresh⟩, rfl⟩ := success
    have absent : k ∉ keys := fun h => Bool.noConfusion (fresh.symm.trans ((ih.2 k).mpr h))
    refine ⟨List.nodup_cons.mpr ⟨absent, ih.1⟩, ?_⟩
    intro x
    by_cases eq : x = k <;> simp [eq, ih.2]

theorem noReplay {used : Key → Bool} {keys} (h : Reach used keys) (k : Key) (prior : k ∈ keys)
    (ok : Bool) : consume used k ok = none := by
  simp [consume, ((once h).2 k).mpr prior]

-- A key here is (agreement, identifier). The same party can submit again,
-- but successful calls never change an existing nonzero recorded holder.
def bind (owner : Key → Nat) (k : Key) (party : Nat) : Option (Key → Nat) :=
  if owner k != 0 && owner k != party then none
  else some (fun other => if other = k then party else owner other)

theorem sticky {owner next : Key → Nat} {k : Key} {party : Nat}
    (step : bind owner k party = some next) :
    next k = party ∧ ∀ x, owner x ≠ 0 → next x = owner x := by
  unfold bind at step
  split at step
  · contradiction
  next allowed =>
    cases step
    refine ⟨by simp, ?_⟩
    intro x occupied
    by_cases eq : x = k
    · subst x
      simp [occupied] at allowed
      simp [allowed]
    · simp [eq]

end Cyber.Once
