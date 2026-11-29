import Mathlib.Data.Finset.Powerset
import Mathlib.Algebra.Order.Field.Rat
import Mathlib.Tactic.Linarith
import Mathlib.Tactic.Tauto

/-!
# Opening hands under uniform sampling without replacement

A deck is a finite set of distinguishable physical copies. Its possible unordered
hands are equally likely, and each must be counted once. A kept hand contains at
least one member of the set of Basic copies. These definitions model the
one-filter opening counts in `src/prob.rkt`, independently of the class-based
enumerator in `src/expr.rkt`.
-/

namespace Pokemon.Opening

variable {α : Type*} [DecidableEq α]

/-- All hands of size `k` drawn from the labeled deck. -/
def hands (deck : Finset α) (k : ℕ) : Finset (Finset α) :=
  deck.powersetCard k

/-- The hands after excluding every labeled target copy from the deck. -/
def missHands (deck target : Finset α) (k : ℕ) : Finset (Finset α) :=
  (deck \ target).powersetCard k

/-- The hands that contain one or more of the target's physical copies. -/
def hitHands (deck target : Finset α) (k : ℕ) : Finset (Finset α) :=
  hands deck k \ missHands deck target k

/-- The hands that both contain a target and meet the Basic requirement. -/
def jointHands (deck target basics : Finset α) (k : ℕ) : Finset (Finset α) :=
  hitHands deck target k ∩ hitHands deck basics k

/-- Raw probability as a ratio of counts on the uniform finite sample space. -/
def rawProb (deck target : Finset α) (k : ℕ) : ℚ :=
  (hitHands deck target k).card / ((hands deck k).card : ℚ)

/-- Conditional probability is undefined if no hand meets the keep condition. -/
def keptProb (deck target basics : Finset α) (k : ℕ) : Option ℚ :=
  if (hitHands deck basics k).card = 0 then none
  else some ((jointHands deck target basics k).card / ((hitHands deck basics k).card : ℚ))

variable {deck target basics : Finset α} {k : ℕ}

omit [DecidableEq α] in
@[simp] theorem card_hands : (hands deck k).card = deck.card.choose k :=
  Finset.card_powersetCard _ _

private theorem mem_missHands_iff {hand : Finset α} :
    hand ∈ missHands deck target k ↔ hand ⊆ deck ∧ hand.card = k ∧ Disjoint hand target := by
  rw [missHands, Finset.mem_powersetCard]
  constructor
  · rintro ⟨hsub, hcard⟩
    refine ⟨fun _ ha => (Finset.mem_sdiff.mp (hsub ha)).1, hcard, Finset.disjoint_left.mpr ?_⟩
    exact fun _ ha => (Finset.mem_sdiff.mp (hsub ha)).2
  · rintro ⟨hsub, hcard, hdisj⟩
    exact ⟨fun _ ha => Finset.mem_sdiff.mpr ⟨hsub ha, Finset.disjoint_left.mp hdisj ha⟩, hcard⟩

/-- Membership in the count for a target means at least one target label is held. -/
theorem mem_hitHands_iff {hand : Finset α} :
    hand ∈ hitHands deck target k ↔
      hand ⊆ deck ∧ hand.card = k ∧ ∃ a, a ∈ hand ∧ a ∈ target := by
  rw [hitHands, Finset.mem_sdiff, hands, Finset.mem_powersetCard, mem_missHands_iff]
  classical
  constructor
  · rintro ⟨⟨hsub, hsize⟩, hmiss⟩
    refine ⟨hsub, hsize, ?_⟩
    by_contra h
    apply hmiss
    refine ⟨hsub, hsize, Finset.disjoint_left.mpr ?_⟩
    intro a ha ht
    exact h ⟨a, ha, ht⟩
  · rintro ⟨hsub, hsize, a, ha, ht⟩
    exact ⟨⟨hsub, hsize⟩, fun hmiss => Finset.disjoint_left.mp hmiss.2.2 ha ht⟩

private theorem missHands_subset (deck target : Finset α) (k : ℕ) :
    missHands deck target k ⊆ hands deck k := by
  intro hand hh
  obtain ⟨hsub, hcard, _⟩ := mem_missHands_iff.mp hh
  exact Finset.mem_powersetCard.mpr ⟨hsub, hcard⟩

theorem card_missHands (ht : target ⊆ deck) :
    (missHands deck target k).card = (deck.card - target.card).choose k := by
  rw [missHands, Finset.card_powersetCard, Finset.card_sdiff_of_subset ht]

theorem card_hitHands (ht : target ⊆ deck) :
    (hitHands deck target k).card = deck.card.choose k - (deck.card - target.card).choose k := by
  rw [hitHands, Finset.card_sdiff_of_subset (missHands_subset deck target k), card_hands, card_missHands ht]

theorem card_hitHands_cast (ht : target ⊆ deck) :
    ((hitHands deck target k).card : ℚ) =
      (deck.card.choose k : ℚ) - ((deck.card - target.card).choose k : ℚ) := by
  have h := Finset.card_le_card (missHands_subset deck target k)
  rw [card_missHands ht, card_hands] at h
  rw [card_hitHands ht, Nat.cast_sub h]

/-- Uniform raw-hand access depends only on the deck size, target count and hand size. -/
theorem rawProb_formula (ht : target ⊆ deck) :
    rawProb deck target k =
      ((deck.card.choose k : ℚ) - ((deck.card - target.card).choose k : ℚ)) /
        (deck.card.choose k : ℚ) := by
  rw [rawProb, card_hitHands_cast ht, card_hands]

/-- The equivalent complement form on a nonempty raw sample space. -/
theorem rawProb_one_sub (ht : target ⊆ deck) (hk : k ≤ deck.card) :
    rawProb deck target k =
      1 - ((deck.card - target.card).choose k : ℚ) / (deck.card.choose k : ℚ) := by
  have hn : (deck.card.choose k : ℚ) ≠ 0 := by exact_mod_cast (Nat.choose_pos hk).ne'
  rw [rawProb_formula ht, sub_div, div_self hn]

theorem keptProb_eq_none_iff :
    keptProb deck target basics k = none ↔ (hitHands deck basics k).card = 0 := by
  unfold keptProb
  split <;> simp_all

private theorem keepCount_eq_zero (hb : basics ⊆ deck) :
    (hitHands deck basics k).card = 0 ↔ deck.card.choose k = (deck.card - basics.card).choose k := by
  have h := Finset.card_le_card (missHands_subset deck basics k)
  rw [card_missHands hb, card_hands] at h
  rw [card_hitHands hb, Nat.sub_eq_zero_iff_le]
  exact ⟨fun h' => Nat.le_antisymm h' h, fun h' => h'.le⟩

/-- The keep condition has no mass exactly when all candidate hands miss Basics. -/
theorem keptProb_none_formula (hb : basics ⊆ deck) :
    keptProb deck target basics k = none ↔ deck.card.choose k = (deck.card - basics.card).choose k :=
  keptProb_eq_none_iff.trans (keepCount_eq_zero hb)

/-- A positive hand size and at least one Basic give positive keep mass. -/
theorem keptProb_ne_none_of_basic (hb : basics ⊆ deck) (hbasic : basics.Nonempty)
    (hk : 0 < k) (hsize : k ≤ deck.card) :
    keptProb deck target basics k ≠ none := by
  intro hnone
  obtain ⟨basic, hbmem⟩ := hbasic
  have hmem := hb hbmem
  have hcapacity : k - 1 ≤ (deck.erase basic).card := by
    rw [Finset.card_erase_of_mem hmem]
    omega
  obtain ⟨rest, hrest, hcard⟩ := Finset.exists_subset_card_eq hcapacity
  have hnot : basic ∉ rest := by
    intro h
    exact (Finset.mem_erase.mp (hrest h)).1 rfl
  have hsubset : insert basic rest ⊆ deck := by
    intro card h
    rcases Finset.mem_insert.mp h with rfl | hrestmem
    · exact hmem
    · exact (Finset.mem_erase.mp (hrest hrestmem)).2
  have hcount : (insert basic rest).card = k := by
    rw [Finset.card_insert_of_notMem hnot, hcard]
    omega
  have hkept : insert basic rest ∈ hitHands deck basics k :=
    mem_hitHands_iff.mpr ⟨hsubset, hcount, basic, Finset.mem_insert_self _ _, hbmem⟩
  have hpositive := (Finset.card_pos.mpr ⟨_, hkept⟩)
  exact hpositive.ne' (keptProb_eq_none_iff.mp hnone)

private theorem hitHands_mono (ht : target ⊆ basics) :
    hitHands deck target k ⊆ hitHands deck basics k := by
  intro hand hh
  obtain ⟨hsub, hsize, a, hhand, htarget⟩ := mem_hitHands_iff.mp hh
  exact mem_hitHands_iff.mpr ⟨hsub, hsize, a, hhand, ht htarget⟩

/-- A target that is itself Basic already meets the keep condition. -/
theorem keptProb_subset_formula (hb : basics ⊆ deck) (ht : target ⊆ basics) :
    keptProb deck target basics k =
      if deck.card.choose k = (deck.card - basics.card).choose k then none
      else some (((deck.card.choose k : ℚ) - ((deck.card - target.card).choose k : ℚ)) /
        ((deck.card.choose k : ℚ) - ((deck.card - basics.card).choose k : ℚ))) := by
  simp only [keptProb, keepCount_eq_zero hb, jointHands, Finset.inter_eq_left.mpr (hitHands_mono ht),
    card_hitHands_cast (ht.trans hb), card_hitHands_cast hb]

private theorem missHands_inter :
    missHands deck target k ∩ missHands deck basics k = missHands deck (target ∪ basics) k := by
  ext hand
  simp only [Finset.mem_inter, mem_missHands_iff, Finset.disjoint_union_right]
  tauto

private theorem jointHands_eq_sdiff :
    jointHands deck target basics k = hands deck k \ (missHands deck target k ∪ missHands deck basics k) := by
  ext hand
  simp only [jointHands, hitHands, Finset.mem_inter, Finset.mem_sdiff, Finset.mem_union]
  tauto

/-- Inclusion-exclusion on the two absence events, before making them disjoint. -/
theorem card_jointHands_cast (ht : target ⊆ deck) (hb : basics ⊆ deck) :
    ((jointHands deck target basics k).card : ℚ) =
      (deck.card.choose k : ℚ) - ((deck.card - target.card).choose k : ℚ) -
        ((deck.card - basics.card).choose k : ℚ) +
        ((deck.card - (target ∪ basics).card).choose k : ℚ) := by
  have hsub : missHands deck target k ∪ missHands deck basics k ⊆ hands deck k :=
    Finset.union_subset (missHands_subset _ _ _) (missHands_subset _ _ _)
  have hu := Finset.card_union_add_card_inter (missHands deck target k) (missHands deck basics k)
  have hq :
      (((missHands deck target k ∪ missHands deck basics k).card : ℚ) +
        ((missHands deck target k ∩ missHands deck basics k).card : ℚ)) =
        ((missHands deck target k).card : ℚ) + ((missHands deck basics k).card : ℚ) := by
    exact_mod_cast hu
  rw [missHands_inter, card_missHands (Finset.union_subset ht hb),
    card_missHands ht, card_missHands hb] at hq
  rw [jointHands_eq_sdiff, Finset.card_sdiff_of_subset hsub, Nat.cast_sub (Finset.card_le_card hsub), card_hands]
  linarith

/-- A non-Basic target requires both an occurrence of the target and a Basic. -/
theorem keptProb_disjoint_formula (ht : target ⊆ deck) (hb : basics ⊆ deck)
    (hd : Disjoint target basics) :
    keptProb deck target basics k =
      if deck.card.choose k = (deck.card - basics.card).choose k then none
      else some (((deck.card.choose k : ℚ) - ((deck.card - target.card).choose k : ℚ) -
        ((deck.card - basics.card).choose k : ℚ) +
        ((deck.card - (target.card + basics.card)).choose k : ℚ)) /
        ((deck.card.choose k : ℚ) - ((deck.card - basics.card).choose k : ℚ))) := by
  simp only [keptProb, keepCount_eq_zero hb, card_jointHands_cast ht hb,
    Finset.card_union_of_disjoint hd, card_hitHands_cast hb]

end Pokemon.Opening
