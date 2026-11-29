# Pokémon Deck Lab
## A language for testing what a competitive deck can actually do on its opening turn

**Implementation brief for Efe and Claude Code · CSCI 1730 final project · November 2026**

A player brings two legal lists and a question. “I cut my fourth Lillie’s Determination for a fourth Boss’s Orders. Going second, how often can I put Budew into play now? How much of the difference disappears if I can also use Poké Pad?” The player should be able to write the event, specify how they pilot the hand, run both lists under the same assumptions, and inspect which lines contributed to the difference. Changing the target to Dreepy should require editing the program alone.

The accepted submission establishes the course baseline. This brief preserves its five observable examples and adds bounded, effect-aware probability queries. Treat the extra semantics as a proposed extension in the deviations document. Keep the submitted proposal as historical evidence. This brief is sufficient to begin implementation without OCR or a network connection.

### 1. What the player gets

| Job | Deliverable | Evidence that it works |
|---|---|---|
| Construct a deck | Import familiar quantity/name/set/number rows, edit a draft, freeze a legal 60, fork a variant | A fifth copy across two distinct printings is rejected at the offending row. The original survives every edit to the copy. |
| Express a strategy requirement | Define named metrics, properties and policies using filters, arithmetic, Boolean logic and finite quantifiers | A legal deck can fail a named requirement. A report gives the observed value and threshold. |
| Ask an opening question | Choose event, observation time, seat, setup, enabled effects and pilot | Raw seven, kept seven and turn-one in-play odds can all differ. The interface prints the actual question answered. |
| Compare lists | Evaluate the same query against both, return percentage-point change and exact values | The Boss/Lillie swap leaves both opening-hand probabilities equal. It changes turn-one odds under the specified going-second pilot. |
| Understand the answer | Break success into disjoint first-success routes and show a legal example trace | Route masses sum to total success. Every decision in the trace could have been made with the information then available. |

The first interface is a runnable command-line workbench with readable output. A local side-by-side view is a later client of the same engine. The language, fixtures and examples must remain usable by a grader with the documented runtime and the ZIP alone.

### 2. One language, two kinds of strategy

A **policy** tests a finished deck. A **pilot** chooses actions while a hand is played. A policy may require at least 70% Budew access under a particular pilot. A pilot may try Poffin before spending a Supporter. They have different types. A false policy returns a result that a player can inspect.

Use Racket, an s-expression surface read with source locations, a small typed AST, and exact rational arithmetic. This is a recommended implementation choice for the one-semester build. A decklist importer is justified because the players already know the format. Both entry points must resolve to the same deck representation. Read user programs as data and interpret only recognized forms. A CLI program can call the same public engine that a later UI calls.

An illustrative player program follows. These forms describe the intended public concepts. Freeze the actual grammar and executable examples together in milestone 1. Ship the definitions of the named pilots and profiles as readable DSL source.

```scheme
(pool Louisville-2026)
(deck Riley (import "riley-louisville.txt"))
(finalize Riley)
(deck ThreeLillie (copy Riley))
(remove ThreeLillie 1 "Lillie's Determination")
(add    ThreeLillie 1 "Boss's Orders")
(finalize ThreeLillie)

(metric (raw-budew d)  (probability d raw-seven  (in-hand "Budew")))
(metric (kept-budew d) (probability d kept-seven (in-hand "Budew")))
(scenario on-the-draw
  (seat second) (opponent quiet) (bonus-draws 0)
  (through end-of-own-turn-1) (effects Poffin-Lillie))
(metric (played-budew d)
  (probability d on-the-draw (in-play "Budew") (pilot reach-basic "Budew")))
(policy (budew-plan d)
  (opening-access (>= (played-budew d) 70/100)))
(compare Riley ThreeLillie
  (metrics raw-budew kept-budew played-budew) (policies budew-plan))
```

**Types and evaluation.** Distinguish Draft, FinalDeck, CardPrinting, card-name selector, card predicate, Bool, Int, exact rational, Probability, Event, Scenario and Pilot. Simple tags and explicit checking suffice. Counts count copies. Quantifiers range over distinct present printings unless the range explicitly specifies the finite pool. Empty universal and existential quantifiers yield true and false respectively. Name queries match all printings of the canonical name. Deck rows identify a printing. An ambiguous bare name in a deck row reports candidate IDs. Accept percentages as exact rationals, with rounding only when rendering. Support named nonrecursive metric/property definitions with parameters, bounded quantifiers, arithmetic, comparisons and Boolean composition. Reject cycles and ill-typed expressions before producing strategic output.

Provide a primitive to count compatible Energy **cards** for a selected attack and a separate query for its printed cost. Name the ratio direction in the program. Ordinary Basic Energy compatibility uses the printed requirements, including Colorless. A ratio describes the selected quantities, not the simultaneous satisfiability of multicolored costs. Reject division by zero with the offending expression and deck. A conditional Energy effect with no model produces an explicit coverage error when its contribution is required.

**Deck invariants.** Use a finite multiset keyed by printing ID, a frozen eligible catalog with provenance, canonical name and relevant attributes, evolution predecessor, attack costs, Energy provision, HP, Rule Box and ACE SPEC tags where applicable. Every intermediate quantity is a nonnegative integer. No unknown or ineligible printing, over-removal, total above 60, ordinary same-name count above four, or second ACE SPEC anywhere. Basic Energy has the individual copy-limit exception. Additional card-specific exceptions require an explicit catalog rule. Finalization requires exactly 60 and at least one Basic Pokémon. Copying a FinalDeck creates a fresh draft. Failed operations are atomic. Distinguish unknown to our catalog from known and ineligible. Describe legality as relative to the shipped snapshot and supported rules. Keep metadata support separate from support for executing a card’s text.

**Player-authored control flow.** A pilot should be small enough that Efe can show it on screen. For example, the following fragment illustrates a reusable pilot procedure, with action names resolved by the checker. Here `try` executes an enabled action only when its visible prerequisites hold. Configure the Poffin-only profile with a procedure that omits Pad. Naming a disabled or unknown action is a check error.

```scheme
(procedure (find-basic target)
  (unless (in-play target) (try (bench-from-hand target)))
  (unless (in-play target) (try (play-poffin (prefer target) (limit 1))))
  (unless (in-play target) (try (play-pad (prefer target))))
  (unless (in-play target) (try (bench-from-hand target))))

(pilot (reach-basic-with-pad target)
  (setup (active (prefer target) (otherwise first-basic-by-id))
         (bench none))
  (own-first-turn
    (find-basic target)
    (unless (in-play target)
      (try (play-lillie))
      (find-basic target))))
```

Lower these operations to one transition system. A player can exchange the priority of the two Items in source. Only a search already in progress can test whether a target is available in the live library. An action that can legally search but finds nothing still spends the card. A preference selects only named targets unless a fallback is specified.

### 3. What ships from the accepted proposal

Use the following 60-card Louisville fixture. A printing-resolved import and its source belong in the ZIP. If different sources list equivalent reprints, pin one eligible printing and document the choice. The 11 Basics are 4 Dreepy, 2 Munkidori, 2 Budew, 1 Dunsparce, 1 Meowth ex and 1 Fezandipiti ex.

| Pokémon · 19 | Trainers · 32 | Energy · 9 |
|---|---|---|
| 4 Dreepy, 4 Drakloak, 3 Dragapult ex | 4 Lillie’s Determination, 3 Boss’s Orders, 2 Crispin, 1 Rosa’s Encouragement, 1 Judge | 3 Basic Fire Energy |
| 2 Munkidori, 2 Budew, 1 Dunsparce | 4 Buddy-Buddy Poffin, 4 Poké Pad, 4 Crushing Hammer, 3 Ultra Ball | 3 Basic Psychic Energy |
| 1 Dudunsparce, 1 Meowth ex, 1 Fezandipiti ex | 3 Night Stretcher, 1 Unfair Stamp, 2 Risky Ruins | 3 Basic Darkness Energy |

| Accepted example | Executable acceptance criterion |
|---|---|
| 1. Construct Dragapult | Finalizes at 19/32/9. Removing a card makes a 59-card draft that fails finalization. |
| 2. Edit a copy | Original 3 Boss / 4 Hammer. MoreBoss exchanges a Hammer for a Boss and has 4 / 3. The reverse swap on the original rejects the fifth Hammer. |
| 3. DragapultCore | Each deck passes all clauses: ≥3 Dragapult ex, Drakloak ≥ Dragapult ex, Dreepy ≥ Drakloak, ≥3 Basic Fire and ≥3 Basic Psychic Energy. |
| 4. BossConsistency | Under seven uniform raw draws without replacement, 3 Boss gives 31.542957…%, 4 gives 39.949962…%. A 35% clause flips fail → pass. The strict metric comparison is true. |
| 5. DisruptionBalance | Require Boss access ≥30% and Hammer access ≥35%. Original passes both. MoreBoss passes Boss and fails Hammer. “Both decks satisfy policy” is false. Report both clauses and the overall result. |

Also test the general operations implied by the proposal. Include a previous-evolution property expressed with a quantifier, a compatible-Energy ratio and its failure modes, selecting Trainer subcategories, and a probability of drawing **at least two** matching cards. The generic draw operator accepts any integer draw count from zero through the finalized deck size. Give greater-than-available successes probability zero and an at-least-zero event probability one; reject negative thresholds. Distinguish MoreBoss above from **ThreeLillie**, which pays for its fourth Boss by cutting Lillie rather than Hammer.

### 4. A precise opening turn

1. **Raw seven.** Sample seven uniformly without replacement. Inspect before every setup action. There is no keep condition.
2. **Kept seven.** Condition on at least one setup-eligible Basic in the seven. This is the result of reshuffling a failed opener and repeating. Observe the seven before placing cards. The reference scenario excludes all opponent mulligan bonus draws.
3. **Setup and prizes.** The pilot chooses its Active and any setup Bench placements from its kept hand. Then six cards move from the remaining 53-card library into hidden prizes. Those same six stay there. The reference pilot starts its target if present, otherwise the first available other Basic under a published stable tie-break. It benches nothing at setup.
4. **Own turn one.** Take the regular draw from the remaining 47. For the reference experiment the opponent has made no state-changing play and imposes no restriction. Going first disables ordinary first-turn Supporter play. Allow at most one Supporter on a turn, enforce hand/Bench/target prerequisites, and use only the declared action vocabulary. A player's strategy reads cards it actually observed. Deck order and face-down prizes stay hidden.
5. **Observation and termination.** In-play means Active or Benched at the declared checkpoint. A retained hand card alone fails this predicate. For monotone opening lines, early exit on success is valid. A general end-state query checks the end state; a goal explicitly labeled “ever by” remembers prior hits. A bounded pilot is a finite script with sequencing, conditionals and stopping. The language rejects recursion and unbounded repetition. Resource exhaustion yields an unevaluated query with a reason; it never becomes a game loss.

**Define the reference pilot in user-programmable operations.** Accept a target Basic as a parameter. Prefer it for Active. After the draw, if the goal is already met, finish. Otherwise bench the target from hand if possible. If available, use Poffin, choosing up to one eligible target, then check the goal. In the Pad-enabled variant, next attempt Pad for the target and bench it. If still short, attempt Lillie if legal and held, then retry direct placement and enabled searches once. Finish. Preserve an open Bench slot by making no other optional placements. Settle every tie deterministically. The player’s order and the enabled effects are part of the reported fixture. Invalid unconditional plays in hand-written scripts should have a clear diagnostic; define a guarded “try” form for ordinary unavailable actions. Search is a committed action based on observed information; the target selector runs when the search legally opens the library.

| Required effect | Transition that needs testing |
|---|---|
| Play a Basic | Move an eligible card from hand to an empty Bench space. Setup placement is a different phase. |
| Buddy-Buddy Poffin | Spend the Item and search the live library for up to two Basics with HP ≤70, subject to empty slots. Put chosen targets directly on the Bench and shuffle the library. A legal search can find zero. The reference pilot chooses at most one; another pilot must be able to choose two. |
| Lillie’s Determination | Spend the Supporter, shuffle the remaining hand into the live deck, then draw eight with exactly six own prizes remaining, otherwise six. The played card, prizes and cards already in play stay out of the shuffle. A second Lillie in the old hand may be redrawn. |
| Poké Pad | Spend the Item, search for a Pokémon without a Rule Box, reveal it, move it to hand and shuffle. Benching the chosen Pokémon is a subsequent decision. Demonstrate a search-to-hand event on which Pad and Poffin differ. |

**Coverage a player can interpret.** Ship a frozen catalog sufficient for the full Louisville list, its variants, additional printings and the counterexamples. Profiles explicitly enumerate enabled actions. Cards whose effects a pilot never plays are still counted, drawn, prized and potentially shuffled back. Report the excluded routes that matter, including Ultra Ball and Meowth ex in the reference experiment. A player asking to execute an unsupported effect gets the card, effect and source location. Commands requesting all-effects analysis must report incomplete coverage until the required effects are supported. A restricted-line result remains exact for its specified question.

### 5. Exact probabilities and observations

For a pool with class counts nᵢ, the weight for drawing xᵢ from each class in k draws is the product of choose(nᵢ,xᵢ) divided by choose(sum nᵢ,k), with sum xᵢ = k. Evaluate Boolean event formulas on a *single common state*. In particular two overlapping routes cannot be added as though disjoint, and joint goals generally do not factor. For a fixed pilot, chance branches sum their exact weights times continuation values. Deterministic actions transform state. A terminal event contributes zero or one. For conditioning, return P(A and B)/P(B) and diagnose P(B)=0. Ship conditioning at least for kept hands; expose general same-checkpoint conditioning once the event evaluator supports it.

A practical state includes phase, live deck, hand, prizes, Active, Bench, discard, Supporter-used flag, pilot program position, relevant observations and any event history. Compute with class counts and memoized transitions. Cards can share a class only if every remaining predicate, search selector, tie-break, pilot choice, transition and requested output treats them identically. Keep distinct printing IDs for legality. Never group two Basics if one is Poffin-eligible and the other is not and that distinction matters. Project away detail only after proving or testing equivalence to the small labeled-card interpreter. Avoid enumerating every 60-card permutation.

Make hidden information an interface boundary. The engine samples physical states. The pilot receives a projection of what a player has observed. Searching can reveal eligible choices and legitimately teach a player something about prizes. The first profiles can use target-priority selectors that ignore extra information; declare this restriction. If two worlds have identical observations so far, their pilot must choose the same pre-search action. An optional optimizer can compare a finite menu of complete pilots by taking the greatest of their **expected** success probabilities. It must return the winning pilot and its declared alternatives. Choosing a different pilot after inspecting each hidden deal would answer a different question.

**Why this is feasible.** For the narrow reference goal, the pre-Lillie classes are Budew, other Basic, Poffin, Lillie and everything else. In the wider profile Pad has its own transition. A specialized formula is an independent benchmark, never the implementation of a card-named query. Benchmark the exact 60-card comparisons on a named machine with wall time, peak memory if available, and explored/memoized state counts. A practical target is a demo-ready response within a few seconds from a warm process. If it is slower, keep exact semantics, profile, and publish the measured bounds. Precompute only with a cache key covering the entire query and ruleset. A later Monte Carlo mode must be opt-in, labeled approximate and report trials, seed and uncertainty.

### 6. Golden experiments Claude must reproduce

**Experiment A.** Riley has four Lillie and three Boss. ThreeLillie has three Lillie and four Boss. Each has two Budew, nine other Basics and four Poffin. For the following reference, enable only target placement, Poffin and Lillie under the pilot above. The table measures Budew **in play**, not an attack. Delta is original minus variant, in percentage points.

| Event | Riley · 4 Lillie | ThreeLillie · 3 Lillie | Delta |
|---|---:|---:|---:|
| Raw seven contains Budew | 22.146893% | 22.146893% | 0 |
| Kept seven contains Budew | 28.481861% | 28.481861% | 0 |
| In play by end of own first turn, going first | 60.764848% | 60.764848% | 0 |
| In play by end of own first turn, going second | 71.494804% | 69.325436% | +2.169368 |
| Passes 70% going-second requirement | Pass | Fail | Clause changes |

Exact going-second fractions, before any rounding:

```text
four Lillie   5013141250677738267 / 7011895935754814104
three Lillie  176764633951315434041 / 254978034027447785600
going first   356232716413 / 586248018928
```

The explanation is genuinely actionable. The fourth Lillie changes neither the initial draw nor the Poffin route before the Supporter. It rescues extra hands after those routes have failed. Under the four-Lillie profile, the disjoint contributions are 28.481861 points from setup, 2.698798 from the turn draw, 29.584189 from a pre-Lillie Poffin, 4.598965 from a post-Lillie natural Budew, and 6.130991 from a post-Lillie Poffin. With three Lillie the last two become 3.669153 and 4.891435. Each contribution is an unconditional share of kept games. The exact contributions sum before rounding.

**Independent derivation for the reference.** A raw seven hits one or more of t targets with probability 1 − C(60−t,7)/C(60,7). Every Budew hand is keepable, so divide the raw two-Budew probability by 1 − C(49,7)/C(60,7) for the kept-hand result. For the full turn, an independent counting method groups the first seven and normal draw as an unordered eight. If these eight contain zero, one, or at least two Basics, the conditional chance that the first seven are keepable is respectively 0, 7/8, or 1. Weight eight-card histograms by that factor and normalize by the original keep probability. This exchange of draw order and hidden prizes applies only to this benchmark’s setup and observations.

If Budew is seen, success. If a Poffin but no Budew is seen, success unless both Budew occupy prizes. Given the seen eight, that failure probability is C(50,4)/C(52,6). If neither Budew nor Poffin was seen but Lillie was, group the six prizes among the remaining 52 by counts b of Budew and p of Poffin. Their weight is C(2,b)C(4,p)C(46,6−b−p)/C(52,6). Both Budew prized implies failure. Otherwise the refreshed deck contains 52 cards after reserving six prizes, one Active and the spent Supporter. Its successful redraw has probability 1 − C(52−[(2−b)+(4−p)],8)/C(52,8). Sum the disjoint cases. Adopt C(n,k)=0 for infeasible k. This derivation and the forward interpreter take different routes to the same answer.

**Experiment B is a required second profile.** Enable Poké Pad and choose the same named target from Pad, then bench it. This answers the same in-play question through additional plays. Pre-Lillie search and post-Lillie search can now use either Item. Although the Items share an outcome for this single in-play goal with an open Bench, they produce different states in the interpreter. Under the same setup the reference formula can use eight search Items instead of four.

| Going second, measured at end of turn | Riley | ThreeLillie | Gain from fourth Lillie |
|---|---:|---:|---:|
| Poffin + Lillie | 71.494804% | 69.325436% | 2.169368 pp |
| Poffin + Lillie + Pad | 86.697028% | 85.084636% | 1.612392 pp |

For Pad-enabled exact comparison the four-Lillie fraction is 352485941827275907019/406572117283262330400. The three-Lillie fraction is 25024752777301568861/29411599973682806880. For a second target, four Dreepy among the same 11 Basics gives raw 39.949963% and kept 51.377378%. Change the target parameter at the program surface to exercise the engine.

**Experiment C is the first expansion after the above pass.** Implement Ultra Ball with a public discard-priority rule, two other hand cards as the mandatory cost, a revealed Pokémon going to hand, and a shuffle. In the specific Budew pilot, whenever Ultra Ball is the first usable target search there are sufficient other cards in hand and a Bench opening. A test for a different hand with only one other card must make the play unavailable. With all three search Items enabled and the same reference line the benchmark percentages rounded from the exact counting formula are 92.465782% and 91.352972%, a 1.112810-point gain. This demonstrates diminishing marginal value **in these two decks under this pilot**. A new deck or a different event merits a fresh evaluation.

### 7. How incorrect programs and incorrect implementations get caught

| Case | Required behavior or invariant |
|---|---|
| Syntax or static type error | Point to filename, line/column, offending form, actual and expected kinds. Example: a card name compared with a probability. |
| Illegal construction | Show printing, shared name or ACE SPEC total, previous quantity, proposed quantity, and applicable limit. Show no strategic output for an invalid program. |
| False strategy | Report the named clause, its exact comparison and the displayed margin. Other clauses are still available. Deck legality is unchanged. |
| Malformed probability query | Identify bad count, zero conditioning mass, incompatible timing, unavailable effect or hidden-information reference. Distinguish this from a legal action that sometimes fails to find its target. |
| Exactness at the boundary | Test rational thresholds equal to an exact answer and just above it. Display rounding must never flip the Boolean. Empty draw, all matches, zero matches and demand greater than supply have known answers. |
| Tiny oracle | In test mode only, parameterize toy sizes and enumerate labeled orders and independent reshuffles. Examples: four labeled cards, one target, two draws gives 1/2; with two eligible Basics including the target, kept two containing that target gives 3/5. Do not expose toy-size decks as legal tournament decks. |
| Conservation and independence | Each reachable world conserves cards across zones, live chance weights sum to one, shuffles preserve multiplicities, terminal masses sum to one. Repeat a query twice and permute decklist row order. Results agree exactly. |
| Hidden prizes | Opposite results may occur in indistinguishable worlds, but the selected action must match until observations differ. A target in prizes cannot be fetched. A failed search does not return prizes to the live deck for a redraw. |
| Search and sequencing | Test a full Bench, one free slot with two eligible targets, a 70-HP and a 71-HP Basic, a low-HP evolution, a Rule Box Pokémon with Pad, one discarded Lillie with another redrawn, and attempted second Supporter. |
| Multiple routes | Test a hand with natural Budew and a search Item. Its probability contributes once. Route subtotals plus failure sum to one. Put Poffin and Pad through a hand-zone observation immediately after resolution to detect invalid state merging. |
| Generality | Change Budew to Dreepy with zero evaluator edits. Evaluate a joint event and its marginals on a toy deck; use a pilot that can Poffin for two distinct targets. Include a non-Budew custom threshold policy and an equivalent renamed printing. |
| Falsification | Briefly introduce or emulate three wrong rules in tests: sampling with replacement, treating Poffin as Budew even when all targets are prized, and shuffling the spent Lillie back. Point to a test that detects each error. Ship the correct implementation. |

**Two small effect oracles.** In a test state with an empty Bench, one Budew, one filler, one hidden prize uniformly selected from those two, and Poffin in hand, committing to Poffin for Budew succeeds with probability 1/2. In a second tiny state, set the redraw size to one as an internal test parameter. The live deck contains only Budew and the old hand contains Lillie plus one filler. Resolving Lillie returns the filler and draws Budew with probability 1/2. Accidentally returning the spent Supporter gives 1/3. Use separate full-size tests for the printed six/eight redraw rule.

**Evidence standard.** Fast-path tests must use a derivation or oracle independent of production transition code. Keep at least one literal labeled-card oracle with no calls to production grouping/search probability routines. Include an exact hand-checkable example for conditional probability, search failure and branching after a redraw. Test generated tiny cases over multiple deck compositions. A seeded shuffle simulation of 120,000 accepted games per list gave 71.405% and 69.469% for Experiment A, consistent with the exact values. A simulation agreement is corroboration. The exact oracle is what catches small systematic errors.

### 8. The build and the demo

| Milestone | A grader or player can do this | Exit evidence |
|---|---|---|
| 1 · Language end to end | Run an actual program through the reader, checker and evaluator, finalize Riley, and ask a raw-seven question. Submit a second program that attempts an illegal fifth copy. | A clean local build with make, one valid and one invalid CLI invocation, tests for both. |
| 2 · Accepted language | Run all five accepted examples, custom quantified/evolution/Energy properties, named metrics and comparisons. | All five have asserted results; semantic errors have source positions. |
| 3 · Correct setup | Compare raw/kept probabilities, exercise six persistent prizes, seat and turn draw. | Tiny labeled oracle plus exact raw/kept fractions; explicit tests for impossible conditioning and hidden information. |
| 4 · Player-authored opening lines | Run the Poffin/Lillie pilot on both lists, print assumptions, exact result and mutually exclusive route contributions. | Experiment A matches every exact total. The player can change the pilot and target in source. |
| 5 · Competing routes | Enable Pad, compare both decks again, inspect a hand-zone difference and support the second target. | Experiment B passes, a joint toy case passes, performance is recorded, and an unsupported play has a legible diagnostic. |
| 6 · Hand-in | Build from the extracted ZIP, run examples and demo commands, review the deviations against actual implementation, and rehearse the video. | Verified make, make test and make demo from a clean directory, a short deviations document and a coherent 3–5 minute video under the ten-minute cap. |

**First stretch after milestone 5:** Ultra Ball and Experiment C. Next, support a hand-to-Bench trigger for Meowth ex and test precisely which zone transitions trigger it. After that, an “attack with Itchy Pollen” query can add active movement, a once-per-turn retreat, the retreat cost of the **outgoing** Active, Energy attachment and turn-specific attack legality. Asking to attack in an unmodeled scenario should diagnose the missing feature. A local visual comparison, a copy-count sweep with a named legal replacement for every removed card, or checking a small invariant in Lean are reasonable follow-ons. A solver earns its place if it supplies a witness, such as a legal deck composition satisfying competing linear constraints. Use exact enumeration for weighted probabilities. Defer full opponent play, arbitrary card-text execution and unrestricted best-play search.

**Packaging contract.** Document one tested Racket version and any genuine prerequisites. Prefer the standard distribution. Build and run the shipped examples offline from the archive, without keys, a Claude subscription, a plugin, or a data fetch. Place a Makefile at the codebase root. Default make builds the runnable entry point. Also provide make test, make demo and a reproducible packaging target or command. Check the ZIP by extracting it outside the checkout and running the documented commands there. Exclude credentials, caches, .git and agent conversation logs. The final deviations document should distinguish preserved, added, changed and deferred behavior, with a runnable example or reason for each material change. Write it from the finished project.

**Four-minute demo.** Start with the two lists and the question a player would ask. Show the 70% requirement flipping under Experiment A. Go back to the one-card edit and demonstrate the fifth-copy error. Ask why the raw seven is unchanged, show raw versus kept, then toggle first/second. Turn on Pad, rerun, and show why the value of the fourth Lillie shrinks. End with a player-edited target or pilot, the coverage line and the independently checked example. If a feature is missing from the build, describe the actual behavior in the deviations document and show a working supported query in the video.

### 9. First instruction for Claude Code

Paste this once the file is in the repository. Later prompts can refer to milestone numbers.

```text
Read MASTER_PROPOSAL.md in full. Treat its five accepted examples as the
course baseline and its numerical fixtures as independent acceptance tests.
We will build and review this one milestone at a time.

Start with milestone 1. Inspect the repository and available Racket tools,
then tell me the small set of files you will create and implement the slice.
Use the dated full Riley fixture and source-located s-expressions. Exercise
the public CLI on a legal deck and an invalid fifth-copy program. Assert
the two-Budew raw-seven result using exact arithmetic. Make the default
make target build the entry point, and run the milestone tests. Keep deck
identities and queries generic. Do not hard-code a result for a card name.
Defer the opening-turn engine and UI until their milestones.

At the end, give me the exact commands you ran, their outputs or concise
results, one sample player interaction, and any unresolved semantic choice.
Stop after milestone 1 so Efe can run it and review the language.
```

### Sources for the frozen fixtures

Use the accepted proposal for the assignment examples. Use the tournament record for the actual list and printed cards for their effects. A dated implementation should commit the extracted facts it depends on and their source URLs. These links support the model; the build must not need to follow them.

- Riley McKay’s winning Louisville list, October 2026. [Tournament decklists](https://limitlesstcg.com/tournaments/581/decklists)
- Rulebook sections on setup, zones, turn order, Supporters and deckbuilding. [Play! Pokémon rules and resources](https://www.pokemon.com/us/play-pokemon/play-pokemon-tournaments/rules) · [Rulebook reference](https://assets.pokemon.com/assets/cms2/pdf/trading-card-game/rulebook/par_rulebook_en.pdf)
- Source cards for the two required profiles. [Budew ASC 16](https://limitlesstcg.com/cards/ASC/16) · [Buddy-Buddy Poffin TEF 144](https://limitlesstcg.com/cards/TEF/144) · [Lillie’s Determination MEG 119](https://limitlesstcg.com/cards/MEG/119) · [Poké Pad POR 81](https://limitlesstcg.com/cards/POR/81)
- Source cards for the next expansion. [Ultra Ball MEG 131](https://limitlesstcg.com/cards/MEG/131) · [Meowth ex POR 62](https://limitlesstcg.com/cards/POR/62)
