import Pokemon.Opening

/-! Fixed-hand controls for drawing all copies of a target as Prizes. -/

namespace Pokemon.Prize

variable {α : Type*} [DecidableEq α]

/-- Draw a uniform Prize set from the complement of a particular hand and ask
whether it contains every target label. An oversized draw has no outcomes. -/
def allTargetsAfterHand (deck hand targets : Finset α) (p : ℕ) : Option ℚ :=
  let draws := (deck \ hand).powersetCard p
  if draws.card = 0 then none
  else some (((draws.filter (targets ⊆ ·)).card : ℚ) / draws.card)

/-- To Prize every target still in the deck, fill the remaining Prize slots
with non-target cards. Holding even one target makes this event impossible. -/
theorem allTargetsAfterHand_formula (deck hand targets : Finset α) (p : ℕ)
    (hh : hand ⊆ deck) (ht : targets ⊆ deck) (fits : p ≤ deck.card - hand.card) :
    allTargetsAfterHand deck hand targets p =
      some (if Disjoint targets hand ∧ targets.card ≤ p then
        (((deck.card - hand.card - targets.card).choose (p - targets.card) : ℚ) /
          (deck.card - hand.card).choose p) else 0) := by
  have hsize := Finset.card_sdiff_of_subset hh
  have hden := (Nat.choose_pos fits).ne'
  unfold allTargetsAfterHand
  simp only [Finset.card_powersetCard, hsize, hden, if_false]
  by_cases possible : Disjoint targets hand ∧ targets.card ≤ p
  · rw [if_pos possible, Finset.card_filter_powersetCard_subset targets (deck \ hand) p
      (Finset.subset_sdiff.mpr ⟨ht, possible.1⟩) possible.2, hsize]
  · have empty : (((deck \ hand).powersetCard p).filter (targets ⊆ ·)) = ∅ := by
      apply Finset.eq_empty_iff_forall_notMem.mpr
      intro prizes hp
      obtain ⟨hp, contains⟩ := Finset.mem_filter.mp hp
      obtain ⟨sub, size⟩ := Finset.mem_powersetCard.mp hp
      exact possible ⟨(Finset.subset_sdiff.mp (contains.trans sub)).2,
        size ▸ Finset.card_le_card contains⟩
    simp [possible, empty]

/-- With both copies outside a seven-card hand in a 60-card deck, six Prizes
contain both with probability 15/1378, for every such hand. -/
theorem bothPrized_afterNeither (deck hand targets : Finset α) (hh : hand ⊆ deck)
    (ht : targets ⊆ deck) (n : deck.card = 60) (h : hand.card = 7) (t : targets.card = 2)
    (neither : Disjoint targets hand) :
    allTargetsAfterHand deck hand targets 6 = some (15 / 1378) := by
  rw [allTargetsAfterHand_formula _ _ _ _ hh ht (by simp [n, h])]
  simp only [n, h, t, neither, Nat.reduceLeDiff, and_self, if_true, Nat.reduceSub]
  norm_num [Nat.choose_eq_descFactorial_div_factorial, Nat.descFactorial, Nat.factorial]

/-- With one of the two labels in hand, no six-card Prize set can contain both. -/
theorem bothPrized_afterOne (deck hand targets : Finset α) (hh : hand ⊆ deck)
    (ht : targets ⊆ deck) (n : deck.card = 60) (h : hand.card = 7)
    (one : (targets ∩ hand).card = 1) :
    allTargetsAfterHand deck hand targets 6 = some 0 := by
  have overlap : ¬ Disjoint targets hand := by
    intro hd
    simp [Finset.disjoint_iff_inter_eq_empty.mp hd] at one
  rw [allTargetsAfterHand_formula _ _ _ 6 hh ht (by simp [n, h])]
  simp [overlap]

end Pokemon.Prize
