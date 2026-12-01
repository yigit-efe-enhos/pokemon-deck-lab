import Pokemon.EvalInput

/-! Connect an exact named-card query to an independent name and Basic
assignment for the printing rows that contribute physical copies. -/

namespace Pokemon.EvalInput

open PrizePhysical

private theorem experiment_congr {α : Type*} [DecidableEq α] (deck : Finset α)
    {basic₁ basic₂ : α → Bool} {win₁ win₂ : Finset α → Bool}
    (basics : ∀ c ∈ deck, basic₁ c = basic₂ c)
    (wins : ∀ prizes ⊆ deck, win₁ prizes = win₂ prizes) :
    Prize.experiment deck basic₁ win₁ = Prize.experiment deck basic₂ win₂ := by
  have sameBasics : deck.filter (fun c => basic₁ c) = deck.filter (fun c => basic₂ c) :=
    Finset.filter_congr (fun c hc => by rw [basics c hc])
  have sameHands : kept deck basic₁ 7 = kept deck basic₂ 7 := by
    simp only [kept, sameBasics]
  have samePrizes (hand : Finset α) :
      ((deck \ hand).powersetCard 6).filter (fun prizes => win₁ prizes) =
        ((deck \ hand).powersetCard 6).filter (fun prizes => win₂ prizes) := by
    apply Finset.filter_congr
    intro prizes hp
    rw [wins prizes ((Finset.mem_powersetCard.mp hp).1.trans Finset.sdiff_subset)]
  simp only [Prize.experiment, handFirstMean, meanGivenHands, sameHands, samePrizes]

/-- When the resolver's two flag columns agree with the catalog on occupied
rows, the typed workspace evaluator computes the probability of exactly
`k` physical copies bearing `wanted` across every printing of that name. -/
theorem WorkspaceRequest.evaluate_prizeName_sound {Name : Type*} [DecidableEq Name]
    (decoded : WorkspaceRequest) (basic target : Fin decoded.atoms.size) (k : ℕ)
    (nameOf : ℕ → Name) (wanted : Name) (isBasic : ℕ → Bool)
    (query : decoded.query = .prizes basic none (.exactly k target))
    (basicResolved : ∀ p ∈ decoded.request.printings, 0 < decoded.request.quantity p →
      decoded.request.flags p basic = isBasic p)
    (nameResolved : ∀ p ∈ decoded.request.printings, 0 < decoded.request.quantity p →
      decoded.request.flags p target = decide (nameOf p = wanted)) :
    decoded.evaluate = Prize.experiment decoded.request.deck (fun c => isBasic c.1)
      (fun prizes => decide ((prizes.filter (fun c => nameOf c.1 = wanted)).card = k)) := by
  rw [decoded.evaluate_prizeExact_sound basic k target query]
  apply experiment_congr
  · intro ⟨p, i⟩ hc
    obtain ⟨hp, hi⟩ := Physical.mem_cards.mp hc
    exact basicResolved p hp (Nat.zero_lt_of_lt hi)
  · intro prizes sub
    have sameTargets : prizes.filter (fun c => decoded.request.classOf c target) =
        prizes.filter (fun c => nameOf c.1 = wanted) := by
      apply Finset.filter_congr
      intro ⟨p, i⟩ hc
      obtain ⟨hp, hi⟩ := Physical.mem_cards.mp (sub hc)
      simp only [Eval.Request.classOf, nameResolved p hp (Nat.zero_lt_of_lt hi), decide_eq_true_eq]
    rw [sameTargets]

end Pokemon.EvalInput
