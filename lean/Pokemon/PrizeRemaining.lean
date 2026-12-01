import Pokemon.Eval

/-! Resolve the remaining class sizes after a first grouped draw and count
accepted second draws from the complement of the corresponding physical hand. -/

namespace Pokemon.Prize

open Pokemon.Eval

variable {m : ℕ}

/-- Subtract the first draw from each occupied class. -/
def remainingSize (req : Request m) (x : ↥req.keys → ℕ) (key : Signature m) : ℕ :=
  if h : key ∈ req.keys then req.classSize key - x ⟨key, h⟩ else 0

/-- Removing exactly the held labels leaves the class sizes used by the second
grouped draw. This holds for any predicate on its selector totals. -/
theorem groupedCount_remaining (req : Request m) (hand : Finset (Physical.Label ℕ))
    (sub : hand ⊆ req.deck) (p : ℕ) (accept : (Fin m → ℕ) → Bool) :
    groupedCount req.keys (remainingSize req (Group.countVector req.keys req.classOf hand)) id
      p accept = labeledCount (req.deck \ hand) req.classOf p accept := by
  apply groupedCount_sound _ _ req.classOf _ _ _ _ _
  · exact fun card hc => req.cover card (Finset.mem_sdiff.mp hc).1
  · intro key hk
    have classes : Group.classCards (req.deck \ hand) req.classOf key =
        Group.classCards req.deck req.classOf key \ Group.classCards hand req.classOf key := by
      ext card
      simp only [Group.mem_classCards, Finset.mem_sdiff]
      tauto
    have within : Group.classCards hand req.classOf key ⊆ Group.classCards req.deck req.classOf key :=
      Finset.filter_subset_filter _ sub
    rw [remainingSize, dif_pos hk, Group.countVector, classes, Finset.card_sdiff_of_subset within,
      ← req.card_class key]
    rfl
  · exact fun _ _ => rfl

end Pokemon.Prize
