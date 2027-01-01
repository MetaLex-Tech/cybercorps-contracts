import Std

/-! One printer and its CyberScrip. Conversion operations are isolated from
    independent issuance, administrative edits and migration. Assume the two
    token implementations make the requested unit changes exactly once.
    Native checked arithmetic only models calls that complete successfully. -/
namespace Cyber.Scrip

structure Book where
  active : Nat
  assets : Nat
  supply : Nat
  removed : Nat
  num : Nat
  den : Nat

def minted (b : Book) (u : Nat) := u * b.num / b.den
def redeemed (b : Book) (x : Nat) := x * b.den / b.num

def deposit (b : Book) (u : Nat) : Book :=
  {b with active := b.active - u, assets := b.assets + u, supply := b.supply + minted b u}

def burn (b : Book) (x : Nat) (forced : Bool) : Book :=
  {b with
    active := if forced then b.active else b.active + redeemed b x
    assets := b.assets - redeemed b x
    supply := b.supply - x
    removed := if forced then b.removed + redeemed b x else b.removed}

inductive Reach (initial : Nat) : Book → Prop
  | start (n d : Nat) (hn : 0 < n) (hd : 0 < d) : Reach initial ⟨initial, 0, 0, 0, n, d⟩
  | mint {b} (prev : Reach initial b) (u : Nat) (within : u ≤ b.active) : Reach initial (deposit b u)
  | redeem {b} (prev : Reach initial b) (x : Nat) (held : x ≤ b.supply) (forced : Bool) :
      Reach initial (burn b x forced)
  | ratio {b} (prev : Reach initial b) (zero : b.supply = 0) (n d : Nat)
      (hn : 0 < n) (hd : 0 < d) : Reach initial {b with num := n, den := d}

def Sound (initial : Nat) (b : Book) :=
  0 < b.num ∧ 0 < b.den ∧ b.active + b.assets + b.removed = initial ∧
  b.supply * b.den ≤ b.assets * b.num

theorem affordable {initial b} (h : Sound initial b) (x : Nat) (held : x ≤ b.supply) :
    redeemed b x ≤ b.assets := by
  apply Nat.le_of_mul_le_mul_right _ h.1
  exact Nat.le_trans (Nat.div_mul_le_self _ _)
    (Nat.le_trans (Nat.mul_le_mul_right b.den held) h.2.2.2)

-- The inductive property accounts for unit loss on forced burns separately.
-- Aggregate solvency follows from the opposite directions of the two floors.
theorem conservation {initial b} (reachable : Reach initial b) : Sound initial b := by
  induction reachable with
  | start _ _ hn hd => simp [Sound, hn, hd]
  | @mint b _ u within ih =>
    unfold Sound at ih
    refine ⟨ih.1, ih.2.1, ?_, ?_⟩
    · simp only [deposit]
      omega
    · simp only [deposit, Nat.add_mul]
      exact Nat.add_le_add ih.2.2.2 (Nat.div_mul_le_self _ _)
  | @redeem b _ x held forced ih =>
    have bound := affordable ih x held
    have used : redeemed b x * b.num ≤ x * b.den := Nat.div_mul_le_self _ _
    unfold Sound at ih
    refine ⟨ih.1, ih.2.1, ?_, ?_⟩
    · cases forced <;> simp only [burn, Bool.false_eq_true, if_false, if_true] <;> omega
    · simp only [burn, Nat.sub_mul]
      omega
  | ratio _ zero _ _ hn hd ih =>
    exact ⟨hn, hd, ih.2.2.1, by simp [zero]⟩

theorem redeemable {initial b} (h : Reach initial b) (x : Nat) (held : x ≤ b.supply) :
    redeemed b x ≤ b.assets := affordable (conservation h) _ held

theorem roundTrip (b : Book) (u : Nat) : redeemed b (minted b u) ≤ u := by
  apply Nat.div_le_of_le_mul
  rw [Nat.mul_comm b.num]
  exact Nat.div_mul_le_self _ _

theorem zeroOutput :
    let b : Book := ⟨1, 0, 0, 0, 1, 2⟩
    Reach 1 (deposit b 1) ∧ (deposit b 1).assets = 1 ∧ (deposit b 1).supply = 0 :=
  ⟨.mint (.start 1 2 (by decide) (by decide)) 1 (by decide), rfl, rfl⟩

def remainder : List Nat → Nat → Nat
  | [], n => n
  | a :: rest, n => remainder rest (n - min a n)

theorem ownFirst (eligible : List Nat) (n : Nat) :
    remainder eligible n = n - eligible.sum := by
  induction eligible generalizing n with
  | nil => simp [remainder]
  | cons a rest ih => rw [remainder, ih, List.sum_cons]; omega

-- The two balances are for distinct endpoints. An absent endpoint stands
-- for address(0). Unrelated addresses contribute the same count before/after.
def counted (existsAddr : Bool) (x : Nat) := if existsAddr ∧ x > 0 then 1 else 0

def updateCount (count : Nat) (fromAddr toAddr same : Bool) (a b n : Nat) : Nat :=
  if n > 0 ∧ same = false then
    let afterDebit := if fromAddr ∧ a = n then count - 1 else count
    if toAddr ∧ b = 0 then afterDebit + 1 else afterDebit
  else count

theorem holderCount (fromAddr toAddr : Bool) (a b n rest : Nat)
    (funds : fromAddr → n ≤ a) :
    updateCount (rest + counted fromAddr a + counted toAddr b) fromAddr toAddr false a b n =
      rest + counted fromAddr (a - n) + counted toAddr (b + n) := by
  cases fromAddr <;> cases toAddr <;> simp [updateCount, counted] at * <;>
    (repeat' first | omega | split)

theorem unchanged (count a b n : Nat) (fromAddr toAddr same : Bool) (h : same ∨ n = 0) :
    updateCount count fromAddr toAddr same a b n = count := by
  rcases h with h | h <;> simp [updateCount, h]

-- The force-transfer branch calls the base ERC-20 update and then updates
-- the holder count, without checking the ordinary cap.
theorem forceAboveCap :
    updateCount 1 true true false 2 0 1 > 1 := by decide


structure Features where
  transfer : Bool
  burn : Bool
  freeze : Bool

inductive Feature where
  | transfer | burn | freeze

def disable (s : Features) : Feature → Features
  | .transfer => {s with transfer := false}
  | .burn => {s with burn := false}
  | .freeze => {s with freeze := false}

def Subset (t s : Features) :=
  (t.transfer → s.transfer) ∧ (t.burn → s.burn) ∧ (t.freeze → s.freeze)

theorem irreversible (s : Features) (ops : List Feature) :
    Subset (ops.foldl disable s) s := by
  induction ops generalizing s with
  | nil => simp [Subset]
  | cons op tail ih =>
    have h := ih (disable s op)
    cases op <;> simp [Subset, disable] at h ⊢ <;> grind

-- The freeze and hook decisions are captured at the point of the check.
-- The ordinary preview can return true even when the debit cannot succeed.
def capFits (maximum projected : Nat) := maximum == 0 || decide (projected ≤ maximum)

def slots (maximum count : Nat) := if maximum = 0 then 2^256 - 1 else maximum - count

def allowed (maximum count : Nat) (fromAddr toAddr same : Bool) (a b n : Nat)
    (freezeChecks hooks : Bool) :=
  (!toAddr || (freezeChecks && hooks)) &&
    (n == 0 || same || capFits maximum (updateCount count fromAddr toAddr same a b n))

def preview (maximum count : Nat) (fromAddr toAddr same : Bool) (a b n : Nat)
    (freezeChecks hooks : Bool) :=
  n == 0 || same || !fromAddr || !toAddr ||
    allowed maximum count fromAddr toAddr same a b n freezeChecks hooks

theorem ordinaryCap (m count : Nat) (src dst : Bool) (a b n : Nat) (freeze hooks : Bool)
    (ok : allowed m count src dst false a b n freeze hooks)
    (limited : 0 < m) (positive : 0 < n) :
    updateCount count src dst false a b n ≤ m := by
  simp [allowed, capFits, Nat.ne_of_gt limited, Nat.ne_of_gt positive] at ok
  exact ok.2

theorem slotsLeft (m c : Nat) (finite : 0 < m) : slots m c = 0 ↔ m ≤ c := by
  simp [slots, Nat.ne_of_gt finite]
  omega

theorem fullBalance (count cap a : Nat) (positive : 0 < a)
    (under : count ≤ cap) (present : 0 < count) :
    allowed cap count true true false a 0 a true true = true := by
  simp [allowed, capFits, updateCount, positive]
  omega

theorem previewMismatch :
    preview 1 1 true true true 2 2 1 false true = true ∧
    allowed 1 1 true true true 2 2 1 false true = false := by decide

end Cyber.Scrip
