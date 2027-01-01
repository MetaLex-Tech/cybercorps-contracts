import Std

/-! SecondaryTradeStorage, one offer at successful call boundaries. A fill
    leaves the open list exactly once on settlement or void. The projection
    tracks the reservations and funds attributable to this offer only. It
    permits arbitrary subsets of outstanding fills to conclude in any order. -/
namespace Cyber.Trade

structure Terms where
  units : Nat
  price : Nat
  sell : Bool

def target (t : Terms) (units : Nat) := t.price * units / t.units
def charge (t : Terms) (accepted paid size : Nat) := target t (accepted + size) - paid

theorem chargeBound (t : Terms) (u p k : Nat)
    (within : u + k ≤ t.units) (prior : p ≤ t.price) :
    p + charge t u p k ≤ t.price := by
  have cap : target t (u + k) ≤ t.price :=
    Nat.div_le_of_le_mul (by rw [Nat.mul_comm t.units]; exact Nat.mul_le_mul_left t.price within)
  unfold charge
  omega

theorem cumulative (t : Terms) (u k : Nat) :
    target t u + charge t u (target t u) k = target t (u + k) := by
  have h : target t u ≤ target t (u + k) :=
    Nat.div_le_div_right (Nat.mul_le_mul_left _ (Nat.le_add_right _ _))
  unfold charge
  omega

-- This holds even if an earlier void broke equality with the intermediate floor.
theorem fullPrice (t : Terms) (u p k : Nat) (full : u + k = t.units)
    (positive : 0 < t.units) (prior : p ≤ t.price) :
    p + charge t u p k = t.price := by
  unfold charge target
  rw [full, Nat.mul_div_cancel _ positive]
  omega

structure Fill where
  size : Nat
  amount : Nat
  deriving DecidableEq

structure Book where
  accepted : Nat := 0
  paid : Nat := 0
  closed : Nat := 0
  distributed : Nat := 0
  pending : List Fill := []
  cancelled : Bool := false
  reserved : Nat := 0
  cash : Nat := 0

def post (t : Terms) : Book :=
  {reserved := if t.sell then t.units else 0, cash := if t.sell then 0 else t.price}

def accept (t : Terms) (b : Book) (k : Nat) : Book :=
  let cost := charge t b.accepted b.paid k
  {b with
    accepted := b.accepted + k
    paid := b.paid + cost
    pending := ⟨k, cost⟩ :: b.pending
    reserved := if t.sell then b.reserved else b.reserved + k
    cash := if t.sell then b.cash + cost else b.cash}

def cancel (t : Terms) (b : Book) : Book :=
  {b with
    cancelled := true
    reserved := if t.sell then b.reserved - (t.units - b.accepted) else b.reserved
    cash := if t.sell then b.cash else b.cash - (t.price - b.paid)}

def settle (b : Book) (f : Fill) (rest : List Fill) : Book :=
  {b with
    pending := rest
    closed := b.closed + f.size
    distributed := b.distributed + f.amount
    reserved := b.reserved - f.size
    cash := b.cash - f.amount}

def voidFill (t : Terms) (b : Book) (f : Fill) (rest : List Fill) : Book :=
  {b with
    pending := rest
    accepted := b.accepted - f.size
    paid := b.paid - f.amount
    reserved := if !t.sell || b.cancelled then b.reserved - f.size else b.reserved
    cash := if t.sell || b.cancelled then b.cash - f.amount else b.cash}

-- Ignore authorization, minimums and deadlines. All accepted fills fit and
-- positive-price fills have nonzero incremental payment. Extra transitions
-- (e.g. a zero-effect cancel after settlement) cannot strengthen safety.
inductive Reach (t : Terms) : Book → Prop
  | init : Reach t (post t)
  | take {b} (prev : Reach t b) (k : Nat) (active : b.cancelled = false)
      (positive : 0 < k) (fits : b.accepted + k ≤ t.units)
      (priced : 0 < t.price → 0 < charge t b.accepted b.paid k) :
      Reach t (accept t b k)
  | stop {b} (prev : Reach t b) (active : b.cancelled = false) : Reach t (cancel t b)
  | close {b} (prev : Reach t b) (left right : List Fill) (f : Fill)
      (atFill : b.pending = left ++ f :: right) : Reach t (settle b f (left ++ right))
  | undo {b} (prev : Reach t b) (left right : List Fill) (f : Fill)
      (atFill : b.pending = left ++ f :: right) : Reach t (voidFill t b f (left ++ right))

def Sound (t : Terms) (b : Book) :=
  b.accepted ≤ t.units ∧ b.paid ≤ t.price ∧
  b.accepted = b.closed + (b.pending.map Fill.size).sum ∧
  b.paid = b.distributed + (b.pending.map Fill.amount).sum ∧
  b.reserved = (b.pending.map Fill.size).sum +
    (if t.sell && !b.cancelled then t.units - b.accepted else 0) ∧
  b.cash = (b.pending.map Fill.amount).sum +
    (if !t.sell && !b.cancelled then t.price - b.paid else 0)

theorem conservation {t b} (r : Reach t b) : Sound t b := by
  induction r with
  | init => cases h : t.sell <;> simp [Sound, post, h]
  | @take b _ k active _ fits _ ih =>
    have cap := chargeBound t b.accepted b.paid k fits ih.2.1
    cases h : t.sell <;> simp [Sound, accept, h, active] at ih ⊢ <;> omega
  | @stop b _ active ih =>
    cases h : t.sell <;> simp [Sound, cancel, h, active] at ih ⊢ <;> omega
  | @close b _ left right f atFill ih =>
    cases h : t.sell <;> cases c : b.cancelled <;>
      simp [Sound, settle, atFill, h, c] at ih ⊢ <;> omega
  | @undo b _ left right f atFill ih =>
    cases h : t.sell <;> cases c : b.cancelled <;>
      simp [Sound, voidFill, atFill, h, c] at ih ⊢ <;> omega

theorem cleared {t b} (r : Reach t b) (hc : b.cancelled = true) (empty : b.pending = []) :
    b.cash = 0 ∧ b.reserved = 0 := by
  have h := conservation r
  simp [Sound, hc, empty] at h
  exact ⟨h.2.2.2.2.2, h.2.2.2.2.1⟩

theorem fullAndPositive {t b} (r : Reach t b) (h : 0 < t.units) :
    (b.accepted = t.units → b.paid = t.price) ∧ (∀ f ∈ b.pending, 0 < f.size) := by
  induction r with
  | init => simp [post, Nat.ne_of_lt h]
  | @take b prev k _ positive _ _ ih =>
    constructor
    · intro filled
      exact fullPrice t b.accepted b.paid k filled h (conservation prev).2.1
    · intro f hf
      rcases List.mem_cons.mp hf with rfl | old
      · exact positive
      · exact ih.2 f old
  | stop _ _ ih => exact ih
  | close _ left right f atFill ih =>
    refine ⟨ih.1, ?_⟩
    intro x hx
    apply ih.2
    simp only [settle, List.mem_append] at hx
    simp only [atFill, List.mem_append, List.mem_cons]
    exact hx.imp_right Or.inr
  | @undo b prev left right f atFill ih =>
    constructor
    · have pos := ih.2 f (by simp [atFill])
      have fit := (conservation prev).1
      simp only [voidFill]
      omega
    · intro x hx
      apply ih.2
      simp only [voidFill, List.mem_append] at hx
      simp only [atFill, List.mem_append, List.mem_cons]
      exact hx.imp_right Or.inr

-- The zero-cost fill guard matters. It restores the exact cumulative
-- price even when a previous void left a non-proportional subtotal.
theorem afterAcceptance {t b} (prev : Reach t b) (k : Nat)
    (priced : 0 < t.price → 0 < charge t b.accepted b.paid k) :
    (accept t b k).paid = target t (accept t b k).accepted := by
  have bound := (conservation prev).2.1
  by_cases pos : 0 < t.price
  · have lt := priced pos
    simp only [accept, charge] at *
    omega
  have zero : t.price = 0 := by omega
  simp [accept, charge, target, zero, show b.paid = 0 by omega]

-- For positive prices and sizes, every live pending fill carries a
-- positive payment. Removing even one such fill from a fully taken offer
-- leaves a strictly positive amount still to pay.
private theorem paymentGap {t b} (r : Reach t b) (price : 0 < t.price) :
    (b.accepted < t.units → b.paid < t.price) ∧ (∀ f ∈ b.pending, 0 < f.amount) := by
  induction r with
  | init => simp [post,price]
  | @take b prev k _ _ _ priced ih =>
    constructor
    · intro partialFill
      rw [afterAcceptance prev k priced]
      apply (Nat.div_lt_iff_lt_mul (Nat.zero_lt_of_lt partialFill)).mpr
      exact Nat.mul_lt_mul_of_pos_left partialFill price
    · intro f hf
      rcases List.mem_cons.mp hf with rfl | old
      · exact priced price
      · exact ih.2 f old
  | stop _ _ ih => exact ih
  | close _ left right f atFill ih =>
    refine ⟨ih.1, ?_⟩
    intro x hx
    apply ih.2
    simp only [settle, List.mem_append] at hx
    simp only [atFill, List.mem_append, List.mem_cons]
    exact hx.imp_right Or.inr
  | @undo b prev left right f atFill ih =>
    constructor
    · intro _
      have pos := ih.2 f (by simp [atFill])
      have bound := (conservation prev).2.1
      simp only [voidFill]
      omega
    · intro x hx
      apply ih.2
      simp only [voidFill, List.mem_append] at hx
      simp only [atFill, List.mem_append, List.mem_cons]
      exact hx.imp_right Or.inr

theorem priceIffFull {t b} (r : Reach t b) (units : 0 < t.units) (price : 0 < t.price) :
    b.paid = t.price ↔ b.accepted = t.units := by
  refine ⟨?_, (fullAndPositive r units).1⟩
  intro paid
  have := (paymentGap r price).1
  have := (conservation r).1
  omega

theorem remainingPrice {t b} (r : Reach t b) (price : 0 < t.price) (gap : b.accepted < t.units) :
    charge t b.accepted b.paid (t.units - b.accepted) = t.price - b.paid ∧
    0 < t.price - b.paid := by
  have := (paymentGap r price).1 gap
  unfold charge target
  rw [Nat.add_sub_of_le (Nat.le_of_lt gap), Nat.mul_div_cancel _ (Nat.zero_lt_of_lt gap)]
  omega

-- A void can leave the surviving lot one unit above its standalone floor.
-- Three units cost five. The first two unit fills cost one and two.
theorem roundingAfterVoid :
    let t : Terms := ⟨3, 5, true⟩
    ∃ b, Reach t b ∧ b.accepted = 1 ∧ b.paid = 2 ∧ target t b.accepted = 1 := by
  intro t
  have first : Reach t (accept t (post t) 1) :=
    .take .init 1 rfl (by decide) (by decide) (by intro; decide)
  have second : Reach t (accept t (accept t (post t) 1) 1) :=
    .take first 1 rfl (by decide) (by decide) (by intro; decide)
  exact ⟨_, Reach.undo second [⟨1, 2⟩] [] ⟨1, 1⟩ (by decide), by decide, by decide, by decide⟩

def fee (amount bps : Nat) := amount * bps / 10000

theorem feeBound (amount bps : Nat) (cap : bps ≤ 10000) : fee amount bps ≤ amount := by
  have := Nat.mul_le_mul_left amount cap
  unfold fee
  omega

theorem distribution (amount rate share : Nat) (hr : rate ≤ 10000) (hs : share ≤ 10000) :
    let f := fee amount rate
    let i := fee f share
    (amount - f) + i + (f - i) = amount := by
  have := feeBound amount rate hr
  have := feeBound (fee amount rate) share hs
  dsimp
  omega

end Cyber.Trade
