# Lean formalization

The deck model follows the Pokémon deck DSL at `9906f5a`. The opening evaluator uses `src/expr.rkt` at `a80c072` as its reference. This project uses Lean 4.33.0 and mathlib v4.33.0, pinned by [lean-toolchain](lean-toolchain) and [lake-manifest.json](lake-manifest.json).

Run these commands from the repository root with elan installed. [elan](https://github.com/leanprover/elan)

```sh
cd lean
lake exe cache get
lake build
```

The cache command fetches prebuilt mathlib artifacts on a fresh checkout. `lake build` checks the `Pokemon` library and the exact regression theorems and builds the `opening-eval` executable.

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

These are the single-target formulas used in [src/prob.rkt](../src/prob.rkt), with `k = 7` for the REPL's opening-hand observations.

[Riley.lean](Pokemon/Riley.lean) transcribes the 24 exact printings in [data/riley.txt](../data/riley.txt) and their Basic tags. Lean checks distinct printing IDs, 60 labels, 11 Basics, two Budew, and four Lillie's Determination, then derives all four fractions from the general theorems.

| At least one copy | Raw seven | Kept seven |
| --- | --- | --- |
| Budew | `196/885` | `80997/284381` |
| Lillie's Determination | `38962/97527` | `861883/2275048` |

## Grouped opening evaluator

The grouped evaluator takes a finite set of distinct printing IDs, a natural quantity and a Boolean flag per selector for each printing, an event tree over those selector columns, and an observation. Every unordered size-`k` subset of the labeled physical cards has equal probability. A kept seven conditions on at least one copy matching the supplied Basic selector. Events read hand contents through selector counts. Card order, intervening draws, and other game actions are outside this model. [Request.lean](Pokemon/Request.lean)

- `Group.card_fiber_eq_prod` proves that, for a class-count vector whose entries sum to `k`, the number of physical size-`k` hands with that vector equals the product of the binomial counts for the represented classes. Intersecting a hand with each class and unioning the disjoint pieces give inverse maps. `countVector_sum` recovers hand size. `selectorCount_eq_sum` recovers a selector count by summing all matching classes, so a card can count towards several selectors. [Group.lean](Pokemon/Group.lean)
- `Eval.run_eq_spec` connects the executable `Eval.run` to `Eval.spec`, which filters the actual finite set of distinguishable physical hands. The executable sums printing quantities by occupied signature and sums the binomial products over feasible count vectors. `Request.card_class` proves that the sum of quantities equals the number of labels in a class. The observations are `raw_seven`, `draw(K)`, and `kept_seven`. Events support true, false, occurrence, at least, at most, exactly, and Boolean conjunction, disjunction, and negation. [Eval.lean](Pokemon/Eval.lean) · [Request.lean](Pokemon/Request.lean)
- `refinement_invariant` proves that any partition refining the full signatures preserves the result. Every card must have a represented class with the correct size, and all its flags must equal that class's projected flags, including the Basic flag in kept queries. Refinement is sufficient for every event. A particular event can be insensitive to a distinction that a coarser grouping discards. [Eval.lean](Pokemon/Eval.lean)
- An oversized draw returns `oversizedDraw`. By `run_zeroKeptMass_iff`, a feasible kept query returns `zeroKeptMass` exactly when there is no size-seven hand satisfying the supplied Basic condition. By `run_draw_zero`, a raw draw of zero has exactly one possible hand, the empty hand. [Eval.lean](Pokemon/Eval.lean) · [EvalCorollaries.lean](Pokemon/EvalCorollaries.lean)
- The corollaries specialize `run_eq_spec` to the earlier raw formula and both single-target kept formulas. [EvalCorollaries.lean](Pokemon/EvalCorollaries.lean)

The standalone `json` mode starts at this indexed request. The workspace additionally checks the compilation of opening-hand events as described below. Both paths assume uniform sampling without replacement and the supplied Basic flags for the keep condition. Deck legality is a separate model. The evaluator enumerates a Cartesian product of class-count ranges, which can grow with the number of occupied signatures.

### From Riley’s query to the checker

Pick **Opening odds** example `odds-02` in the workspace with Riley’s original deck, or run the query below. The **Seven cards instead of ten** variation changes only `draw(10)` to `draw(7)`. [Editable example](../data/examples.json) · [Riley’s printings and quantities](../data/riley.txt)

```text
prob(riley, draw(10),
  and(exactly(2, item),
      at_least(1, crushing_hammer),
      or(not(in_hand(supporter)),
         and(at_most(1, supporter), in_hand(buddy_buddy_poffin)))), P).
```

1. `explain-query` calls `parse-query/nodes`. The resulting compound terms keep the player's operator names and ordered arguments. `solve-prob` substitutes variable bindings, looks up the finalized deck and passes the ground event to `event-pval`. [Parser](../src/parse.rkt) · [Workspace entry](../src/explain.rkt) · [Goal evaluation](../src/repl.rkt)
2. In the Racket counter, `compile-event` produces a predicate and an indexed event tree together. The atom columns here are Item, Crushing Hammer, Supporter and Buddy-Buddy Poffin, in that order. `group-event-printings` applies `filter->pred` per printing, so the Hammer row carries `1100` and the Poffin row `1001`. `for-draws` weights each class-count vector by the product of binomial coefficients, and `run-hand-prob` divides the accepted mass by the total number of hands. [Racket compiler and counter](../src/expr.rkt)
3. The previous `Eval.run_eq_spec` theorem used the **same indexed event** in the grouped evaluator and the physical specification. `groupedTotals_countVector` proved that the totals agreed on a valid hand. Neither statement related the player's event operators and selector occurrences to that indexed tree. In particular, lowering both Racket's predicate and its wire event incorrectly in the same way could produce agreement. [Counting theorem and hypotheses](Pokemon/Eval.lean)
4. The workspace now sends a second input. `hand-source` walks the substituted event itself, retains the original operators and argument lists, and reads printing IDs and catalog fields from the deck. In Lean, `HandSource.SyntaxTree.resolve` builds an event whose leaves carry selector labels and sets of printing rows. `Resolved.HandEvent.compile` looks up each named column and checks its flags against that selector on every occupied row. The workspace decoder requires the result to equal the independently supplied indexed event before evaluating it. [Source producer](../src/expr.rkt) · [Source decoder](Pokemon/HandSourceInput.lean) · [Compiler](Pokemon/ResolvedEvent.lean) · [Workspace decoder](Pokemon/EvalInput.lean)

For a valid physical hand, `Pokemon.Resolved.HandEvent.compile_grouped_sound` equates the compiled predicate on grouped counts with `HandEvent.holds`, which counts copies in the hand separately at every leaf. One Hammer plus one other Item meets both the exact-two and Hammer clauses. Adding a third Item fails the exact-two clause. The Supporter/Poffin clause still applies to the whole hand in either case. `holds_allOf` and `holds_anyOf` prove the meaning of the left folds for any number of operands, including zero. [Source semantics and compilation proofs](Pokemon/ResolvedEvent.lean)

For `draw(k)` with `k` at most the deck size, `Pokemon.Resolved.HandEvent.run_draw_sound` composes that result with `Pokemon.Eval.run_draw_sound`. When compilation returns the counted event, the answer is the number of size-`k` physical hands satisfying the source divided by the number of all size-`k` hands. `Pokemon.EvalInput.WorkspaceRequest.evaluate_sourceDraw_sound` gives that fraction for the actual dispatcher. The decoded opening request carries the evidence that compilation succeeded and matched. [Draw theorem](Pokemon/ResolvedEvent.lean) · [Dispatcher theorem](Pokemon/EvalInput.lean)

In `Pokemon.Selector.mem_resolve_iff`, a row belongs to a resolved name, card category or Trainer subtype exactly when it is occupied and its supplied catalog fields match. `Selector.filter_hand_eq` lifts this membership result to every copy in a valid hand. Multiple printings of the same name therefore contribute all their copies. [Selector theorems](Pokemon/Selector.lean)

The furthest-upstream result, `Pokemon.EvalInput.WorkspaceRequest.evaluate_catalogDraw_sound`, states the exact probability for the original decoded operator tree. Its reference experiment reads the supplied name, category and Trainer subtype fields on each physical card and tests every operand of a conjunction or any operand of a disjunction. `Pokemon.EvalInput.HandSource.SyntaxTree.resolve_holds` proves this interpretation survives selector resolution and the folding of n-ary operators on every valid hand. Together these theorems cover all four of Riley’s selectors. [Decoded-source semantics and dispatcher theorem](Pokemon/HandSourceSound.lean)

The independent arithmetic uses Riley’s 19 Items (four Hammers and four Poffins), 11 Supporters and 30 other cards. With no Supporter, there are `(C(19,2) − C(15,2)) × C(30,k−2)` winning hands. With one Supporter, the two Items must be a Hammer and a Poffin, giving `4 × 4 × 11 × C(30,k−3)` more. These cases are disjoint.

| Draw | Winning physical hands | All physical hands | Exact probability | Display |
| --- | ---: | ---: | ---: | ---: |
| 10 | 744,593,850 | 75,394,027,566 | `525/53159` | 0.99% |
| 7 | 14,228,676 | 386,206,920 | `7/190` | 3.68% |

The link to the player's text trusts DSL parsing, substitution and edits, deck import and the Racket traversal that serializes the original operators, selectors and catalog facts. For names, card categories and Trainer subtypes, Lean resolves the supplied fields. Their accuracy is a catalog assumption. For other filters (including compound filters and HP), Racket supplies the selected row numbers. The per-hand theorem applies to Lean's indexed predicate. The executable agreement check compares the Racket closure's **final exact probability** with the proved Lean computation. JSON decoding, the Racket comparison, the choice of executable, Lean's compiler and runtime, and UI rendering remain in the executable trust boundary. [Source wire format](Pokemon/HandSourceInput.lean) · [Response comparison](../src/lean-check.rkt)

### Replays

At Racket commit `a80c072`, running `bin/pdl repl` reproduced these exact queries and answers.

```text
prob(riley, kept_seven, in_hand(budew), P).
P = 80997/284381
prob(riley, raw_seven, and(in_hand(budew), at_least(2, basic)), P).
P = 43610/292581
```

A raw seven containing **both** Budew has probability `7/590`, reproduced by `prob(riley, raw_seven, at_least(2, budew), P).` For the second query above, excluding each matching Budew copy from the Basic count changes the probability to `2744/54549`. The Racket event `and(in_hand(budew), at_least(2, and(basic, not(budew))))` reproduces that different event.

From `lean/`, run the compiled evaluator.

```sh
lake exe opening-eval riley
lake exe opening-eval overlap
lake exe opening-eval partial-overlap
```

`riley` prints the four opening odds in the table above. `overlap` prints the correct overlap and the deliberate first-match counterexample. `partial-overlap` uses 2 A-only cards, 3 B-only cards, 1 card matching both, and 6 matching neither. It prints `17/66` for a draw of two hitting both and `187/196` for seeing A in a kept seven conditioned on seeing B. These examples and the draw and threshold boundaries are checked in [EvalExamples.lean](Pokemon/EvalExamples.lean).

The standalone `json` mode reads one line containing a request. The atoms array establishes the order of the Boolean flag strings and each printing row receives its own ID. Threshold operators take `k` and `atom`. The `and` and `or` operators take a nonempty `args` array. The `not` operator takes `event`. The observation `kind` is `raw_seven`, `draw` with `k`, or `kept_seven` with a `basic` selector index. Event nesting in this parser is limited to 256 levels. The executable passes the typed request to the same `Eval.run` covered by the theorem.

```sh
lake exe opening-eval json <<'JSON'
{"atoms":["A","B"],"printings":[{"qty":1,"flags":"10"},{"qty":1,"flags":"01"},{"qty":1,"flags":"11"},{"qty":1,"flags":"00"}],"event":{"op":"and","args":[{"op":"in_hand","atom":0},{"op":"in_hand","atom":1}]},"observation":{"kind":"draw","k":2}}
JSON
# 2/3
```

## Prize soundness

`Pokemon.EvalInput.WorkspaceRequest.evaluate_prizeName_sound` states the named-card result directly for the value returned by the workspace dispatcher. Supply a canonical name and a Basic classification for each printing row. On rows with physical copies, the resolver's target flag must identify exactly the rows bearing the requested name, and its Basic flag must match the classification. The reference then reads names and Basic classifications directly from that catalog. Distinct printings of the same name contribute to the same Prize count. [Named-card dispatcher theorem](Pokemon/PrizeName.lean)

`Pokemon.Prize.run_exactly_sound` covers any finite resolved deck, Basic selector, target selector, and natural `k`. It equates the executable answer for exactly `k` target copies in the six Prizes to this experiment. Choose an unordered seven uniformly among hands containing a Basic. For that hand, choose six cards uniformly from its complement. Count a win when exactly `k` of those six physical labels match the target. The reference averages the winning fraction for each hand. A printing with quantity `q` contributes `q` distinct labels, and each label can satisfy both selectors. With fewer than 13 cards the result is `oversizedDraw`. On a deck large enough for both draws, no possible keep gives `zeroKeptMass` because the conditional probability is undefined. [Named-card theorem and executable](Pokemon/Prize.lean) · [Physical experiment](Pokemon/PrizePhysical.lean)

The Racket counter sums in reverse deal order. Each winning six-card class vector represents a product of binomial coefficients. Its weight is the number of kept sevens left in the complement. The proof partitions physical Prize sets by count vector, reorders the sum over disjoint hands and Prize sets, and uses the fact that every kept hand has exactly `C(N − 7, 6)` continuations. [Weighted counting lemma](Pokemon/Eval.lean) · [Racket counter](../src/expr.rkt)

`runEvent_sound` extends the result to Boolean combinations of Prize events. `runConditioned_sound` adds a separate event on the kept hand. For the latter, Lean counts eligible seven-card vectors first and subtracts their multiplicities before counting the matching six-card draws. Racket counts Prize vectors first. Both return `zeroConditionedMass` when kept hands exist and none satisfy the extra condition. [Conditioned evaluator and theorem](Pokemon/PrizeCondition.lean) · [Counts in the remaining deck](Pokemon/PrizeRemaining.lean)

### What the workspace checks

The value serialized by `opening-eval workspace-json` comes from `Pokemon.EvalInput.WorkspaceRequest.evaluate`. For Prize queries the general theorem `WorkspaceRequest.evaluate_sound` starts at the decoded, indexed request. Racket supplies the printing quantities, the Basic flag, the resolved card-name or filter flags, and the event trees. The bridge checks that Lean echoes those same fields and that the two exact outcomes agree before showing **Checked by Lean** for a probability. Catalog accuracy, DSL and JSON parsing, the comparison code, and the compiler/runtime are trusted at this boundary. Racket rejects decks with fewer than 13 cards before constructing a Prize request, so that diagnostic carries no Prize comparison. [Dispatcher and wire format](Pokemon/EvalInput.lean) · [Racket comparison](../src/lean-check.rkt)

Reproduce the kernel axiom audit from `lean/` after `lake build`.

```sh
lake env lean --stdin <<'LEAN'
import Pokemon.PrizeName
import Pokemon.HandSourceSound
#print axioms Pokemon.Resolved.HandEvent.holds_allOf
#print axioms Pokemon.Resolved.HandEvent.holds_anyOf
#print axioms Pokemon.Resolved.HandEvent.compile_labeled_sound
#print axioms Pokemon.Resolved.HandEvent.compile_grouped_sound
#print axioms Pokemon.Resolved.HandEvent.run_draw_sound
#print axioms Pokemon.Selector.mem_resolve_iff
#print axioms Pokemon.Selector.filter_hand_eq
#print axioms Pokemon.EvalInput.WorkspaceRequest.evaluate_sourceDraw_sound
#print axioms Pokemon.EvalInput.HandSource.SyntaxTree.resolve_holds
#print axioms Pokemon.EvalInput.WorkspaceRequest.evaluate_catalogDraw_sound
#print axioms Pokemon.EvalInput.WorkspaceRequest.evaluate_prizeName_sound
#print axioms Pokemon.Prize.run_exactly_sound
#print axioms Pokemon.Prize.runConditioned_sound
#print axioms Pokemon.EvalInput.WorkspaceRequest.evaluate_sound
LEAN
```

The proofs use Lean's standard `propext`, `Classical.choice`, and `Quot.sound`.

### Andrew's Worlds list

These results exercise one real deck. Its 60 physical cards include 11 Basics and two Budew, both Basic. Import the list with `bin/pdl repl` from the repository root. The workspace regression compares its live resolved request with a captured fixture. A closed theorem, `Pokemon.Prize.Examples.andrewWorlds_bothBudew`, kernel-checks the exact answer for that fixture's typed printing rows. The fixture's JSON parsing and echo equality are build-time checks. [Deck list](../data/decks/andrew-hedrick-worlds-2026.txt) · [Closed example](Pokemon/PrizeExamples.lean) · [Workspace regression](../ui/direction-b/tests/opening-check.test.py)

```text
import(andrew_worlds, 'data/decks/andrew-hedrick-worlds-2026.txt').
finalize(andrew_worlds).
prob(andrew_worlds, prizes, exactly(2, budew), P).
P = 1525380/195938509
prob(andrew_worlds, prizes(not(in_hand(budew))), exactly(2, budew), P).
P = 15/1378
prob(andrew_worlds, prizes(exactly(1, budew)), exactly(2, budew), P).
P = 0
```

An independent hand-first calculation explains the first fraction. Among kept sevens, the fraction containing neither Budew is `[C(58,7) − C(49,7)] / [C(60,7) − C(49,7)] = 203384/284381`. Each such hand leaves both targets among 53 cards, giving `C(51,4) / C(53,6) = 15/1378`. Holding either target makes the event impossible. Multiplication gives `1525380/195938509`. The fixed-hand statements also have general proofs parameterized by the physical deck, target set and hand. [Fixed-hand controls](Pokemon/PrizeControls.lean)
