import Mathlib.Algebra.BigOperators.Fin

namespace Pokemon.Deck

open scoped BigOperators

/-!
Deck safety for the already-resolved printing IDs of `src/deck.rkt`.
`Fin printings` models known printing IDs and `Fin names` models canonical name IDs.
Quantities are total maps, with quantity zero representing a missing row in Racket.
The eligibility flags are supplied by a fixed catalog, as in `src/catalog.rkt:173–179`.
-/

inductive Restriction where
  | aceSpec
  | radiant
  deriving DecidableEq, Repr

structure Catalog (printings names : Nat) where
  name : Fin printings → Fin names
  eligible : Fin printings → Bool
  basicPokemon : Fin printings → Bool
  basicEnergy : Fin printings → Bool
  tagged : Restriction → Fin printings → Bool

/-- The add guard uses the incoming printing's cap and restriction tags for
the entire name. Eligible same-name printings must agree on those fields. -/
structure Catalog.WellFormed (catalog : Catalog printings names) : Prop where
  sameEnergy : ∀ p q, catalog.eligible p = true → catalog.eligible q = true →
    catalog.name p = catalog.name q → catalog.basicEnergy p = catalog.basicEnergy q
  sameTag : ∀ r p q, catalog.eligible p = true → catalog.eligible q = true →
    catalog.name p = catalog.name q → catalog.tagged r p = catalog.tagged r q

inductive Status where
  | draft
  | final
  deriving DecidableEq, Repr

structure State (printings : Nat) where
  status : Status
  quantity : Fin printings → Nat

def deckLimit : Nat := 60

def emptyDraft : State printings := ⟨.draft, fun _ => 0⟩

private def sumByIndex : {n : Nat} → (Fin n → Nat) → Nat
  | 0, _ => 0
  | n + 1, value => value 0 + @sumByIndex n (fun i => value i.succ)

private theorem sum_zero (n : Nat) : sumByIndex (n := n) (fun _ => 0) = 0 := by
  induction n with
  | zero => rfl
  | succ n ih => simpa [sumByIndex] using ih

private theorem sum_add (left right : Fin n → Nat) :
    sumByIndex (fun i => left i + right i) = sumByIndex left + sumByIndex right := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [sumByIndex, ih]
    omega

private theorem sum_le {left right : Fin n → Nat} (h : ∀ i, left i ≤ right i) :
    sumByIndex left ≤ sumByIndex right := by
  induction n with
  | zero => exact Nat.le_refl 0
  | succ n ih =>
    change left 0 + sumByIndex (fun i => left i.succ) ≤
      right 0 + sumByIndex (fun i => right i.succ)
    exact Nat.add_le_add (h 0) (ih (fun i => h i.succ))

private theorem sum_single (p : Fin n) (k : Nat) :
    sumByIndex (fun q => if q = p then k else 0) = k := by
  induction n with
  | zero => exact Fin.elim0 p
  | succ n ih =>
    refine Fin.cases ?_ (fun i => ?_) p
    · simp [sumByIndex, Fin.succ_ne_zero, sum_zero]
    · have different : (0 : Fin (n + 1)) ≠ i.succ := Ne.symm (Fin.succ_ne_zero i)
      simp [sumByIndex, different, ih]

private def countWhere (quantity : Fin printings → Nat)
    (selected : Fin printings → Bool) : Nat :=
  sumByIndex (fun p => if selected p then quantity p else 0)

def size (deck : State printings) : Nat := countWhere deck.quantity (fun _ => true)

def basicCount (catalog : Catalog printings names) (deck : State printings) : Nat :=
  countWhere deck.quantity catalog.basicPokemon

private theorem sumByIndex_eq_sum (value : Fin n → Nat) :
    sumByIndex value = ∑ p, value p := by
  induction n with
  | zero => simp [sumByIndex]
  | succ n ih =>
    rw [Fin.sum_univ_succ]
    simp [sumByIndex, ih]

/-- Total size is the sum of the physical copy counts of all printing IDs. -/
theorem size_eq_sum (deck : State printings) : size deck = ∑ p, deck.quantity p := by
  simp [size, countWhere, sumByIndex_eq_sum]

/-- Basic count is the sum of physical copies of the Basic Pokémon printings. -/
theorem basicCount_eq_sum (catalog : Catalog printings names) (deck : State printings) :
    basicCount catalog deck =
      ∑ p ∈ Finset.univ.filter (fun p => catalog.basicPokemon p = true), deck.quantity p := by
  rw [Finset.sum_filter]
  simp [basicCount, countWhere, sumByIndex_eq_sum]

def nameCount (catalog : Catalog printings names) (deck : State printings)
    (name : Fin names) : Nat :=
  countWhere deck.quantity (fun p => decide (catalog.name p = name))

def restrictionCount (catalog : Catalog printings names) (deck : State printings)
    (restriction : Restriction) : Nat :=
  countWhere deck.quantity (catalog.tagged restriction)

/-- `src/catalog.rkt:203–207`. Basic Pokémon and Basic Energy are separate fields. -/
def copyLimit (catalog : Catalog printings names) (p : Fin printings) : Nat :=
  if catalog.basicEnergy p then deckLimit else 4

abbrev EligibleRows (catalog : Catalog printings names) (deck : State printings) : Prop :=
  ∀ p, 0 < deck.quantity p → catalog.eligible p = true

/-- State properties. The cap is checked for every eligible printing's canonical name. -/
structure InventorySafe (catalog : Catalog printings names) (deck : State printings) : Prop where
  sizeBound : size deck ≤ deckLimit
  eligibleRows : EligibleRows catalog deck
  nameBound : ∀ p, catalog.eligible p = true →
    nameCount catalog deck (catalog.name p) ≤ copyLimit catalog p
  restrictionBound : ∀ r, restrictionCount catalog deck r ≤ 1

def Finalized (catalog : Catalog printings names) (deck : State printings) : Prop :=
  deck.status = .final ∧ size deck = deckLimit ∧ 0 < basicCount catalog deck ∧
    InventorySafe catalog deck

private def plusCopies (quantity : Fin printings → Nat) (p : Fin printings) (amount : Nat)
    (q : Fin printings) : Nat :=
  quantity q + (if q = p then amount else 0)

private def minusCopies (quantity : Fin printings → Nat) (p : Fin printings) (amount : Nat)
    (q : Fin printings) : Nat :=
  if q = p then quantity q - amount else quantity q

private def edited (deck : State printings) (p : Fin printings) (amount : Nat) : State printings :=
  ⟨.draft, plusCopies deck.quantity p amount⟩

private def reduced (deck : State printings) (p : Fin printings) (amount : Nat) : State printings :=
  ⟨.draft, minusCopies deck.quantity p amount⟩

private def otherRestrictedCount (catalog : Catalog printings names) (deck : State printings)
    (r : Restriction) (p : Fin printings) : Nat :=
  countWhere deck.quantity (fun q => catalog.tagged r q && decide (catalog.name q ≠ catalog.name p))

private abbrev RestrictionGuard (catalog : Catalog printings names) (deck : State printings)
    (r : Restriction) (p : Fin printings) (amount : Nat) : Prop :=
  catalog.tagged r p = true →
    otherRestrictedCount catalog deck r p + nameCount catalog deck (catalog.name p) + amount ≤ 1

private abbrev AddGuard (catalog : Catalog printings names) (deck : State printings)
    (p : Fin printings) (amount : Nat) : Prop :=
  deck.status = .draft ∧ 0 < amount ∧ catalog.eligible p = true ∧
  nameCount catalog deck (catalog.name p) + amount ≤ copyLimit catalog p ∧
  RestrictionGuard catalog deck .aceSpec p amount ∧
  RestrictionGuard catalog deck .radiant p amount ∧ size deck + amount ≤ deckLimit

/-- `deck-add` (`src/deck.rkt:54–92`), with `none` for a rejected edit.
The guard mirrors the success conditions, including the same-name exclusion in the tag loop. -/
def add (catalog : Catalog printings names) (deck : State printings)
    (p : Fin printings) (amount : Nat) : Option (State printings) :=
  if AddGuard catalog deck p amount then some (edited deck p amount) else none

/-- `deck-remove` (`src/deck.rkt:135–146`). Removing an entire row sets its quantity to zero. -/
def remove (deck : State printings) (p : Fin printings) (amount : Nat) : Option (State printings) :=
  if deck.status = .draft ∧ 0 < amount ∧ amount ≤ deck.quantity p then
    some (reduced deck p amount)
  else none

private abbrev FinalizeGuard (catalog : Catalog printings names) (deck : State printings) : Prop :=
  deck.status = .draft ∧ size deck = deckLimit ∧ 0 < basicCount catalog deck ∧
  EligibleRows catalog deck

/-- `deck-finalize` (`src/deck.rkt:148–163`). It does not recheck copy caps. -/
def finalize (catalog : Catalog printings names) (deck : State printings) : Option (State printings) :=
  if FinalizeGuard catalog deck then some { deck with status := .final } else none

/-- `deck-copy` (`src/deck.rkt:165–166`), ignoring the fresh session name. -/
def copy (deck : State printings) : State printings := { deck with status := .draft }

private theorem count_add (quantity : Fin printings → Nat) (selected : Fin printings → Bool)
    (p : Fin printings) (amount : Nat) :
    countWhere (plusCopies quantity p amount) selected =
      countWhere quantity selected + (if selected p then amount else 0) := by
  unfold countWhere
  rw [← sum_single p (if selected p then amount else 0), ← sum_add]
  congr 1
  funext q
  by_cases same : q = p
  · subst q
    by_cases hit : selected p = true <;> simp [plusCopies, hit]
  · by_cases hit : selected q = true <;> simp [plusCopies, same, hit]

private theorem count_monotone (selected : Fin printings → Bool)
    {quantity other : Fin printings → Nat} (hle : ∀ p, quantity p ≤ other p) :
    countWhere quantity selected ≤ countWhere other selected := by
  apply sum_le
  intro p
  by_cases hit : selected p = true <;> simp [hit, hle]

private theorem restriction_split {catalog : Catalog printings names}
    {deck : State printings} (wf : catalog.WellFormed) (valid : EligibleRows catalog deck)
    {r : Restriction} {p : Fin printings} (hp : catalog.eligible p = true)
    (tagged : catalog.tagged r p = true) :
    restrictionCount catalog deck r =
      otherRestrictedCount catalog deck r p + nameCount catalog deck (catalog.name p) := by
  unfold restrictionCount otherRestrictedCount nameCount countWhere
  rw [← sum_add]
  congr 1
  funext q
  by_cases same : catalog.name q = catalog.name p
  · by_cases held : 0 < deck.quantity q
    · have taggedQ := (wf.sameTag r q p (valid q held) hp same).trans tagged
      simp [same, taggedQ]
    · simp [same, Nat.eq_zero_of_not_pos held]
  · by_cases taggedQ : catalog.tagged r q = true <;> simp [same, taggedQ]

theorem empty_safe (catalog : Catalog printings names) : InventorySafe catalog emptyDraft := by
  have zero (selected : Fin printings → Bool) : countWhere (fun _ => 0) selected = 0 := by
    unfold countWhere
    simp [sum_zero]
  constructor
  · simp [size, emptyDraft, zero]
  · intro p held
    have impossible := Nat.not_lt_zero 0
    exact False.elim (impossible held)
  · simp [nameCount, emptyDraft, zero]
  · simp [restrictionCount, emptyDraft, zero]

theorem add_preserves {catalog : Catalog printings names} (wf : catalog.WellFormed)
    {deck result : State printings} {p : Fin printings} {amount : Nat}
    (safe : InventorySafe catalog deck) (success : add catalog deck p amount = some result) :
    InventorySafe catalog result := by
  unfold add at success
  split at success
  next guard =>
    rcases guard with ⟨_, _, hp, nameOk, aceOk, radiantOk, sizeOk⟩
    cases success
    constructor
    · simpa [size, edited, count_add] using sizeOk
    · intro q hq
      by_cases same : q = p
      · exact same ▸ hp
      · exact safe.eligibleRows q (by simpa [edited, plusCopies, same] using hq)
    · intro q hq
      by_cases same : catalog.name p = catalog.name q
      · have cap : copyLimit catalog p = copyLimit catalog q := by
          simp [copyLimit, wf.sameEnergy p q hp hq same]
        simpa [nameCount, edited, count_add, same, cap] using nameOk
      · simpa [nameCount, edited, count_add, same] using safe.nameBound q hq
    · intro r
      by_cases tagged : catalog.tagged r p = true
      · have check : RestrictionGuard catalog deck r p amount := by
          cases r
          · exact aceOk
          · exact radiantOk
        simpa [restrictionCount, edited, count_add, tagged] using
          (show restrictionCount catalog deck r + amount ≤ 1 by
             rw [restriction_split wf safe.eligibleRows hp tagged]
             exact check tagged)
      · simpa [restrictionCount, edited, count_add, tagged] using safe.restrictionBound r
  next => contradiction

theorem remove_preserves {catalog : Catalog printings names} {deck result : State printings}
    {p : Fin printings} {amount : Nat} (safe : InventorySafe catalog deck)
    (success : remove deck p amount = some result) : InventorySafe catalog result := by
  unfold remove at success
  split at success
  next =>
    cases success
    have leQty (q : Fin printings) : (reduced deck p amount).quantity q ≤ deck.quantity q := by
      change (if q = p then deck.quantity q - amount else deck.quantity q) ≤ deck.quantity q
      split
      · exact Nat.sub_le _ _
      · exact Nat.le_refl _
    constructor
    · exact Nat.le_trans (count_monotone _ leQty) safe.sizeBound
    · exact fun q h => safe.eligibleRows q (Nat.lt_of_lt_of_le h (leQty q))
    · exact fun q h => Nat.le_trans (count_monotone _ leQty) (safe.nameBound q h)
    · exact fun r => Nat.le_trans (count_monotone _ leQty) (safe.restrictionBound r)
  next => contradiction

theorem copy_preserves {catalog : Catalog printings names} {deck : State printings}
    (safe : InventorySafe catalog deck) : InventorySafe catalog (copy deck) :=
  ⟨safe.sizeBound, safe.eligibleRows, safe.nameBound, safe.restrictionBound⟩

theorem finalize_preserves {catalog : Catalog printings names} {deck result : State printings}
    (safe : InventorySafe catalog deck) (success : finalize catalog deck = some result) :
    Finalized catalog result := by
  unfold finalize at success
  split at success
  next guard =>
    cases success
    exact ⟨rfl, guard.2.1, guard.2.2.1,
      ⟨safe.sizeBound, safe.eligibleRows, safe.nameBound, safe.restrictionBound⟩⟩
  next => contradiction

inductive Reachable (catalog : Catalog printings names) : State printings → Prop where
  | empty : Reachable catalog emptyDraft
  | added {deck result p amount} : Reachable catalog deck →
      add catalog deck p amount = some result → Reachable catalog result
  | removed {deck result p amount} : Reachable catalog deck →
      remove deck p amount = some result → Reachable catalog result
  | copied {deck} : Reachable catalog deck → Reachable catalog (copy deck)
  | finalized {deck result} : Reachable catalog deck →
      finalize catalog deck = some result → Reachable catalog result

theorem reachable_safe {catalog : Catalog printings names} (wf : catalog.WellFormed)
    {deck : State printings} (reach : Reachable catalog deck) : InventorySafe catalog deck := by
  induction reach with
  | empty => exact empty_safe catalog
  | added _ success ih => exact add_preserves wf ih success
  | removed _ success ih => exact remove_preserves ih success
  | copied _ ih => exact copy_preserves ih
  | finalized _ success ih => exact (finalize_preserves ih success).2.2.2

theorem reachable_finalize {catalog : Catalog printings names} (wf : catalog.WellFormed)
    {deck result : State printings} (reach : Reachable catalog deck)
    (success : finalize catalog deck = some result) : Finalized catalog result :=
  finalize_preserves (reachable_safe wf reach) success

theorem reachable_final {catalog : Catalog printings names} (wf : catalog.WellFormed)
    {deck : State printings} (reach : Reachable catalog deck) (status : deck.status = .final) :
    Finalized catalog deck := by
  cases reach with
  | empty => contradiction
  | added _ success =>
    unfold add at success
    split at success
    · cases success
      contradiction
    · contradiction
  | removed _ success =>
    unfold remove at success
    split at success
    · cases success
      contradiction
    · contradiction
  | copied => contradiction
  | finalized prior success => exact reachable_finalize wf prior success

end Pokemon.Deck
