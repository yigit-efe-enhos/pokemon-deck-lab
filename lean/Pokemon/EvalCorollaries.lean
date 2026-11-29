import Pokemon.Eval
import Pokemon.Opening

/-! Specialize the executable's general result to the original one-target theorems. -/

namespace Pokemon.Eval

variable {m : ℕ}

/-- Physical labels accepted by one selector. -/
def Request.selectorCards (req : Request m) (atom : Fin m) : Finset (Physical.Label ℕ) :=
  req.deck.filter fun card => req.classOf card atom

theorem Request.selectorCards_subset (req : Request m) (atom : Fin m) :
    req.selectorCards atom ⊆ req.deck :=
  Finset.filter_subset _ _

/-- A draw of zero has one outcome, with every selector count zero. -/
theorem run_draw_zero (req : Request m) :
    run { req with observation := .draw 0 } =
      .ok (if req.event.eval (fun _ => 0) then 1 else 0) := by
  rw [run_draw_sound _ 0 rfl (Nat.zero_le _)]
  change Result.ok ((labeledCount req.deck req.classOf 0 req.event.eval : ℚ) /
    (req.size.choose 0 : ℚ)) = _
  have emptyCounts : labeledTotals req.classOf ∅ = fun _ => 0 := by
    funext atom
    simp [labeledTotals]
  by_cases accepted : req.event.eval (fun _ => 0) = true <;>
    simp [labeledCount, labeledHands, Finset.powersetCard_zero, Finset.filter_singleton,
      emptyCounts, accepted]

private theorem labeledHands_inHand (req : Request m) (k : ℕ) (atom : Fin m) :
    labeledHands req.deck req.classOf k (Event.inHand atom).eval =
      Opening.hitHands req.deck (req.selectorCards atom) k := by
  ext hand
  simp only [labeledHands, Finset.mem_filter, Finset.mem_powersetCard,
    Opening.mem_hitHands_iff, Event.inHand, Event.eval, labeledTotals]
  constructor
  · rintro ⟨⟨sub, size⟩, positive⟩
    obtain ⟨c, hc⟩ := Finset.card_pos.mp (of_decide_eq_true positive)
    obtain ⟨inHand, accepted⟩ := Finset.mem_filter.mp hc
    exact ⟨sub, size, c, inHand, Finset.mem_filter.mpr ⟨sub inHand, accepted⟩⟩
  · rintro ⟨sub, size, c, inHand, accepted⟩
    refine ⟨⟨sub, size⟩, decide_eq_true ?_⟩
    exact Finset.card_pos.mpr ⟨c, Finset.mem_filter.mpr
      ⟨inHand, (Finset.mem_filter.mp accepted).2⟩⟩

private theorem labeledHands_keep (req : Request m) (basic : Fin m) :
    labeledHands req.deck req.classOf 7 (Observation.keptSeven basic).accepts =
      Opening.hitHands req.deck (req.selectorCards basic) 7 :=
  labeledHands_inHand req 7 basic

private theorem labeledHands_joint (req : Request m) (target basic : Fin m) :
    labeledHands req.deck req.classOf 7
      (fun counts => (Observation.keptSeven basic).accepts counts &&
        (Event.inHand target).eval counts) =
      Opening.jointHands req.deck (req.selectorCards target) (req.selectorCards basic) 7 := by
  rw [Opening.jointHands, ← labeledHands_inHand req 7 target, ← labeledHands_keep req basic]
  ext hand
  simp only [labeledHands, Finset.mem_inter, Finset.mem_filter, Bool.and_eq_true]
  tauto

theorem run_inHand_draw (req : Request m) (atom : Fin m) (k : ℕ)
    (feasible : k ≤ req.deck.card) :
    run { req with event := .inHand atom, observation := .draw k } =
      .ok (Opening.rawProb req.deck (req.selectorCards atom) k) := by
  rw [run_eq_spec]
  change resultFromCounts (.inHand atom) (.draw k) req.deck.card (req.deck.powersetCard k).card
    (labeledCount req.deck req.classOf k) = _
  simp only [resultFromCounts, Observation.size, Nat.not_lt.mpr feasible, if_false,
    Observation.accepts, Bool.true_and, labeledCount, labeledHands_inHand, Opening.rawProb,
    Opening.hands]

theorem run_inHand_rawSeven (req : Request m) (atom : Fin m) (feasible : 7 ≤ req.deck.card) :
    run { req with event := .inHand atom, observation := .rawSeven } =
      .ok (Opening.rawProb req.deck (req.selectorCards atom) 7) := by
  rw [run_eq_spec, ← run_inHand_draw req atom 7 feasible, run_eq_spec]
  rfl

/-- The executable's raw single-target answer is the closed form from the first milestone. -/
theorem run_inHand_draw_formula (req : Request m) (atom : Fin m) (k : ℕ)
    (feasible : k ≤ req.deck.card) :
    run { req with event := .inHand atom, observation := .draw k } =
      .ok (1 - ((req.deck.card - (req.selectorCards atom).card).choose k : ℚ) /
        (req.deck.card.choose k : ℚ)) := by
  rw [run_inHand_draw req atom k feasible,
    Opening.rawProb_one_sub (req.selectorCards_subset atom) feasible]

/-- The executable's kept single-target answer agrees with the prior conditional model. -/
theorem run_inHand_keptSeven (req : Request m) (target basic : Fin m)
    (feasible : 7 ≤ req.deck.card) :
    run { req with event := .inHand target, observation := .keptSeven basic } =
      match Opening.keptProb req.deck (req.selectorCards target) (req.selectorCards basic) 7 with
      | none => .zeroKeptMass
      | some q => .ok q := by
  rw [run_eq_spec]
  change resultFromCounts (.inHand target) (.keptSeven basic) req.deck.card
    (req.deck.powersetCard 7).card (labeledCount req.deck req.classOf 7) = _
  simp only [resultFromCounts, Observation.size, Nat.not_lt.mpr feasible, if_false,
    labeledCount, labeledHands_keep, labeledHands_joint, Opening.keptProb]
  split <;> rfl

/-- When the target is itself Basic, every hit is already a kept hand. -/
theorem run_inHand_kept_basic (req : Request m) (target basic : Fin m)
    (feasible : 7 ≤ req.deck.card) (included : req.selectorCards target ⊆ req.selectorCards basic) :
    run { req with event := .inHand target, observation := .keptSeven basic } =
      if req.deck.card.choose 7 = (req.deck.card - (req.selectorCards basic).card).choose 7 then
        .zeroKeptMass
      else .ok (((req.deck.card.choose 7 : ℚ) -
        ((req.deck.card - (req.selectorCards target).card).choose 7 : ℚ)) /
        ((req.deck.card.choose 7 : ℚ) -
          ((req.deck.card - (req.selectorCards basic).card).choose 7 : ℚ))) := by
  rw [run_inHand_keptSeven req target basic feasible,
    Opening.keptProb_subset_formula (req.selectorCards_subset basic) included]
  by_cases zero : req.deck.card.choose 7 = (req.deck.card - (req.selectorCards basic).card).choose 7
  · simp only [if_pos zero]
  · simp only [if_neg zero]

/-- When the target and Basic labels are disjoint, both must occur in a kept hit. -/
theorem run_inHand_kept_nonBasic (req : Request m) (target basic : Fin m)
    (feasible : 7 ≤ req.deck.card) (disjoint : Disjoint (req.selectorCards target) (req.selectorCards basic)) :
    run { req with event := .inHand target, observation := .keptSeven basic } =
      if req.deck.card.choose 7 = (req.deck.card - (req.selectorCards basic).card).choose 7 then
        .zeroKeptMass
      else .ok (((req.deck.card.choose 7 : ℚ) -
        ((req.deck.card - (req.selectorCards target).card).choose 7 : ℚ) -
        ((req.deck.card - (req.selectorCards basic).card).choose 7 : ℚ) +
        ((req.deck.card - ((req.selectorCards target).card +
          (req.selectorCards basic).card)).choose 7 : ℚ)) /
        ((req.deck.card.choose 7 : ℚ) -
          ((req.deck.card - (req.selectorCards basic).card).choose 7 : ℚ))) := by
  rw [run_inHand_keptSeven req target basic feasible,
    Opening.keptProb_disjoint_formula (req.selectorCards_subset target)
      (req.selectorCards_subset basic) disjoint]
  by_cases zero : req.deck.card.choose 7 = (req.deck.card - (req.selectorCards basic).card).choose 7
  · simp only [if_pos zero]
  · simp only [if_neg zero]

end Pokemon.Eval
