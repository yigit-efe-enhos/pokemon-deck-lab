import Pokemon.Deck
import Pokemon.Opening
import Pokemon.Physical

/-! Connect the deck checker's quantities and Basic count to the sample space. -/

namespace Pokemon.Deck

variable {printings names : ℕ}

def labeledCards (deck : State printings) : Finset (Physical.Label (Fin printings)) :=
  Physical.cards Finset.univ deck.quantity

def labeledBasics (catalog : Catalog printings names) (deck : State printings) :
    Finset (Physical.Label (Fin printings)) :=
  (labeledCards deck).filter (fun c => catalog.basicPokemon c.1 = true)

theorem card_labeledCards (deck : State printings) : (labeledCards deck).card = size deck := by
  rw [labeledCards, Physical.card_cards, size_eq_sum]

theorem card_labeledBasics (catalog : Catalog printings names) (deck : State printings) :
    (labeledBasics catalog deck).card = basicCount catalog deck := by
  rw [labeledBasics, labeledCards, Physical.card_filter_cards Finset.univ deck.quantity
    (fun p => catalog.basicPokemon p = true), basicCount_eq_sum]

/-- An actually finalized deck always has at least one kept opening seven. -/
theorem finalized_keptSeven_defined {catalog : Catalog printings names} {deck : State printings}
    (h : Finalized catalog deck) (target : Finset (Physical.Label (Fin printings))) :
    Opening.keptProb (labeledCards deck) target (labeledBasics catalog deck) 7 ≠ none := by
  obtain ⟨_, size60, hasBasic, _⟩ := h
  have hsub : labeledBasics catalog deck ⊆ labeledCards deck := Finset.filter_subset _ _
  have hbasic : (labeledBasics catalog deck).Nonempty :=
    Finset.card_pos.mp (by simpa only [card_labeledBasics] using hasBasic)
  have hsize : 7 ≤ (labeledCards deck).card := by
    rw [card_labeledCards, size60, deckLimit]
    decide
  exact Opening.keptProb_ne_none_of_basic hsub hbasic (by decide) hsize

end Pokemon.Deck
