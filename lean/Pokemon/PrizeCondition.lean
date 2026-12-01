import Pokemon.Prize
import Pokemon.PrizeRemaining

/-! Prize queries conditioned on an additional event on the kept hand.
The executable counts hand compositions, removes their class multiplicities,
and counts Prize compositions in the remainder. The reference draws labels. -/

namespace Pokemon.Prize

open Pokemon.Eval Pokemon.PrizePhysical

variable {m : ℕ}

private def keepAccept (basic : Fin m) (totals : Fin m → ℕ) : Bool :=
  decide (0 < totals basic)

private def eligibleAccept (basic : Fin m) (event : Event m) (totals : Fin m → ℕ) : Bool :=
  keepAccept basic totals && event.eval totals

private def conditionedWins (req : Request m) (basic : Fin m) (handEvent prizeEvent : Event m) : ℕ :=
  groupedVectorSum req.keys req.classSize 7 fun x =>
    if eligibleAccept basic handEvent (groupedTotals req.keys id x) then
      groupedCount req.keys (remainingSize req x) id 6 prizeEvent.eval
    else 0

/-- Count Prize sets from the cards left by each eligible hand composition. -/
def runConditioned (req : Request m) (basic : Fin m) (handEvent prizeEvent : Event m) : Result :=
  if req.size < 13 then .oversizedDraw
  else if keepCount req.size (basicCount req basic) 7 = 0 then .zeroKeptMass
  else
    let eligible := groupedCount req.keys req.classSize id 7 (eligibleAccept basic handEvent)
    if eligible = 0 then .zeroConditionedMass
    else .ok ((conditionedWins req basic handEvent prizeEvent : ℚ) /
      (eligible * (req.size - 7).choose 6 : ℕ))

section Physical

variable {α : Type*} [DecidableEq α]

/-- Draw from the kept hands satisfying the hand event. Inside that average,
draw six physical cards uniformly from the complement of this specific hand. -/
def conditionedExperiment (deck : Finset α) (basic : α → Bool)
    (handEvent prizeEvent : Finset α → Bool) : Result :=
  if deck.card < 13 then .oversizedDraw
  else
    let keeps := kept deck basic 7
    if keeps.card = 0 then .zeroKeptMass
    else
      let eligible := keeps.filter fun hand => handEvent hand
      if eligible.card = 0 then .zeroConditionedMass
      else .ok (meanGivenHands deck eligible 6 prizeEvent)

end Physical

private theorem kept_eq_labeledHands (req : Request m) (basic : Fin m) :
    kept req.deck (fun c => req.classOf c basic) 7 =
      labeledHands req.deck req.classOf 7 (keepAccept basic) := by
  ext hand
  simp only [mem_kept, labeledHands, Finset.mem_filter, Finset.mem_powersetCard, keepAccept,
    labeledTotals, decide_eq_true_eq, Finset.card_pos, Finset.Nonempty]
  tauto

private theorem eligible_eq_labeledHands (req : Request m) (basic : Fin m) (event : Event m) :
    (kept req.deck (fun c => req.classOf c basic) 7).filter
        (fun hand => event.eval (labeledTotals req.classOf hand)) =
      labeledHands req.deck req.classOf 7 (eligibleAccept basic event) := by
  rw [kept_eq_labeledHands]
  ext hand
  simp [labeledHands, eligibleAccept, and_assoc]

private theorem conditionedWins_eq (req : Request m) (basic : Fin m) (handEvent prizeEvent : Event m) :
    conditionedWins req basic handEvent prizeEvent =
      ∑ hand ∈ labeledHands req.deck req.classOf 7 (eligibleAccept basic handEvent),
        labeledCount (req.deck \ hand) req.classOf 6 prizeEvent.eval := by
  rw [conditionedWins, groupedVectorSum_sound req.deck req.keys req.classOf req.classSize 7 _
    req.cover (fun key _ => (req.card_class key).symm), labeledHands, Finset.sum_filter]
  apply Finset.sum_congr rfl
  intro hand h
  have sub := (Finset.mem_powersetCard.mp h).1
  rw [groupedTotals_countVector req.keys req.classOf id req.classOf hand
    (fun c hc => req.cover c (sub hc)) (fun _ _ => rfl),
    groupedCount_remaining req hand sub 6 prizeEvent.eval]

/-- The executable's exact answer (or error) for any pair of resolved hand
and Prize events is the hand-first uniform conditional experiment. -/
theorem runConditioned_sound (req : Request m) (basic : Fin m) (handEvent prizeEvent : Event m) :
    runConditioned req basic handEvent prizeEvent =
      conditionedExperiment req.deck (fun c => req.classOf c basic)
        (fun hand => handEvent.eval (labeledTotals req.classOf hand))
        (fun prizes => prizeEvent.eval (labeledTotals req.classOf prizes)) := by
  have count_eq (accept : (Fin m → ℕ) → Bool) :=
    groupedCount_sound req.deck req.keys req.classOf req.classSize id req.classOf 7 accept
      req.cover (fun key _ => (req.card_class key).symm) (fun _ _ => rfl)
  unfold runConditioned conditionedExperiment
  simp only [eligible_eq_labeledHands, card_kept, card_basics, req.card_deck, count_eq, labeledCount]
  split <;> try rfl
  split <;> try rfl
  split <;> try rfl
  rw [meanGivenHands_eq (h := 7), req.card_deck, conditionedWins_eq]
  · rfl
  · intro hand hh
    exact (Finset.mem_filter.mp hh).1

end Pokemon.Prize
