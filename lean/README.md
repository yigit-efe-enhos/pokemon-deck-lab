# Lean formalization

This project models the Pokémon deck DSL as of `9906f5a`. It uses Lean 4.33.0 and mathlib v4.33.0, pinned by [lean-toolchain](lean-toolchain) and [lake-manifest.json](lake-manifest.json).

Run these commands from the repository root with elan installed. [elan](https://github.com/leanprover/elan)

```sh
cd lean
lake exe cache get
lake build
```

The cache command fetches prebuilt mathlib artifacts on a fresh checkout. `lake build` checks the `Pokemon` library and the Riley examples.

## Deck safety

[Deck.lean](Pokemon/Deck.lean) uses finite printing and canonical-name IDs. A catalog supplies the name, eligibility, Basic Pokémon flag, Basic Energy flag, and ACE SPEC and Radiant tags for each printing. A quantity of zero represents a missing row.

- `add_preserves`, `remove_preserves`, and `copy_preserves` state that a successful edit starting from a safe inventory preserves the size bound, eligibility of held printings, the canonical-name copy limits, and the per-tag limits. The model defines success through the individual guards and the quantity update. It defines safety independently on the resulting inventory.
- `reachable_finalize` states that if a state is reached from the empty draft by these operations and finalization succeeds, the resulting final deck has exactly 60 cards, at least one Basic Pokémon, only eligible printings, at most four copies per non-Basic-Energy name, and at most one ACE SPEC and one Radiant Pokémon. Basic Energy is bounded by the 60-card size limit. `reachable_final` gives the same properties for any reachable state with final status.

The catalog coherence assumption is that all **eligible** printings sharing a canonical name agree on Basic Energy status and each restriction tag. The add guard in [src/deck.rkt](../src/deck.rkt) checks the incoming printing's cap and tags using shared-name counts. The model likewise works with already-resolved printing IDs and a fixed catalog. The Racket finalizer checks size, a positive Basic count, and eligibility, and it relies on draft construction for the other copy limits. The theorem has the corresponding reachability hypothesis.

## Opening odds

[Physical.lean](Pokemon/Physical.lean) proves that quantity `q` contributes `q` distinct labels `(printing, copyIndex)`, and a printing filter counts the sum of those quantities. [Opening.lean](Pokemon/Opening.lean) counts all size-`k` subsets of the labeled deck, with each subset equally likely. The target and Basic copies are subsets of the deck. Write `N` for the deck size, `A` for the target count, `B` for the Basic count, and `C(n,k)` for a binomial coefficient.

- `card_hitHands` and `rawProb_one_sub` prove that the number of hands hitting at least one target is `C(N,k) − C(N−A,k)`. For `k ≤ N`, dividing by the total gives `1 − C(N−A,k)/C(N,k)`.
- `keptProb_subset_formula` proves that when every target copy is Basic, the kept odds are `[C(N,k) − C(N−A,k)] / [C(N,k) − C(N−B,k)]`.
- `keptProb_disjoint_formula` proves that when target and Basic copies are disjoint, the kept numerator is `C(N,k) − C(N−A,k) − C(N−B,k) + C(N−A−B,k)`, with the same denominator. `card_jointHands_cast` proves the underlying inclusion–exclusion count before imposing disjointness.
- `keptProb_none_formula` proves that the result is `none` exactly when the kept denominator is zero. [DeckOpening.lean](Pokemon/DeckOpening.lean) connects the labels to a checker's inventory and proves that its finalized decks always have a defined kept-seven probability.

These are the single-target formulas used in [src/prob.rkt](../src/prob.rkt), with `k = 7` for the REPL's opening-hand observations. The grouped evaluator in [src/expr.rkt](../src/expr.rkt) is a later proof obligation. Catalog classification, reference resolution, and the implementation correspondence are outside the Lean model's proofs.

[Riley.lean](Pokemon/Riley.lean) transcribes the 24 exact printings in [data/riley.txt](../data/riley.txt) and their Basic tags. Lean checks distinct printing IDs, 60 labels, 11 Basics, two Budew, and four Lillie's Determination, then derives all four fractions from the general theorems.

| At least one copy | Raw seven | Kept seven |
| --- | --- | --- |
| Budew | `196/885` | `80997/284381` |
| Lillie's Determination | `38962/97527` | `861883/2275048` |
