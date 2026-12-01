import Pokemon.Request
import Pokemon.Group
import Mathlib.Data.Finset.Powerset
import Mathlib.Algebra.Order.Field.Rat

/-!
# Resolved opening hand queries

The evaluator walks vectors of class counts. A vector contributes a product of
binomial counts. The specification instead counts unordered hands of distinct
physical copies. An observation and an event read the same selector totals in
either model.
-/

namespace Pokemon.Eval

open scoped BigOperators

variable {α σ : Type*} {m : ℕ} [DecidableEq σ]

/-- Feasible class counts for an unordered hand of size `k`. -/
def vectors (keys : Finset σ) (classSize : σ → ℕ) (k : ℕ) :
    Finset (↥keys → ℕ) :=
  (Fintype.piFinset fun key : ↥keys => Finset.range (min k (classSize key) + 1)).filter
    fun x => (∑ key : ↥keys, x key) = k

/-- Reconstruct each selector's count by adding every class that satisfies it. -/
def groupedTotals (keys : Finset σ) (project : σ → Signature m)
    (x : ↥keys → ℕ) : Fin m → ℕ :=
  fun atom => ∑ key : ↥keys, if project key atom then x key else 0

/-- Count the hands admitted by a predicate without expanding individual copies. -/
def groupedCount (keys : Finset σ) (classSize : σ → ℕ) (project : σ → Signature m)
    (k : ℕ) (accept : (Fin m → ℕ) → Bool) : ℕ :=
  ∑ x ∈ (vectors keys classSize k).filter (fun x => accept (groupedTotals keys project x)),
    ∏ key : ↥keys, (classSize key).choose (x key)

/-- Weight each vector by its number of physical realizations. The weight can
inspect the full vector when a second draw needs each remaining class size. -/
def groupedVectorSum (keys : Finset σ) (classSize : σ → ℕ)
    (k : ℕ) (weight : (↥keys → ℕ) → ℕ) : ℕ :=
  ∑ x ∈ vectors keys classSize k, (∏ key : ↥keys, (classSize key).choose (x key)) * weight x

/-- A weight that depends only on aggregate selector counts. -/
def groupedWeightedSum (keys : Finset σ) (classSize : σ → ℕ) (project : σ → Signature m)
    (k : ℕ) (weight : (Fin m → ℕ) → ℕ) : ℕ :=
  groupedVectorSum keys classSize k (fun x => weight (groupedTotals keys project x))

/-- Evaluate an atom by counting the physical copies that satisfy it. -/
def labeledTotals (flags : α → Signature m) (hand : Finset α) : Fin m → ℕ :=
  fun atom => (hand.filter fun card => flags card atom).card

def labeledHands (deck : Finset α) (flags : α → Signature m)
    (k : ℕ) (accept : (Fin m → ℕ) → Bool) : Finset (Finset α) :=
  (deck.powersetCard k).filter fun hand => accept (labeledTotals flags hand)

def labeledCount (deck : Finset α) (flags : α → Signature m)
    (k : ℕ) (accept : (Fin m → ℕ) → Bool) : ℕ :=
  (labeledHands deck flags k accept).card

/-- Validate the draw size, then divide the admissible event mass by the observation mass. -/
def resultFromCounts (event : Event m) (obs : Observation m) (size rawMass : ℕ)
    (mass : ((Fin m → ℕ) → Bool) → ℕ) : Result :=
  if size < obs.size then .oversizedDraw
  else
    let eventMass := mass fun totals => obs.accepts totals && event.eval totals
    match obs with
    | .keptSeven _ =>
      let keepMass := mass obs.accepts
      if keepMass = 0 then .zeroKeptMass else .ok ((eventMass : ℚ) / keepMass)
    | .rawSeven | .draw _ => .ok ((eventMass : ℚ) / rawMass)

/-- The executable walk may use any grouping whose keys carry the projected flags. -/
def runWithGrouping (req : Request m) (keys : Finset σ) (classSize : σ → ℕ)
    (project : σ → Signature m) : Result :=
  resultFromCounts req.event req.observation req.size (req.size.choose req.observation.size)
    (groupedCount keys classSize project req.observation.size)

/-- The default grouping uses only occupied signatures and sums printing quantities. -/
def run (req : Request m) : Result :=
  runWithGrouping req req.keys req.classSize id

/-- Reference semantics over the uniform finite sample of unordered physical hands. -/
def spec (req : Request m) : Result :=
  resultFromCounts req.event req.observation req.deck.card
    (req.deck.powersetCard req.observation.size).card
    (labeledCount req.deck req.classOf req.observation.size)

section Proofs

variable [DecidableEq α]

private theorem countVector_mem_vectors (deck hand : Finset α) (keys : Finset σ)
    (classOf : α → σ) (classSize : σ → ℕ) (k : ℕ)
    (covered : ∀ card ∈ deck, classOf card ∈ keys)
    (sizes : ∀ key ∈ keys, classSize key = (Group.classCards deck classOf key).card)
    (inDeck : hand ⊆ deck) (handSize : hand.card = k) :
    Group.countVector keys classOf hand ∈ vectors keys classSize k := by
  apply Finset.mem_filter.mpr
  refine ⟨Fintype.mem_piFinset.mpr ?_, ?_⟩
  · intro key
    apply Finset.mem_range.mpr
    apply Nat.lt_succ_of_le
    change (Group.classCards hand classOf key).card ≤ min k (classSize key)
    apply le_min
    · rw [← handSize]
      exact Finset.card_le_card (Finset.filter_subset _ _)
    · rw [sizes key key.property]
      apply Finset.card_le_card
      intro card hcard
      have ⟨hhand, hkey⟩ := Group.mem_classCards.mp hcard
      exact Group.mem_classCards.mpr ⟨inDeck hhand, hkey⟩
  · rw [Group.countVector_sum keys classOf hand (fun card hcard => covered card (inDeck hcard)),
      handSize]

theorem groupedTotals_countVector (keys : Finset σ) (classOf : α → σ)
    (project : σ → Signature m) (flags : α → Signature m) (hand : Finset α)
    (covered : ∀ card ∈ hand, classOf card ∈ keys)
    (compatible : ∀ card ∈ hand, flags card = project (classOf card)) :
    groupedTotals keys project (Group.countVector keys classOf hand) =
      labeledTotals flags hand := by
  funext atom
  exact (Group.selectorCount_eq_sum keys classOf hand (fun card => flags card atom)
    (fun key => project key atom) covered (fun card h => congrFun (compatible card h) atom)).symm

/-- Each fiber has a single weight. Counting its members by a binomial
product therefore also counts their total weight. -/
theorem groupedVectorSum_sound (deck : Finset α) (keys : Finset σ) (classOf : α → σ)
    (classSize : σ → ℕ) (k : ℕ) (weight : (↥keys → ℕ) → ℕ)
    (covered : ∀ card ∈ deck, classOf card ∈ keys)
    (sizes : ∀ key ∈ keys, classSize key = (Group.classCards deck classOf key).card) :
    groupedVectorSum keys classSize k weight =
      ∑ hand ∈ deck.powersetCard k, weight (Group.countVector keys classOf hand) := by
  have maps : ∀ hand ∈ deck.powersetCard k,
      Group.countVector keys classOf hand ∈ vectors keys classSize k := by
    intro hand hh
    obtain ⟨hdeck, hsize⟩ := Finset.mem_powersetCard.mp hh
    exact countVector_mem_vectors deck hand keys classOf classSize k covered sizes hdeck hsize
  unfold groupedVectorSum
  rw [← Finset.sum_fiberwise_of_maps_to maps]
  apply Finset.sum_congr rfl
  intro x hx
  have hsum := (Finset.mem_filter.mp hx).2
  have fiberCard : (Group.fiber deck keys classOf k x).card =
      ∏ key : ↥keys, (classSize key).choose (x key) := by
    rw [Group.card_fiber_eq_prod deck keys classOf k x covered hsum]
    exact Finset.prod_congr rfl (fun key _ => by rw [sizes key key.property])
  rw [← fiberCard]
  symm
  apply Finset.sum_const_nat
  intro hand hh
  exact congrArg weight (Group.mem_fiber.mp hh).2.2

/-- Sum a function of the selector totals over the uniform physical draws. -/
theorem groupedWeightedSum_sound (deck : Finset α) (keys : Finset σ) (classOf : α → σ)
    (classSize : σ → ℕ) (project : σ → Signature m) (flags : α → Signature m)
    (k : ℕ) (weight : (Fin m → ℕ) → ℕ)
    (covered : ∀ card ∈ deck, classOf card ∈ keys)
    (sizes : ∀ key ∈ keys, classSize key = (Group.classCards deck classOf key).card)
    (compatible : ∀ card ∈ deck, flags card = project (classOf card)) :
    groupedWeightedSum keys classSize project k weight =
      ∑ hand ∈ deck.powersetCard k, weight (labeledTotals flags hand) := by
  rw [groupedWeightedSum, groupedVectorSum_sound deck keys classOf classSize k _ covered sizes]
  apply Finset.sum_congr rfl
  intro hand hh
  have sub := (Finset.mem_powersetCard.mp hh).1
  exact congrArg weight (groupedTotals_countVector keys classOf project flags hand
    (fun card hc => covered card (sub hc)) (fun card hc => compatible card (sub hc)))

/-- The grouped sum equals the number of admissible physical hands for any
predicate on selector totals. The proof counts the fibers of the count vector. -/
theorem groupedCount_sound (deck : Finset α) (keys : Finset σ) (classOf : α → σ)
    (classSize : σ → ℕ) (project : σ → Signature m) (flags : α → Signature m)
    (k : ℕ) (accept : (Fin m → ℕ) → Bool)
    (covered : ∀ card ∈ deck, classOf card ∈ keys)
    (sizes : ∀ key ∈ keys, classSize key = (Group.classCards deck classOf key).card)
    (compatible : ∀ card ∈ deck, flags card = project (classOf card)) :
    groupedCount keys classSize project k accept = labeledCount deck flags k accept := by
  have maps : (labeledHands deck flags k accept : Set (Finset α)).MapsTo
      (Group.countVector keys classOf)
      ((vectors keys classSize k).filter (fun x => accept (groupedTotals keys project x))) := by
    intro hand hhand
    obtain ⟨hsize, haccept⟩ := Finset.mem_filter.mp hhand
    obtain ⟨hdeck, hcard⟩ := Finset.mem_powersetCard.mp hsize
    apply Finset.mem_filter.mpr
    refine ⟨countVector_mem_vectors deck hand keys classOf classSize k covered sizes hdeck hcard, ?_⟩
    rw [groupedTotals_countVector keys classOf project flags hand
      (fun card hc => covered card (hdeck hc)) (fun card hc => compatible card (hdeck hc))]
    exact haccept
  unfold groupedCount labeledCount
  rw [Finset.card_eq_sum_card_fiberwise maps]
  apply Finset.sum_congr rfl
  intro x hx
  have ⟨hvector, hpass⟩ := Finset.mem_filter.mp hx
  have hsum : (∑ key : ↥keys, x key) = k := (Finset.mem_filter.mp hvector).2
  have fiberEq : (labeledHands deck flags k accept).filter
      (fun hand => Group.countVector keys classOf hand = x) = Group.fiber deck keys classOf k x := by
    ext hand
    simp only [labeledHands, Finset.mem_filter, Finset.mem_powersetCard, Group.mem_fiber]
    constructor
    · rintro ⟨⟨⟨hdeck, hcard⟩, _⟩, hcount⟩
      exact ⟨hdeck, hcard, hcount⟩
    · rintro ⟨hdeck, hcard, hcount⟩
      refine ⟨⟨⟨hdeck, hcard⟩, ?_⟩, hcount⟩
      rw [← groupedTotals_countVector keys classOf project flags hand
        (fun card hc => covered card (hdeck hc)) (fun card hc => compatible card (hdeck hc)),
        hcount]
      exact hpass
  rw [fiberEq, Group.card_fiber_eq_prod deck keys classOf k x covered hsum]
  apply Finset.prod_congr rfl
  intro key _
  rw [sizes key key.property]

end Proofs

/-- A grouping with the correct multiplicities and selector flags has the
labeled-hand semantics. -/
theorem runWithGrouping_eq_spec (req : Request m) (keys : Finset σ)
    (classOf : Physical.Label ℕ → σ) (classSize : σ → ℕ) (project : σ → Signature m)
    (covered : ∀ card ∈ req.deck, classOf card ∈ keys)
    (sizes : ∀ key ∈ keys, classSize key = (Group.classCards req.deck classOf key).card)
    (compatible : ∀ card ∈ req.deck, req.classOf card = project (classOf card)) :
    runWithGrouping req keys classSize project = spec req := by
  have countEq :
      groupedCount keys classSize project req.observation.size =
        labeledCount req.deck req.classOf req.observation.size := by
    funext accept
    exact groupedCount_sound req.deck keys classOf classSize project req.classOf
      req.observation.size accept covered sizes compatible
  simp only [runWithGrouping, spec, countEq, Finset.card_powersetCard, req.card_deck]

theorem run_eq_spec (req : Request m) : run req = spec req :=
  runWithGrouping_eq_spec req req.keys req.classOf req.classSize id req.cover
    (fun key _ => (req.card_class key).symm) (fun _ _ => rfl)

/-- Splitting classes while preserving selector flags and copy counts cannot
change a query's outcome, including either error result. -/
theorem refinement_invariant (req : Request m) (keys : Finset σ)
    (classOf : Physical.Label ℕ → σ) (classSize : σ → ℕ) (project : σ → Signature m)
    (covered : ∀ card ∈ req.deck, classOf card ∈ keys)
    (sizes : ∀ key ∈ keys, classSize key = (Group.classCards req.deck classOf key).card)
    (compatible : ∀ card ∈ req.deck, req.classOf card = project (classOf card)) :
    runWithGrouping req keys classSize project = run req :=
  (runWithGrouping_eq_spec req keys classOf classSize project covered sizes compatible).trans
    (run_eq_spec req).symm

theorem run_oversized (req : Request m) (hsize : req.size < req.observation.size) :
    run req = .oversizedDraw := by
  simp only [run, runWithGrouping, resultFromCounts, hsize, if_true]

/-- A valid custom draw divides the event count by the full sample size. -/
theorem run_draw_sound (req : Request m) (k : ℕ) (obs : req.observation = .draw k)
    (fits : k ≤ req.size) :
    run req = .ok ((labeledCount req.deck req.classOf k req.event.eval : ℚ) /
      (req.size.choose k : ℚ)) := by
  rw [run_eq_spec]
  simp [spec, resultFromCounts, obs, Observation.size, Observation.accepts, not_lt_of_ge fits]

/-- The unconditional seven-card query is the size-seven specialization. -/
theorem run_rawSeven_sound (req : Request m) (obs : req.observation = .rawSeven)
    (fits : 7 ≤ req.size) :
    run req = .ok ((labeledCount req.deck req.classOf 7 req.event.eval : ℚ) /
      (req.size.choose 7 : ℚ)) := by
  rw [run_eq_spec]
  simp [spec, resultFromCounts, obs, Observation.size, Observation.accepts, not_lt_of_ge fits]

/-- The numerator counts hands satisfying the event and the keep condition.
The denominator counts all hands satisfying the keep condition. -/
theorem run_keptSeven_sound (req : Request m) (basic : Fin m)
    (obs : req.observation = .keptSeven basic) (fits : 7 ≤ req.size) :
    run req =
      let accepts := (Observation.keptSeven basic).accepts
      let keep := labeledCount req.deck req.classOf 7 accepts
      if keep = 0 then .zeroKeptMass
      else .ok ((labeledCount req.deck req.classOf 7
        (fun totals => accepts totals && req.event.eval totals) : ℚ) / keep) := by
  rw [run_eq_spec]
  simp [spec, resultFromCounts, obs, Observation.size, not_lt_of_ge fits]

/-- The zero-mass result occurs exactly when a valid kept-seven request has
no labeled hand accepted by its Basic selector. -/
theorem run_zeroKeptMass_iff (req : Request m) :
    run req = .zeroKeptMass ↔
      7 ≤ req.size ∧ ∃ basic : Fin m, req.observation = .keptSeven basic ∧
        labeledCount req.deck req.classOf 7 (Observation.keptSeven basic).accepts = 0 := by
  cases obs : req.observation with
  | rawSeven =>
    by_cases fits : 7 ≤ req.size
    · simp [run_rawSeven_sound req obs fits]
    · have over : req.size < req.observation.size := by
        simpa [obs, Observation.size] using Nat.lt_of_not_ge fits
      simp [run_oversized req over]
  | draw k =>
    by_cases fits : k ≤ req.size
    · simp [run_draw_sound req k obs fits]
    · have over : req.size < req.observation.size := by
        simpa [obs, Observation.size] using Nat.lt_of_not_ge fits
      simp [run_oversized req over]
  | keptSeven basic =>
    by_cases fits : 7 ≤ req.size
    · rw [run_keptSeven_sound req basic obs fits]
      dsimp
      by_cases empty : labeledCount req.deck req.classOf 7 (Observation.keptSeven basic).accepts = 0
      · simp [fits, empty]
      · simp [fits, empty]
    · have over : req.size < req.observation.size := by
        simpa [obs, Observation.size] using Nat.lt_of_not_ge fits
      simp [run_oversized req over, fits]

end Pokemon.Eval
