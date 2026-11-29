import Mathlib.Algebra.BigOperators.Group.Finset.Sigma
import Mathlib.Data.Finset.Card

/-! A printing with quantity `q` contributes the distinct labels `(printing, i)`
for `0 ≤ i < q`. Filters on a printing therefore count all of its physical copies. -/

namespace Pokemon.Physical

variable {Printing : Type}

/-- The first field identifies the printing. The second identifies a physical copy. -/
abbrev Label (Printing : Type) := Σ _ : Printing, ℕ

/-- Expand the supplied finite set of printing IDs using its quantities. -/
def cards (printings : Finset Printing) (quantity : Printing → ℕ) : Finset (Label Printing) :=
  printings.sigma fun p => Finset.range (quantity p)

@[simp]
theorem mem_cards {printings : Finset Printing} {quantity : Printing → ℕ}
    {p : Printing} {i : ℕ} :
    (⟨p, i⟩ : Label Printing) ∈ cards printings quantity ↔
      p ∈ printings ∧ i < quantity p := by
  simp [cards]

@[simp]
theorem card_cards (printings : Finset Printing) (quantity : Printing → ℕ) :
    (cards printings quantity).card = ∑ p ∈ printings, quantity p := by
  simp [cards, Finset.card_sigma]

/-- A printing-level filter commutes with expansion to physical labels. -/
theorem filter_cards (printings : Finset Printing) (quantity : Printing → ℕ)
    (wanted : Printing → Prop) [DecidablePred wanted] :
    (cards printings quantity).filter (fun c => wanted c.1) =
      cards (printings.filter wanted) quantity := by
  ext ⟨p, i⟩
  simp [and_comm, and_left_comm]

/-- The label count for any printing-level filter equals the sum of its quantities. -/
theorem card_filter_cards (printings : Finset Printing) (quantity : Printing → ℕ)
    (wanted : Printing → Prop) [DecidablePred wanted] :
    ((cards printings quantity).filter (fun c => wanted c.1)).card =
      ∑ p ∈ printings.filter wanted, quantity p := by
  rw [filter_cards, card_cards]

end Pokemon.Physical
