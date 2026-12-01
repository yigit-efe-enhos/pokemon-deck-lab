import Pokemon.Physical

/-! Resolve a player's canonical card name, card category, or Trainer subtype
against the supplied catalog facts of each printing row. Row numbers are the
printing IDs in the typed checker request. -/

namespace Pokemon

inductive Selector where
  | name (canonicalName : String)
  | category (category : String)
  | trainerKind (subcategory : String)
  deriving DecidableEq

namespace Selector

structure Facts where
  name : String
  category : String
  subcategory : String
  deriving Inhabited

/-- Direct meaning of the player's selector on a catalog entry. -/
def Describes : Selector → Facts → Prop
  | .name n, row => row.name = n
  | .category k, row => row.category = k
  | .trainerKind k, row => row.category = "trainer" ∧ row.subcategory = k

instance (s : Selector) (row : Facts) : Decidable (s.Describes row) := by
  cases s <;> unfold Describes <;> infer_instance

private def acceptsRow : Selector → Facts → Bool
  | .name n, row => row.name == n
  | .category k, row => row.category == k
  | .trainerKind k, row => row.category == "trainer" && row.subcategory == k

/-- Keep every matching occupied printing. A name can select several rows. -/
def resolve (printings : Finset ℕ) (quantity : ℕ → ℕ) (facts : ℕ → Facts)
    (s : Selector) : Finset ℕ :=
  printings.filter fun p => 0 < quantity p ∧ acceptsRow s (facts p)

/-- The resolver returns exactly the occupied rows whose supplied fields
satisfy the selector. In particular a Trainer subtype checks both fields. -/
theorem mem_resolve_iff (printings : Finset ℕ) (quantity : ℕ → ℕ) (facts : ℕ → Facts)
    (s : Selector) (p : ℕ) :
    p ∈ resolve printings quantity facts s ↔
      p ∈ printings ∧ 0 < quantity p ∧ s.Describes (facts p) := by
  cases s <;> simp [resolve, acceptsRow, Describes]

/-- On a physical hand, testing the resolved row of each copy selects the
same cards as reading the name or category fields directly on each copy. -/
theorem filter_hand_eq (printings : Finset ℕ) (quantity : ℕ → ℕ) (facts : ℕ → Facts)
    (s : Selector) (hand : Finset (Physical.Label ℕ))
    (valid : hand ⊆ Physical.cards printings quantity) :
    hand.filter (fun c => c.1 ∈ resolve printings quantity facts s) =
      hand.filter (fun c => s.Describes (facts c.1)) := by
  apply Finset.filter_congr
  intro ⟨p, i⟩ hc
  obtain ⟨hp, hi⟩ := Physical.mem_cards.mp (valid hc)
  simp only [mem_resolve_iff, hp, Nat.zero_lt_of_lt hi, true_and]

end Selector
end Pokemon
