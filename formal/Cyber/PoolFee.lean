import Std

/-! MetalexIssuerFeeHook for one pool and one currency. The input is the
    magnitude of the unspecified delta. Model complete callbacks, with the
    pool manager minting and burning the requested amounts. -/
namespace Cyber.PoolFee

def fee (a : Nat) := (a * 100 + 10000 - 1) / 10000
def issuer (a : Nat) := fee a - fee a / 2
def metalex (off : Bool) (a : Nat) := if off then 0 else fee a / 2
def charge (off : Bool) (a : Nat) := if off then issuer a else fee a

theorem splitFee (a : Nat) (off : Bool) :
    issuer a + metalex off a = charge off a ∧
    issuer a = (fee a + 1) / 2 ∧ charge off a ≤ a ∧ (0 < a → 0 < charge off a) := by
  cases off <;> simp [charge, issuer, metalex, fee] <;> omega

theorem noDiscount (a b : Nat) (off : Bool) :
    charge off (a+b) ≤ charge off a + charge off b := by
  cases off <;> simp [charge, issuer, fee] <;> omega

theorem partition (parts : List Nat) (off : Bool) :
    charge off parts.sum ≤ (parts.map (charge off)).sum := by
  induction parts with
  | nil => cases off <;> decide
  | cons a rest ih =>
    simp only [List.sum_cons, List.map_cons]
    exact Nat.le_trans (noDiscount a rest.sum off) (Nat.add_le_add_left ih _)

theorem fits (a : Nat) (off : Bool) (h : a ≤ 2 ^ 127) :
    a * 100 + 10000 < 2 ^ 256 ∧ charge off a < 2 ^ 127 := by
  cases off <;> simp [charge, issuer, fee] <;> omega

structure Book where
  off : Bool := false
  corp : Nat := 0
  mlx : Nat := 0
  claims : Nat := 0
  paid : Nat := 0
  charged : Nat := 0

def swap (b : Book) (a : Nat) : Book :=
  {b with
    corp := b.corp + issuer a
    mlx := b.mlx + metalex b.off a
    claims := b.claims + charge b.off a
    charged := b.charged + charge b.off a}

def payIssuer (b : Book) : Book :=
  {b with corp := 0, claims := b.claims - b.corp, paid := b.paid + b.corp}

def payMetalex (b : Book) : Book :=
  {b with mlx := 0, claims := b.claims - b.mlx, paid := b.paid + b.mlx}

inductive Reach : Book → Prop
  | start : Reach {}
  | collect {b} (r : Reach b) (a : Nat) : Reach (swap b a)
  | disable {b} (r : Reach b) (on : b.off = false) : Reach {b with off := true}
  | issuerPaid {b} (r : Reach b) (positive : 0 < b.corp) : Reach (payIssuer b)
  | metalexPaid {b} (r : Reach b) (positive : 0 < b.mlx) : Reach (payMetalex b)

theorem conservation {b} (r : Reach b) :
    b.claims = b.corp + b.mlx ∧ b.charged = b.claims + b.paid := by
  induction r with
  | start => exact ⟨rfl, rfl⟩
  | @collect b _ a ih =>
    have := (splitFee a b.off).1
    simp only [swap]
    omega
  | disable _ _ ih => exact ih
  | issuerPaid _ _ ih => simp only [payIssuer]; omega
  | metalexPaid _ _ ih => simp only [payMetalex]; omega

theorem disabled (b : Book) (a : Nat) (h : b.off) :
    (swap b a).mlx = b.mlx ∧ (swap b a).corp = b.corp + issuer a :=
  by simp [swap, metalex, h]

end Cyber.PoolFee
