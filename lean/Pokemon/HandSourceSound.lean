import Pokemon.EvalInput

/-! Interpret the player's decoded event before selector resolution or
lowering of its n-ary operators. The physical experiment looks up each copy's
catalog entry and evaluates the original operands on the same hand. -/

namespace Pokemon.EvalInput

open Pokemon.Eval

namespace HandSource

/-- Read supplied catalog fields directly for name and category filters.
Other filters use the supplied printing memberships. -/
def Filter.count (catalog : Catalog) (hand : Resolved.Hand) : Filter → ℕ
  | .catalog s => (hand.filter fun c => s.Describes ((catalog[c.1]?.map Prod.snd).getD default)).card
  | .rows _ members => (hand.filter fun c => c.1 ∈ members.toList).card

private theorem Filter.resolve_count (req : Request m) (catalog : Catalog)
    (hand : Resolved.Hand) (valid : hand ⊆ req.deck) (s : Filter) :
    (s.resolve req catalog).count hand = s.count catalog hand := by
  cases s with
  | catalog selector =>
    exact congrArg Finset.card
      (selector.filter_hand_eq req.printings req.quantity
        (fun i => (catalog[i]?.map Prod.snd).getD default) hand valid)
  | rows label members => simp [Filter.resolve, Resolved.Selector.count, Filter.count]

/-- Direct meaning of the decoded, substituted DSL tree. Each conjunction
requires every operand and each disjunction accepts any operand. -/
def SyntaxTree.holds (catalog : Catalog) (hand : Resolved.Hand) : SyntaxTree → Bool
  | .truth => true
  | .falsity => false
  | .inHand s => decide (0 < s.count catalog hand)
  | .atLeast k s => decide (k ≤ s.count catalog hand)
  | .atMost k s => decide (s.count catalog hand ≤ k)
  | .exactly k s => decide (s.count catalog hand = k)
  | .allOf args => (args.map (holds catalog hand)).all id
  | .anyOf args => (args.map (holds catalog hand)).any id
  | .not arg => !arg.holds catalog hand

/-- Resolution preserves the truth of the original operator tree and its
catalog filters on every physical hand that the deck can supply. -/
theorem SyntaxTree.resolve_holds (req : Request m) (catalog : Catalog)
    (hand : Resolved.Hand) (valid : hand ⊆ req.deck) (tree : SyntaxTree) :
    (tree.resolve req catalog).holds hand = tree.holds catalog hand := by
  induction tree using SyntaxTree.resolve.induct with
  | case1 | case2 => simp only [resolve, holds, Resolved.HandEvent.holds]
  | case3 s | case4 _ s | case5 _ s | case6 _ s =>
    simp only [resolve, holds, Resolved.HandEvent.holds, Filter.resolve_count req catalog hand valid]
  | case7 args ih =>
    simp only [resolve, holds, Resolved.HandEvent.holds_allOf, List.all_map]
    apply Bool.eq_iff_iff.mpr
    simp only [List.all_eq_true, Function.comp_apply, id_eq]
    exact forall_congr' fun x => forall_congr' fun hx => by rw [ih x hx]
  | case8 args ih =>
    simp only [resolve, holds, Resolved.HandEvent.holds_anyOf, List.any_map]
    apply Bool.eq_iff_iff.mpr
    simp only [List.any_eq_true, Function.comp_apply, id_eq]
    exact exists_congr fun x => and_congr_right fun hx => by rw [ih x hx]
  | case9 arg ih => simp only [resolve, holds, Resolved.HandEvent.holds, ih]

end HandSource

/-- The checker dispatches a validated draw to the exact uniform fraction of
physical hands satisfying the decoded n-ary event on the supplied catalog. -/
theorem WorkspaceRequest.evaluate_catalogDraw_sound (atoms : Array String) (rows : PrintingRows)
    (k : ℕ) (event : Event atoms.size)
    (source : (WorkspaceQuery.opening (.draw k) event).Source atoms rows) :
    let decoded : WorkspaceRequest := ⟨atoms, rows, .opening (.draw k) event, source⟩
    k ≤ decoded.request.size →
      decoded.evaluate = .ok (((decoded.request.deck.powersetCard k).filter
        (fun hand => source.tree.holds source.catalog hand)).card /
        ((decoded.request.deck.powersetCard k).card : ℚ)) := by
  intro decoded fits
  rw [decoded.evaluate_sourceDraw_sound k event (source.tree.resolve decoded.request source.catalog)
    rfl rfl fits]
  have same := Finset.filter_congr (s := decoded.request.deck.powersetCard k)
    (p := fun hand => (source.tree.resolve decoded.request source.catalog).holds hand)
    (q := fun hand => source.tree.holds source.catalog hand) (fun hand hh => by
      rw [source.tree.resolve_holds decoded.request source.catalog hand (Finset.mem_powersetCard.mp hh).1])
  rw [same]

end Pokemon.EvalInput
