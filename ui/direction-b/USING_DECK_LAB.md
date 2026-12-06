# Using Deck Lab

[Launch the workspace](../../README-technical.md#start-the-browser), choose a deck and ask a question. If you have an agent write the query, read the English sentence underneath it to check what you actually asked. Click an outlined card, count or deck name to change the question and rerun it.

[Three runnable examples](#three-runnable-examples) · [Browser controls](#browser-controls) · [DSL keyword reference](#dsl-keyword-reference) · [What the answers guarantee](#what-the-answers-guarantee)

## Three runnable examples

Paste one block at a time into the query box and press **Run**. Both named decks ship with the browser.

**1. Could both of Andrew’s Budew be in his six Prize cards?**

```prolog
prob(andrew_worlds, prizes, exactly(2, budew), P).
```

**0.78%** (`1525380/195938509`). First keep seven cards with at least one Basic Pokémon, then deal six Prizes from the remaining 53. Click the outlined `exactly(2, budew)` and choose `1` under **How many**. The chance of exactly one Budew in the Prizes is **17.69%**. The highlighted words show which part of the English question changed.

**2. Which Basics in Riley’s deck appear in more than a quarter of kept hands?**

```prolog
basic(Card), in_deck(riley, Card, Copies),
prob(riley, kept_seven, in_hand(Card), P), P > 1/4.
```

The same `Card` occurs three times. Deck Lab finds a Basic, looks up its copies in Riley’s list, then computes its opening odds. Three cards pass. Dreepy has four copies (**51.38%**). Budew and Munkidori each have two (**28.48%** apiece).

**3. If I cut a Lillie for a Boss, how often can I still put Budew into play?**

```prolog
copy(riley, swap),
remove(swap, 1, lillies_determination), add(swap, 1, bosss_orders),
finalize(swap),
report(riley, on_the_draw, in_play(budew), reach_basic(budew)),
report(swap, on_the_draw, in_play(budew), reach_basic(budew)).
```

**71.49% → 69.33%** by the end of turn one going second. Open **Full report** and look at the routes after Lillie. Both lists do equally well before the pilot tries her. The fourth Lillie gives you another chance to draw Budew or Buddy-Buddy Poffin. The pilot never plays Boss’s effect in this experiment.

## Browser controls

| I want to… | Where to go |
| --- | --- |
| Pick a real list | **Example decks** opens 12 sourced lists, including Riley’s Dragapult and Andrew’s NAIC and Worlds lists. Select one to see its cards and source. The deck label distinguishes confirmed counts from unverified printings. [All decks and aliases](../../data/collection.json) |
| Paste my own 60 | **Deck → My deck**. Set **Called** to a name such as `mine`. Paste a Limitless or Pokémon TCG Live export, one row per printing, e.g. `2 Budew ASC 16`. Use that alias in the query. Hover or focus a spelling suggestion to inspect it. Read a flagged row for the conflicting name, printing or count. |
| Find a question I can change | Choose **Examples** next to **Run**, set **Ask about**, pick a question and select **Insert into the query box**. The picker has 24 browser examples and seven command-line recipes, grouped by topics such as opening odds, simulations and deck discovery. [Example catalog](../../data/examples.json) |
| Replay a tournament decision | **Worlds moments** opens a sourced story and its playable question. Andrew’s story lets you choose between a second Budew and a fourth Ultra Ball, then inspect the comparison. [Stories and sources](../../data/stories.json) |
| Change a question or return to an answer | Click an outlined term to rerun with a new value. **Edit and rerun** puts the DSL back in the editor. **Run variation** runs a suggested follow-up. **New chat** starts another conversation. Click a folded answer to reopen its saved result. |
| Inspect a number | **Why?** opens the evidence for a supported hand or Prize calculation. **Full report** shows the pilot's steps, routes or simulation measures, and the effects the model leaves out. |

## DSL keyword reference

[Query syntax](#read-a-query) · [Decks and lookups](#build-or-inspect-a-deck) · [Card filters](#which-cards-count) · [Hand and Prize events](#exact-draws-and-prizes) · [Metrics and deck search](#score-a-deck-or-search-for-a-better-list) · [Scenarios and pilots](#write-the-strategy-you-want-to-test) · [Playable card effects](#which-card-effects-can-i-play) · [Reports and simulations](#run-the-model) · [Built-in strategies](#built-in-scenarios-and-pilots)

The tables use `D` for a deck, `F` for a card filter and `S` for a scenario. Replace these with your own values when a goal needs an input. Each browser **Run** starts a fresh evaluator. To define a pilot or copy a deck and then use it, join those steps with commas and put one period at the end. In a CLI session or a `.pdl` file, definitions carry over to the next statement.

### Read a query

`basic(C), in_deck(riley, C, N), N > 2.` asks which Basic Pokémon appear more than twice in Riley’s list. `C` is the card name and `N` is its copy count. The same variable joins the goals from left to right. When the engine prints `false.`, no rows matched. An exact probability of `0` is a numeric answer.

| Syntax | How to read it |
| --- | --- |
| `.`, `,`, `?-`, `%` | End a statement with a period. Join goals with commas to run them together. The `?-` prompt prefix is optional. `%` starts a comment to the end of the line. |
| `budew`, `'data/riley.txt'`, `P`, `_` | Lowercase names are atoms. Single quotes allow spaces or punctuation. Uppercase names are variables. Each bare `_` ignores one value. |
| `35/100`, `+`, `-`, `*`, `/`, `(…)` | Use integers and exact fractions. Parentheses group arithmetic. |
| `>`, `>=`, `<`, `=<`, `=:=` | Compare two numeric values already bound. `=<` means at most and `=:=` means equal. |

### Build or inspect a deck

| Goal | What you get |
| --- | --- |
| `draft(D)`, `copy(Source, D)` | Start an empty draft or an editable copy under a fresh name. |
| `import(D, 'path')`, `paste(D)` | Load a deck list into a draft. In the interactive CLI, enter `paste(mine).`, paste rows such as `2 Budew ASC 16`, then enter `end.` on its own line. In the browser, paste straight into the deck editor. |
| `add(D, N, Card)`, `remove(D, N, Card)` | Edit a draft by a positive number of copies. Use `printing(asc_16)` to pick a specific printing. A bare ID works when it is unambiguous. |
| `finalize(D)`, `legal(D)` | `finalize` checks the list and closes it for editing. `legal` succeeds for a finalized deck. Checks include 60 cards, a Basic Pokémon, copy limits and printing eligibility in the dated catalog. Ban status and some first eligibility dates remain unverified. |
| `describe(D)` | Show composition, printing eligibility and, for a finalized deck, each Basic’s opening odds. |
| `catalog_info`, `printings(Name)` | Show the catalog snapshot, or every recorded printing and eligibility status for one name. Write the first goal as `catalog_info.` |
| `card(Id)`, `basic(C)` | Enumerate the catalog’s designated printing ID for each card name, or the canonical names of Basic Pokémon. |
| `in_deck(D, C)`, `in_deck(D, C, N)`, `count(D, F, N)` | Find names present, list their counts across printings, or count all copies matching a filter. `count` takes a finalized deck. |
| `partial(D, …)`, `size(60)`, `basics(N)`, `exactly(K, Card)` | Describe an incomplete list by known counts. It can answer single named-card `in_hand` questions about `raw_seven` or `kept_seven`. The latter also needs the total Basic count. The interactive CLI asks for missing counts. |
| `halt.` | End the CLI session or stop reading a `.pdl` script. |

### Which cards count?

A filter describes **one card**. `and(item, crushing_hammer)` matches a card that is both an Item and a Crushing Hammer. An event describes **the whole draw**. `and(in_hand(crushing_hammer), in_hand(supporter))` can be satisfied by two different cards.

| Filter | Matches |
| --- | --- |
| A card name such as `dragapult_ex` | All printings of that name. Use `printings(dragapult_ex).` to inspect them. |
| `pokemon`, `trainer`, `energy` | The three card categories. |
| `basic`, `stage1`, `stage2`, `rulebox` | The named Pokémon stage, or a card marked with a Rule Box. |
| `supporter`, `item`, `stadium` | Trainer subcategories. |
| `basic_energy`, `special_energy`, `type(fire)` | Basic Energy, Special Energy, or Basic Energy providing the specified type. |
| `hp_at_most(N)`, `pre(Card)` | Pokémon with at most N HP, or the immediate predecessor of Card. For example, `pre(drakloak)` matches Dreepy. |
| `and(F, G, …)`, `or(F, G, …)`, `not(F)` | Combine filters on the same card. |

### Exact draws and Prizes

| Write | What you are measuring |
| --- | --- |
| `prob(D, Observation, Event, P)` | Bind P to the exact fraction of qualifying outcomes on D. |
| `raw_seven`, `kept_seven`, `draw(K)` | A fresh seven, a seven kept because it contains a Basic, or K cards drawn uniformly without replacement. `draw(K)` permits zero through the deck size. |
| `prizes`, `prizes(HandEvent)` | Six Prizes from the cards left after the kept seven. Supply a hand event to further restrict which sevens count. An impossible condition makes the probability undefined. |
| `in_hand(F)`, `in_prizes(F)` | At least one matching card in the specified zone. |
| `exactly(K, F)`, `at_least(K, F)`, `at_most(K, F)` | Compare the count in the observed zone against a nonnegative integer. |
| `and(E, …)`, `or(E, …)`, `not(E)`, `true`, `false` | Require all, any or the complement of events, or use a constant event. |

### Score a deck or search for a better list

A `policy` in this part of the language checks requirements on a deck. A `pilot` says how to play it turn by turn.

| Write | What it does |
| --- | --- |
| `eval(D, Expr, Result)`, `metric(Name, Expr)`, `value(D, Name, Result)` | Evaluate an expression, name a numeric expression, or evaluate a named metric on a deck. A metric can take parameters, e.g. `metric(copies(C), count(C))` and `value(riley, copies(budew), N)`. |
| `count(F)`, `distinct(F)`, `prob(Observation, Event)`, `value(Metric)` | Inside an expression, the deck is implicit. Count copies, count distinct matching names, compute exact odds or use another metric. |
| `attack_cost(Card, Attack)`, `compatible_energy(Card, Attack)` | Count the printed attack cost in Energy symbols, or count cards in the deck that can supply at least one symbol. Special Energy with unmodeled effects produces a coverage error. |
| `all(C, F, Test)`, `some(C, F, Test)` | Test every matching name in the deck, or require at least one to pass. Combine Boolean expressions with `and`, `or`, `not`, `true` and `false`. |
| `policy(Name, clause(Label, Test), …)`, `check(D, Name)`, `passes(D, Name)` | Define named requirements. `check` shows the result clause by clause. `passes` tests the same requirements silently as a goal. |
| `compare(A, B, MetricOrPolicy)` | Compare two finalized decks on a metric or a named deck policy. |
| `discover(Name, …)`, `core(Card, N)`, `candidate(Card, Min, Max)`, `fill(Card)` | Fix at least one card count, vary candidate counts over inclusive ranges and fill to 60. The search accepts up to 400 assignments. |
| `objective(Expr)`, `opening(S, Event, Pilot)`, `baseline(D)`, `top(K)` | Rank eligible lists by one exact numeric objective. Use `objective(opening(S, Event, Pilot))` for an exact first-turn goal. `baseline` sets the comparison list and `top` sets how many winners to register. Defaults are the candidates at their minimum counts and five winners. Query the winners as `name_1`, `name_2`, and so on. |

### Write the strategy you want to test

A scenario describes the game. A pilot describes what you do. Use the same pilot with two decks to test a card swap. Use two pilots with the same deck to test a change in play.

| Write | What it means |
| --- | --- |
| `scenario(Name, seat(first), through(own_turn(3)), effects(poffin, evolve))` | Name the experiment, choose `first` or `second`, set a positive horizon counted in **your** turns, and list the actions your pilot may attempt. |
| `opponent(quiet)`, `bonus_draws(0)` | Optional scenario clauses. The opponent makes no state-changing play and you take zero bonus draws from opponent mulligans. These are the implemented settings. |
| `pilot(Name, setup(...), turn(1, ...), turn(2, ...))` | Define your opening and ordered actions on each turn. A parameterized head such as `my_pilot(T)` lets you supply the target when running it. |
| `setup(active(prefer(F, G), otherwise(first_basic)), bench(none))` | Put an available preferred Basic in the Active Spot, falling back to the first Basic. The starting Bench is empty. `otherwise(none)` requires the preferred Basic to be available for setup to succeed. |
| `procedure(Name, Stmt, ...)` | Name reusable steps. A head such as `find(T)` takes arguments. Call it inside a pilot or procedure. Recursive calls are rejected. |
| `try(Action)` | Attempt one action. For example, `try(bench_from_hand(budew))` benches Budew if it is in hand and there is room. |
| `when(C, Stmt, ...)`, `unless(C, Stmt, ...)` | Take the steps in order when the condition is true or false, respectively. Use `true`, `in_hand(F)`, `in_play(F)`, `not(C)`, `and(C, ...)`, or `or(C, ...)`. The pilot can inspect your hand and board. |
| `phase(Label)`, `finish` | Label a route in an exact report. Write `finish` as an empty step. Any steps after it still run. |

### Which card effects can I play?

These are all seven action names. List the bare name in `effects(...)` and put the full action inside `try(...)`. `prefer(A, B)` prioritizes A before B.

| Action | What happens | Engine |
| --- | --- | --- |
| `bench_from_hand(F)` | Put a matching Basic from your hand onto an available Bench space. | Exact turn one or simulation |
| `poffin(prefer(F, G), limit(1))` | Buddy-Buddy Poffin puts eligible Basics with 70 HP or less directly onto your Bench. Supply `limit(1)` or `limit(2)`. Leaving out `limit` allows two. | Exact or simulation |
| `pad(prefer(F, G))` | Poké Pad finds a Pokémon without a Rule Box and puts it into your hand. | Exact or simulation |
| `lillie` | Lillie’s Determination shuffles your hand back and draws eight with six Prizes remaining. Supporter timing applies. Write `try(lillie)`. | Exact or simulation |
| `ultra_ball(discard(prefer(F, G)), search(prefer(A, B)))` | Discard two other cards from your hand according to your priority list, then search for a Pokémon. `search(none)` explicitly declines the search target. | Simulation |
| `evolve(F)` | Evolve an eligible Pokémon into F from your hand. Turn and predecessor restrictions apply. | Simulation |
| `recon(prefer(F, G))` | Each eligible Drakloak can use Recon Directive once per turn. Look at up to two cards, keep the preferred card or the first if neither matches, and put the other on the bottom. | Simulation |

### Run the model

| Goal | What you get |
| --- | --- |
| `prob(D, S, Event, Pilot, P)` | Bind P to the exact end-of-turn-one probability for a supported scenario and pilot. |
| `report(D, S, Event, Pilot)` | See the exact answer, expanded pilot and excluded effects. Simple `in_play` targets also show disjoint routes to first success. |
| `simulate(D, S, Event, Pilot, N, Seed)` | Estimate success with N games and a reproducible seed. Inspect the chance at each turn’s end and the chance it was reached at any observed point by that turn, with 95% Wilson intervals. |
| `simulate_compare(D, S, Event, A, B, N, Seed)` | Compare two pilots on one deck using the same initial deals. Read the paired difference A minus B. To compare two deck lists, run the same pilot on each list. |
| `coverage(D)`, `coverage(D, S, Pilot)` | Inspect modeled setup effects for a deck, or which of them the chosen scenario enables and the pilot attempts. |

For a turn goal, `in_play(F)` checks both the Active Spot and the Bench. `in_hand(F)` checks your hand. Use the same Boolean conditions as in a pilot. A Pokémon drawn and left in hand satisfies only the second goal.

### Built-in scenarios and pilots

These names are ordinary [DSL definitions](../../lib/pilots.pdl). Reuse one directly or copy its definition under a fresh name to change the strategy.

| Names | Use |
| --- | --- |
| `on_the_play`, `on_the_draw` | Go first or second for one turn with benching, Poffin and Lillie enabled. |
| `on_the_play_pad`, `on_the_draw_pad` | Include Poké Pad among the available actions. |
| `on_the_play_ultra`, `on_the_draw_ultra` | Also enable Ultra Ball for simulation. |
| `reach_basic(T)`, `reach_basic_with_pad(T)`, `reach_basic_with_ultra(T)` | Use a prewritten pilot to put the chosen Basic into play. Pair it with a scenario that enables its actions. |
| `dragapult_by_three`, `dragapult_by_three_first` | Simulate three of your turns, going second or first, respectively. |
| `dragapult_with_recon`, `dragapult_recon_unused` | Two pilots for the same evolution line. Use them together in `simulate_compare` to vary whether Drakloak uses Recon Directive. |
| `find_basic(T)`, `find_basic_with_pad(T)`, `evolve_up`, `develop(Recon)`, `dragapult_turn(Recon)` | Reusable procedures that the supplied pilots call for search and evolution. |

To see a complete pilot in use, open the [turn-three Dragapult study](../../examples/studies/andrew-worlds/confirmation.pdl). It defines which cards to discard for Ultra Ball, when to evolve and when to use Recon Directive, then runs the same strategy on three deck lists.

## What the answers guarantee

| Result | How to interpret it |
| --- | --- |
| A deck passes `finalize` | The imported rows satisfy the implemented deck rules in the pinned Standard catalog. Counts combine printings of the same name. A tournament’s bans and some first eligibility dates still require a separate check. [Catalog coverage](../../data/catalog/COVERAGE.md) |
| **Checked by Lean** | For supported draw queries the checker connects the decoded event to the fraction of physical hands satisfying it. The Prize checker counts deals after a Basic-containing opening hand. Both rely on the supplied card data. Open **Why?** for that run’s inputs and fraction. [Hand theorem](../../lean/Pokemon/HandSourceSound.lean) · [Prize theorem](../../lean/Pokemon/PrizeName.lean) |
| Exact turn-one report | The engine counts outcomes for the specified pilot, enabled card effects and quiet opponent. A different order of play can change the answer. |
| Seeded estimate | The trial count and interval describe sampling uncertainty under the chosen pilot. A quiet opponent never disrupts your Items. The interval cannot tell you how often that would happen in a match. |
