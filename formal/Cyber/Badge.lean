import Std

/-! LeXcheX Badge. Model one holder's active token array. We take issuer,
    scope and optional hook acceptance as inputs. Keys are finite natural
    number bit masks. The proof works for any width, including 256 bits. -/
namespace Cyber.Badge

structure Credential where
  id : Nat
  issued : Nat
  expiry : Nat
  voided : Bool
  keys : Nat
  admitted : Bool
  deriving DecidableEq

def valid (now : Nat) (c : Credential) :=
  c.issued != 0 && !c.voided && decide (now ≤ c.expiry)

def eligible (now : Nat) (c : Credential) := valid now c && c.admitted

def covers (key bits : Nat) : Bool := bits &&& key == key

def query (now key seen : Nat) : List Credential → Bool
  | [] => false
  | c :: cs =>
    if !eligible now c then query now key seen cs
    else if key == 0 || covers key (seen ||| c.keys) then true
    else query now key (seen ||| c.keys) cs

def union (now : Nat) : List Credential → Nat
  | [] => 0
  | c :: cs => if eligible now c then c.keys ||| union now cs else union now cs

theorem allBits (k bits : Nat) :
    covers k bits ↔ ∀ i, k.testBit i → bits.testBit i := by
  simp only [covers, beq_iff_eq]
  constructor
  · intro h i hi
    have test := congrArg (fun n : Nat => n.testBit i) h
    simpa [hi] using test
  · intro h
    apply Nat.eq_of_testBit_eq
    intro i
    cases hk : k.testBit i
    · simp [hk]
    · simp [hk, h i hk]

theorem eachBit (now i : Nat) (cs : List Credential) :
    (union now cs).testBit i ↔ ∃ c ∈ cs, eligible now c ∧ c.keys.testBit i := by
  induction cs with
  | nil => simp [union]
  | cons c cs ih =>
    cases h : eligible now c <;> simp [union, h, ih]

private theorem superset (k a b : Nat) (h : covers k a) : covers k (a ||| b) := by
  apply (allBits _ _).mpr
  intro i hi
  simp [(allBits k a).mp h i hi]

private theorem scan (now key seen : Nat) (cs : List Credential)
    (pos : key ≠ 0) (missing : covers key seen = false) :
    query now key seen cs = covers key (seen ||| union now cs) := by
  induction cs generalizing seen with
  | nil => simp [query, union, missing]
  | cons c cs ih =>
    cases h : eligible now c
    · simpa [query, union, h] using ih seen missing
    · cases k : covers key (seen ||| c.keys)
      · simpa [query, union, pos, h, k, ← Nat.or_assoc] using ih _ k
      · simp [query, union, h, k, ← Nat.or_assoc, superset _ _ (union now cs) k]

theorem combined (now key : Nat) (cs : List Credential) (pos : key ≠ 0) :
    query now key 0 cs ↔
      ∀ i, key.testBit i → ∃ c ∈ cs, eligible now c ∧ c.keys.testBit i := by
  rw [scan _ _ _ _ pos (by simp [covers, Ne.symm pos]), Nat.zero_or, allBits]
  simp only [eachBit]

theorem anyEligible (now seen : Nat) (cs : List Credential) :
    query now 0 seen cs ↔ ∃ c ∈ cs, eligible now c := by
  induction cs with
  | nil => simp [query]
  | cons c cs ih => cases h : eligible now c <;> simp [query, h, ih]

-- Removing an expired entry does not change this predicate at any later
-- time. Permutation invariance handles the swap in swap-and-pop removal.
theorem orderIndependent {xs ys : List Credential} (p : xs.Perm ys) (now k : Nat) :
    query now k 0 xs = query now k 0 ys := by
  apply Bool.eq_iff_iff.mpr
  by_cases z : k = 0
  · simp only [z, anyEligible, p.mem_iff]
  · simp only [combined now k _ z, p.mem_iff]

theorem removeExpired (l u : List Credential) (e : Credential) (now later k : Nat)
    (expired : e.expiry < now) (monotone : now ≤ later) :
    query later k 0 (l ++ e :: u) = query later k 0 (l ++ u) := by
  rw [orderIndependent List.perm_middle]
  have h : eligible later e = false := by
    simp [eligible, valid, show ¬ later ≤ e.expiry by omega]
  simp [query, h]

-- The last element fills the removed element's gap. This proves the array
-- content property only. Index-map writes still need a separate refinement.
theorem swapPop {α : Type} (l u : List α) (removed last : α)
    (unique : (l ++ removed :: (u ++ [last])).Nodup) :
    (l ++ last :: u).Nodup ∧ removed ∉ (l ++ last :: u) ∧
    (l ++ removed :: (u ++ [last])).Perm (removed :: (l ++ last :: u)) := by
  have p : (l ++ removed :: (u ++ [last])).Perm (removed :: (l ++ last :: u)) :=
    List.perm_middle.trans (.cons _ ((List.perm_append_singleton _ _).append_left l))
  have h := List.nodup_cons.mp (p.nodup_iff.mp unique)
  exact ⟨h.2, h.1, p⟩

theorem splitKeys :
    let x : Credential := ⟨1, 1, 10, false, 1, true⟩
    let y : Credential := ⟨2, 1, 10, false, 2, true⟩
    query 10 3 0 [x,y] ∧ ¬covers 3 x.keys ∧ ¬covers 3 y.keys := by decide

end Cyber.Badge
