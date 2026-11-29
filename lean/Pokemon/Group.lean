import Mathlib.Data.Finset.Powerset
import Mathlib.Data.Fintype.BigOperators

namespace Pokemon.Group

open scoped BigOperators

variable {α σ : Type*} [DecidableEq σ]

/-- The physical cards with a given class tag. Cards remain distinct even
when their tags coincide. -/
def classCards (deck : Finset α) (classOf : α → σ) (key : σ) : Finset α :=
  deck.filter (fun a => classOf a = key)

@[simp] theorem mem_classCards {deck : Finset α} {classOf : α → σ} {key : σ} {a : α} :
    a ∈ classCards deck classOf key ↔ a ∈ deck ∧ classOf a = key :=
  Finset.mem_filter

/-- Forget the identities within each class, retaining its multiplicity. -/
def countVector (keys : Finset σ) (classOf : α → σ) (hand : Finset α) : ↥keys → ℕ :=
  fun i => (classCards hand classOf i).card

/-- Physical `k`-card hands that project to one fixed class count vector. -/
def fiber (deck : Finset α) (keys : Finset σ) (classOf : α → σ) (k : ℕ)
    (x : ↥keys → ℕ) : Finset (Finset α) :=
  (deck.powersetCard k).filter (fun hand => countVector keys classOf hand = x)

@[simp] theorem mem_fiber {deck : Finset α} {keys : Finset σ} {classOf : α → σ} {k : ℕ}
    {x : ↥keys → ℕ} {hand : Finset α} :
    hand ∈ fiber deck keys classOf k x ↔
      hand ⊆ deck ∧ hand.card = k ∧ countVector keys classOf hand = x := by
  simp [fiber, and_assoc]

variable [DecidableEq α]

private def assemble (keys : Finset σ) (parts : ↥keys → Finset α) : Finset α :=
  Finset.univ.biUnion parts

private theorem assemble_classCards (keys : Finset σ) (classOf : α → σ) (hand : Finset α)
    (covered : ∀ a ∈ hand, classOf a ∈ keys) :
    assemble keys (fun i => classCards hand classOf i) = hand := by
  ext a
  constructor
  · intro ha
    obtain ⟨i, _, hi⟩ := Finset.mem_biUnion.mp ha
    exact (mem_classCards.mp hi).1
  · intro ha
    let i : ↥keys := ⟨classOf a, covered a ha⟩
    exact Finset.mem_biUnion.mpr ⟨i, Finset.mem_univ i, mem_classCards.mpr ⟨ha, rfl⟩⟩

private theorem classCards_assemble {deck : Finset α} {keys : Finset σ} {classOf : α → σ}
    {parts : ↥keys → Finset α} (partSubset : ∀ i, parts i ⊆ classCards deck classOf i)
    (i : ↥keys) : classCards (assemble keys parts) classOf i = parts i := by
  ext a
  constructor
  · intro ha
    obtain ⟨hUnion, hKey⟩ := mem_classCards.mp ha
    obtain ⟨j, _, hj⟩ := Finset.mem_biUnion.mp hUnion
    have same : j = i := Subtype.ext ((mem_classCards.mp (partSubset j hj)).2.symm.trans hKey)
    exact same ▸ hj
  · intro ha
    exact mem_classCards.mpr
      ⟨Finset.mem_biUnion.mpr ⟨i, Finset.mem_univ i, ha⟩, (mem_classCards.mp (partSubset i ha)).2⟩

private theorem assemble_card {deck : Finset α} {keys : Finset σ} {classOf : α → σ}
    {parts : ↥keys → Finset α} (partSubset : ∀ i, parts i ⊆ classCards deck classOf i) :
    (assemble keys parts).card = ∑ i, (parts i).card := by
  apply Finset.card_biUnion
  intro i _ j _ different
  apply Finset.disjoint_left.mpr
  intro a hi hj
  have hKeyI := (mem_classCards.mp (partSubset i hi)).2
  have hKeyJ := (mem_classCards.mp (partSubset j hj)).2
  exact different (Subtype.ext (hKeyI.symm.trans hKeyJ))

private def choices (deck : Finset α) (keys : Finset σ) (classOf : α → σ)
    (x : ↥keys → ℕ) : Finset (↥keys → Finset α) :=
  Fintype.piFinset (fun i => (classCards deck classOf i).powersetCard (x i))

omit [DecidableEq α] in
private theorem mem_choices {deck : Finset α} {keys : Finset σ} {classOf : α → σ}
    {x : ↥keys → ℕ} {parts : ↥keys → Finset α} :
    parts ∈ choices deck keys classOf x ↔
      ∀ i, parts i ⊆ classCards deck classOf i ∧ (parts i).card = x i := by
  simp [choices, Fintype.mem_piFinset]

/-- Counting by classes preserves the exact number of labeled hands. Taking
the class pieces of a hand and unioning those pieces are inverse maps. -/
theorem card_fiber_eq_prod (deck : Finset α) (keys : Finset σ) (classOf : α → σ) (k : ℕ)
    (x : ↥keys → ℕ) (covered : ∀ a ∈ deck, classOf a ∈ keys) (hsum : (∑ i, x i) = k) :
    (fiber deck keys classOf k x).card =
      ∏ i : ↥keys, ((classCards deck classOf i).card).choose (x i) := by
  calc
    (fiber deck keys classOf k x).card = (choices deck keys classOf x).card := by
      apply Finset.card_nbij' (fun hand (i : ↥keys) => classCards hand classOf i) (assemble keys)
      · intro hand hh
        obtain ⟨inDeck, _, hVector⟩ := mem_fiber.mp hh
        apply mem_choices.mpr
        intro i
        refine ⟨?_, congrFun hVector i⟩
        intro a ha
        obtain ⟨inHand, hKey⟩ := mem_classCards.mp ha
        exact mem_classCards.mpr ⟨inDeck inHand, hKey⟩
      · intro parts hp
        have pieces := mem_choices.mp hp
        have partSubset (i : ↥keys) := (pieces i).1
        apply mem_fiber.mpr
        refine ⟨?_, ?_, ?_⟩
        · intro a ha
          obtain ⟨i, _, hi⟩ := Finset.mem_biUnion.mp ha
          exact (mem_classCards.mp (partSubset i hi)).1
        · rw [assemble_card partSubset, ← hsum]
          exact Finset.sum_congr rfl (fun i _ => (pieces i).2)
        · funext i
          change (classCards (assemble keys parts) classOf i).card = x i
          rw [classCards_assemble partSubset i]
          exact (pieces i).2
      · intro hand hh
        exact assemble_classCards keys classOf hand (fun a ha => covered a ((mem_fiber.mp hh).1 ha))
      · intro parts hp
        funext i
        exact classCards_assemble (fun j => (mem_choices.mp hp j).1) i
    _ = _ := by simp [choices]

/-- If every card's class is represented, class counts recover the hand size. -/
theorem countVector_sum (keys : Finset σ) (classOf : α → σ) (hand : Finset α)
    (covered : ∀ a ∈ hand, classOf a ∈ keys) :
    (∑ i, countVector keys classOf hand i) = hand.card := by
  have counted := assemble_card (deck := hand) (classOf := classOf)
    (parts := fun (i : ↥keys) => classCards hand classOf i) (fun _ => Finset.Subset.rfl)
  rw [assemble_classCards keys classOf hand covered] at counted
  exact counted.symm

/-- A Boolean selector constant within each represented class counts exactly
the cards in the classes whose tags it accepts. -/
theorem selectorCount_eq_sum (keys : Finset σ) (classOf : α → σ) (hand : Finset α)
    (selector : α → Bool) (classSelector : σ → Bool)
    (covered : ∀ a ∈ hand, classOf a ∈ keys)
    (compatible : ∀ a ∈ hand, selector a = classSelector (classOf a)) :
    (hand.filter (fun a => selector a = true)).card =
      ∑ i : ↥keys, if classSelector i then countVector keys classOf hand i else 0 := by
  let selected := hand.filter (fun a => selector a = true)
  have selectedCoverage (a : α) (ha : a ∈ selected) := covered a (Finset.mem_filter.mp ha).1
  rw [← countVector_sum keys classOf selected selectedCoverage]
  apply Finset.sum_congr rfl
  intro i _
  have selectedClass : classCards selected classOf i =
      if classSelector i = true then classCards hand classOf i else ∅ := by
    ext a
    by_cases chosen : classSelector i = true
    · rw [if_pos chosen]
      simp only [mem_classCards, selected, Finset.mem_filter]
      constructor
      · rintro ⟨⟨ha, _⟩, hKey⟩
        exact ⟨ha, hKey⟩
      · rintro ⟨ha, hKey⟩
        exact ⟨⟨ha, by rw [compatible a ha, hKey, chosen]⟩, hKey⟩
    · rw [if_neg chosen]
      simp only [mem_classCards, selected, Finset.mem_filter, Finset.notMem_empty, iff_false]
      rintro ⟨⟨ha, pass⟩, hKey⟩
      exact chosen ((hKey ▸ compatible a ha).symm.trans pass)
  by_cases chosen : classSelector i = true <;> simp [countVector, selectedClass, chosen]

end Pokemon.Group
