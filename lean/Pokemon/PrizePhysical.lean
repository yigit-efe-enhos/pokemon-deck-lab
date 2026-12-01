import Pokemon.Opening
import Mathlib.Algebra.BigOperators.Field
import Mathlib.Algebra.BigOperators.Group.Finset.Piecewise
import Mathlib.Algebra.BigOperators.Group.Finset.Sigma

/-! Count two consecutive uniform draws of distinct physical cards. Each kept hand
leaves equally many possible Prize sets, so hand-first sampling is uniform on the
admissible pairs. Reversing the sums lets a grouped evaluator count Prizes first. -/

namespace Pokemon.PrizePhysical

variable {α : Type*} [DecidableEq α]

/-- A hand is kept when it contains at least one Basic physical card. -/
def kept (deck : Finset α) (basic : α → Bool) (h : ℕ) : Finset (Finset α) :=
  Opening.hitHands deck (deck.filter (fun a => basic a = true)) h

theorem mem_kept {deck hand : Finset α} {basic : α → Bool} {h : ℕ} :
    hand ∈ kept deck basic h ↔
      hand ⊆ deck ∧ hand.card = h ∧ ∃ a ∈ hand, basic a = true := by
  rw [kept, Opening.mem_hitHands_iff]
  constructor
  · rintro ⟨sub, size, a, ha, hb⟩
    exact ⟨sub, size, a, ha, (Finset.mem_filter.mp hb).2⟩
  · rintro ⟨sub, size, a, ha, hb⟩
    exact ⟨sub, size, a, ha, Finset.mem_filter.mpr ⟨sub ha, hb⟩⟩

/-- Choose any hand, then subtract the hands made entirely of non-Basics. -/
def keepCount (n b h : ℕ) : ℕ := n.choose h - (n - b).choose h

theorem card_kept (deck : Finset α) (basic : α → Bool) (h : ℕ) :
    (kept deck basic h).card = keepCount deck.card (deck.filter (fun a => basic a = true)).card h :=
  Opening.card_hitHands (Finset.filter_subset _ _)

/-- Draw a kept hand first, then count winning Prize sets in its complement. -/
def handFirstWins (deck : Finset α) (basic : α → Bool) (h p : ℕ)
    (accept : Finset α → Bool) : ℕ :=
  ∑ hand ∈ kept deck basic h, (((deck \ hand).powersetCard p).filter (fun prizes => accept prizes = true)).card

/-- All possible continuations of the kept hands. -/
def handFirstTotal (deck : Finset α) (basic : α → Bool) (h p : ℕ) : ℕ :=
  ∑ hand ∈ kept deck basic h, ((deck \ hand).powersetCard p).card

theorem handFirstTotal_eq (deck : Finset α) (basic : α → Bool) (h p : ℕ) :
    handFirstTotal deck basic h p = (kept deck basic h).card * (deck.card - h).choose p := by
  unfold handFirstTotal
  calc
    _ = ∑ _hand ∈ kept deck basic h, (deck.card - h).choose p := by
      apply Finset.sum_congr rfl
      intro hand hh
      obtain ⟨sub, size, _⟩ := mem_kept.mp hh
      rw [Finset.card_powersetCard, Finset.card_sdiff_of_subset sub, size]
    _ = _ := by simp

private theorem winningContinuations (deck hand : Finset α) (p : ℕ)
    (accept : Finset α → Bool) :
    ((deck \ hand).powersetCard p).filter (fun prizes => accept prizes = true) =
      (deck.powersetCard p).filter (fun prizes => accept prizes = true ∧ Disjoint hand prizes) := by
  ext prizes
  simp only [Finset.mem_filter, Finset.mem_powersetCard, Finset.subset_sdiff]
  rw [disjoint_comm (a := prizes) (b := hand)]
  tauto

private theorem kept_avoiding (deck prizes : Finset α) (basic : α → Bool) (h : ℕ) :
    (kept deck basic h).filter (fun hand => Disjoint hand prizes) =
      kept (deck \ prizes) basic h := by
  ext hand
  simp only [Finset.mem_filter, mem_kept, Finset.subset_sdiff]
  tauto

theorem card_kept_complement (deck prizes : Finset α) (basic : α → Bool) (h p : ℕ)
    (hp : prizes ∈ deck.powersetCard p) :
    (kept (deck \ prizes) basic h).card =
      keepCount (deck.card - p)
        ((deck.filter (fun a => basic a)).card - (prizes.filter (fun a => basic a)).card) h := by
  obtain ⟨sub, size⟩ := Finset.mem_powersetCard.mp hp
  have filters : (deck \ prizes).filter (fun a => basic a) =
      deck.filter (fun a => basic a) \ prizes.filter (fun a => basic a) := by
    ext a
    simp only [Finset.mem_filter, Finset.mem_sdiff]
    tauto
  rw [card_kept, Finset.card_sdiff_of_subset sub, size, filters,
    Finset.card_sdiff_of_subset (Finset.filter_subset_filter _ sub)]

/-- The hand-first experiment counts each winning pair exactly once when
reindexed by its Prize set, even when Basic and target labels overlap. -/
theorem handFirstWins_eq (deck : Finset α) (basic : α → Bool) (h p : ℕ)
    (accept : Finset α → Bool) :
    handFirstWins deck basic h p accept =
      ∑ prizes ∈ deck.powersetCard p,
        if accept prizes then keepCount (deck.card - p)
          ((deck.filter (fun a => basic a)).card - (prizes.filter (fun a => basic a)).card) h
        else 0 := by
  unfold handFirstWins
  have perHand (hand : Finset α) :
      (((deck \ hand).powersetCard p).filter (fun prizes => accept prizes = true)).card =
        ∑ prizes ∈ deck.powersetCard p, if accept prizes = true ∧ Disjoint hand prizes then 1 else 0 := by
    rw [winningContinuations, Finset.card_filter]
  simp_rw [perHand]
  rw [Finset.sum_comm]
  apply Finset.sum_congr rfl
  intro prizes hp
  by_cases pass : accept prizes = true
  · simp only [pass, true_and, if_true]
    rw [← Finset.card_filter, kept_avoiding, card_kept_complement deck prizes basic h p hp]
  · simp [pass]

/-- Choose a hand uniformly from the supplied family, then choose a Prize set
uniformly from that hand's complement. The caller handles zero sample mass. -/
def meanGivenHands (deck : Finset α) (hands : Finset (Finset α)) (p : ℕ)
    (accept : Finset α → Bool) : ℚ :=
  (∑ hand ∈ hands,
    ((((deck \ hand).powersetCard p).filter (fun prizes => accept prizes)).card : ℚ) /
      ((deck \ hand).powersetCard p).card) / hands.card

/-- Every hand of the same size leaves equally many continuations. This makes
uniform sampling on pairs agree with the mean of per-hand probabilities. -/
theorem meanGivenHands_eq (deck : Finset α) (hands : Finset (Finset α)) {h : ℕ} (p : ℕ)
    (accept : Finset α → Bool) (hh : ∀ hand ∈ hands, hand ∈ deck.powersetCard h) :
    meanGivenHands deck hands p accept =
      (↑(∑ hand ∈ hands,
        (((deck \ hand).powersetCard p).filter (fun prizes => accept prizes)).card) : ℚ) /
        (hands.card * (deck.card - h).choose p : ℕ) := by
  unfold meanGivenHands
  calc
    _ = (∑ hand ∈ hands,
          ((((deck \ hand).powersetCard p).filter (fun prizes => accept prizes)).card : ℚ) /
            (deck.card - h).choose p) / hands.card := by
      congr 1
      apply Finset.sum_congr rfl
      intro hand hmem
      obtain ⟨sub, size⟩ := Finset.mem_powersetCard.mp (hh hand hmem)
      rw [Finset.card_powersetCard, Finset.card_sdiff_of_subset sub, size]
    _ = _ := by
      rw [← Finset.sum_div, div_div]
      simp [mul_comm]

/-- Uniformly sample a kept hand and then its Prizes from the remainder. -/
def handFirstMean (deck : Finset α) (basic : α → Bool) (h p : ℕ)
    (accept : Finset α → Bool) : ℚ :=
  meanGivenHands deck (kept deck basic h) p accept

theorem handFirstMean_eq (deck : Finset α) (basic : α → Bool) (h p : ℕ)
    (accept : Finset α → Bool) :
    handFirstMean deck basic h p accept =
      (handFirstWins deck basic h p accept : ℚ) / handFirstTotal deck basic h p := by
  rw [handFirstMean, meanGivenHands_eq (h := h), handFirstTotal_eq]
  · rfl
  · intro hand hh
    obtain ⟨sub, size, _⟩ := mem_kept.mp hh
    exact Finset.mem_powersetCard.mpr ⟨sub, size⟩

end Pokemon.PrizePhysical
