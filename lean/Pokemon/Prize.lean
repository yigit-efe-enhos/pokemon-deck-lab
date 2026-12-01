import Pokemon.Eval
import Pokemon.PrizePhysical

/-! Exact Prize queries on resolved printing rows. The executable starts with
six Prizes; the specification starts with a uniformly chosen kept seven. -/

namespace Pokemon.Prize

open Pokemon.Eval Pokemon.PrizePhysical

variable {m : ℕ}

/-- Count Basic copies from the printing quantities supplied to the executable. -/
def basicCount (req : Request m) (basic : Fin m) : ℕ :=
  ∑ p ∈ req.printings.filter (fun p => req.flags p basic), req.quantity p

theorem card_basics (req : Request m) (basic : Fin m) :
    (req.deck.filter (fun c => req.classOf c basic)).card = basicCount req basic :=
  Physical.card_filter_cards _ _ (fun p => req.flags p basic = true)

/-- Weight each winning six-card class vector by its physical multiplicity
and the number of kept hands in the remaining deck. -/
def runEvent (req : Request m) (basic : Fin m) (event : Event m) : Result :=
  if req.size < 13 then .oversizedDraw
  else
    let b := basicCount req basic
    let keep := keepCount req.size b 7
    if keep = 0 then .zeroKeptMass
    else
      let wins := groupedWeightedSum req.keys req.classSize id 6 fun totals =>
        if event.eval totals then keepCount (req.size - 6) (b - totals basic) 7 else 0
      .ok ((wins : ℚ) / (keep * (req.size - 7).choose 6 : ℕ))

/-- Specialize the Prize evaluator to an exact copy count on one selector. -/
def run (req : Request m) (basic : Fin m) (k : ℕ) (target : Fin m) : Result :=
  runEvent req basic (.exactly k target)

/-- Average the per-hand Prize probabilities uniformly over kept sevens.
Within each hand, count the successful six-card subsets of its complement
and divide by the number of all six-card subsets of that same complement. -/
def experiment {α : Type*} [DecidableEq α] (deck : Finset α) (basic : α → Bool)
    (win : Finset α → Bool) : Result :=
  if deck.card < 13 then .oversizedDraw
  else if (kept deck basic 7).card = 0 then .zeroKeptMass
  else .ok (handFirstMean deck basic 7 6 win)

/-- Every resolved Prize event has its physical hand-first probability. -/
theorem runEvent_sound (req : Request m) (basic : Fin m) (event : Event m) :
    runEvent req basic event =
      experiment req.deck (fun c => req.classOf c basic)
        (fun prizes => event.eval (labeledTotals req.classOf prizes)) := by
  unfold runEvent experiment
  rw [req.card_deck, card_kept, req.card_deck, card_basics]
  by_cases small : req.size < 13
  · simp [small]
  simp only [small, if_false]
  by_cases empty : keepCount req.size (basicCount req basic) 7 = 0
  · simp [empty]
  simp only [empty, if_false]
  rw [handFirstMean_eq, handFirstTotal_eq, handFirstWins_eq, card_kept, req.card_deck, card_basics,
    groupedWeightedSum_sound req.deck req.keys req.classOf req.classSize id req.classOf
      6 _ req.cover (fun key _ => (req.card_class key).symm) (fun _ _ => rfl)]
  rfl

/-- For every resolved deck, target selector and natural threshold, the
computed answer agrees with counting target labels in the hand-first deal.
Each selector is evaluated independently on every physical copy. -/
theorem run_exactly_sound (req : Request m) (basic : Fin m) (k : ℕ) (target : Fin m) :
    run req basic k target =
      experiment req.deck (fun c => req.classOf c basic)
        (fun prizes => decide ((prizes.filter (fun c => req.classOf c target)).card = k)) :=
  runEvent_sound req basic (.exactly k target)

/-- On a deck large enough for both draws, the undefined keep result occurs
exactly when there is no seven-card physical hand holding a Basic. -/
theorem run_zeroKeptMass_iff (req : Request m) (basic : Fin m) (k : ℕ) (target : Fin m)
    (fits : 13 ≤ req.size) :
    run req basic k target = .zeroKeptMass ↔
      kept req.deck (fun c => req.classOf c basic) 7 = ∅ := by
  rw [run_exactly_sound]
  simp only [experiment, req.card_deck, Nat.not_lt.mpr fits, if_false, Finset.card_eq_zero]
  split <;> simp_all

end Pokemon.Prize
