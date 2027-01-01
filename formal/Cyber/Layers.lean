import Cyber.LayerChecks

/-! ShareCertDataLayerLib, ShareExtensionLogic and SAFOExtension.
    'contributors' and the three validity predicates come from the typed
    AST. Use decoded fields and enum indices. This does not verify ABI
    decoding, storage reads, rendering or any caller's use of a validator. -/
namespace Cyber.Layers

variable {α : Type}

def scalar (c s t : Option α) :=
  match t with
  | some x => some x
  | none => match s with
    | some x => some x
    | none => c

theorem priority (c s t : Option α) (empty : α) :
    (scalar c s t).getD empty = t.getD (s.getD (c.getD empty)) := by
  cases t <;> cases s <;> rfl

-- A missing outer array contributes nothing. An outer array with
-- an empty first element is an explicit list of length zero.
structure Layer (α : Type) where
  items : Option (List α)
  overwrite : Bool

def selectList (x : Layer α) (take : Bool) := if take then x.items.getD [] else []

def merge (c s t : Layer α) :=
  let (x, y, z) := contributors c.items.isSome s.items.isSome s.overwrite t.items.isSome t.overwrite
  selectList c x ++ selectList s y ++ selectList t z

def applyLayer (base : List α) (x : Layer α) :=
  match x.items with
  | none => base
  | some rows => if x.overwrite then rows else base ++ rows

theorem overlays (c s t : Layer α) :
    merge c s t = applyLayer (applyLayer (applyLayer [] c) s) t := by
  rcases c with ⟨a, b⟩
  rcases s with ⟨d, e⟩
  rcases t with ⟨f, g⟩
  cases a <;> cases d <;> cases f <;> cases e <;> cases g <;>
    simp [merge, selectList, applyLayer, contributors]

theorem clear (c s : Layer α) :
    merge c s ⟨some [], true⟩ = [] ∧ merge c s ⟨none, true⟩ = merge c s ⟨none, false⟩ := by
  simp [overlays, applyLayer]

theorem certificate (s : CertificateData) :
    validCertificateData s ↔
      if s.isPartlyPaid then s.amountPaid < s.totalConsideration
      else s.amountPaid = 0 ∧ s.totalConsideration = 0 := by
  cases h : s.isPartlyPaid <;> simp [validCertificateData, h] <;> omega

def percentage (s : CertificateData) :=
  if !s.isPartlyPaid || s.totalConsideration == 0 then 10000
  else s.amountPaid * 10000 / s.totalConsideration

theorem partly (s : CertificateData) (valid : validCertificateData s) :
    percentage s < 10000 ↔ s.isPartlyPaid := by
  rw [certificate] at valid
  cases h : s.isPartlyPaid
  · simp [percentage, h]
  simp [h] at valid
  have pos : 0 < s.totalConsideration := by omega
  simp [percentage, h, Nat.ne_of_gt pos]
  apply (Nat.div_lt_iff_lt_mul pos).mpr
  omega

-- Numeric tags correspond to DividendType.None and Cumulative,
-- LiquidationPreferenceType.CappedParticipating and RedemptionType.None.
def seriesRules (s : SeriesTerms) : Prop :=
  0 < s.authorizedShares ∧ 0 < s.parValue ∧
  (if s.isConvertible then 0 < s.conversionPrice ∧ 0 < s.targetConversionSeriesIdBytes
   else s.conversionPrice = 0 ∧ s.targetConversionSeriesIdBytes = 0 ∧ ¬s.hasMandatoryConversion) ∧
  (s.dividendType = 0 → s.dividendRate = 0) ∧
  (s.dividendType = 2 → 0 < s.dividendAccrualStartDate) ∧
  (0 < s.participationCap ↔ s.liquidationPreferenceType = 2) ∧
  (¬s.isRedeemable → s.redemptionPrice = 0 ∧ s.redemptionType = 0)

theorem series (s : SeriesTerms) : validSeriesTerms s ↔ seriesRules s := by
  simp [seriesRules, validSeriesTerms, Bool.and_eq_true]
  grind

-- UnlockStartTimeType.setTime is tag 2. Even when the outside date is
-- enabled the numeric date may be zero. The validator accepts this.
def safoRules (s : SAFOData) : Prop :=
  s.schemaVersion = 1 ∧ s.minProjectReserve ≤ 1000000 ∧
  (¬s.outsideDateEnabled → s.outsideDate = 0) ∧
  if s.hasUnlockParameters then
    s.unlockingCliffPercentage ≤ 1000000 ∧ (s.unlockStartTime ≠ 0 → s.unlockStartTimeType = 2)
  else s.unlockStartTimeType + s.unlockStartTime + s.unlockingPeriod + s.unlockingCliffPeriod +
       s.unlockingCliffPercentage + s.unlockingIntervalType = 0

theorem safo (s : SAFOData) : validSAFOData s ↔ safoRules s := by
  simp [safoRules, validSAFOData]
  grind

-- One field that scales with the split and another that scales inversely.
-- These formulas describe successful operations in the pure payload helper.
def splitPair (authorized price n d : Nat) :=
  (authorized * n / d, price * d / n)

theorem splitBound (authorized price n d : Nat) (hp : 0 < n) (hq : 0 < d) :
    let v := splitPair authorized price n d
    v.1 * v.2 ≤ authorized * price := by
  dsimp only [splitPair]
  have h := Nat.mul_le_mul (Nat.div_mul_le_self (authorized * n) d)
    (Nat.div_mul_le_self (price * d) n)
  apply Nat.le_of_mul_le_mul_right _ (Nat.mul_pos hq hp)
  rw [Nat.mul_mul_mul_comm, Nat.mul_mul_mul_comm authorized, Nat.mul_comm n d] at h
  exact h

theorem splitLoss :
    splitPair 3 5 2 1 = (6, 2) ∧ 6 * 2 < 3 * 5 ∧ splitPair 3 1 2 1 = (6, 0) := by decide

-- Independent checks on a populated layer. No approval, vote, issued
-- unit count or printer write follows from calling the payload helper.
theorem invalidAfterSplit :
    let prior : SeriesTerms := ⟨3, 1, false, 0, 0, false, 0, 0, 0, 0, 0, false, 0, 0⟩
    let v := splitPair prior.authorizedShares prior.parValue 2 1
    validSeriesTerms prior ∧
      ¬validSeriesTerms {prior with authorizedShares := v.1, parValue := v.2} := by decide

end Cyber.Layers
