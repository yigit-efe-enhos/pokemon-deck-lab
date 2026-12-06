# Pokémon Deck Lab

Ask exact questions about a 60-card list: "going second, how often is Budew in
play after my first turn, and how much of that is the fourth Lillie's
Determination?" Deck queries run locally using Racket (tested with v9.3 CS).

For the browser controls, runnable examples and a table of every DSL keyword, see [Using Deck Lab](ui/direction-b/USING_DECK_LAB.md).

## Start the browser

From the repository root, launch the conversation UI (Direction B).

```sh
./ui/direction-b/open.sh
```

The launcher prints the local URL and opens it in your browser. Look for **Chats** and **New chat**. To open the baseline workspace, run `./ui/workspace/open.sh`. Each launcher reuses a server only after verifying its checkout and UI. Direction B prefers port 4733 and the baseline workspace prefers 4720. If another service has the preferred port, Deck Lab starts on an available port and leaves that service running.

You’ll need Racket, Make and Python 3.8 or newer. The launchers look for a working interpreter if the default `python3` cannot run the server. To select an interpreter explicitly, set `PYTHON` to its executable path, for example `PYTHON=/usr/bin/python3 ./ui/direction-b/open.sh` on macOS.

On a fresh checkout, opening-hand and Prize odds work immediately and show **Lean check unavailable** until you build the optional checker. With elan installed, run the following from the repository root, then rerun the question to see **Checked by Lean** when the checker agrees. The first build needs the pinned dependencies. [Lean setup](lean/README.md)

```sh
(cd lean && lake exe cache get && lake build opening-eval)
```

## Command line

    make          # build the Racket engine
    make test     # run the engine tests
    make demo     # the whole tour, ~15 s
    ./bin/pdl repl                        # type queries yourself
    ./bin/pdl run examples/accepted.pdl   # the five accepted examples

For the test suites, put Python 3.9 or newer on your `PATH` as `python3`. The
launcher can fall back to a different interpreter, but `make test` and several
browser suites invoke `python3` directly. On macOS, if `/usr/bin/python3 --version`
shows 3.9 or newer, `export PATH="/usr/bin:$PATH"` selects it for your test shell.
The [Direction B test commands](ui/direction-b/README.md#run-the-test-suites) cover HTTP and the browser.

## Your own Standard deck

The default catalog is a dated English Standard snapshot (20,961 printings, 4,462 card
names, eligibility as of 2026-11-28; provenance and gaps in `data/catalog/COVERAGE.md`).
It is read from committed files: no network at build or query time. Sources: a pinned
PokemonTCG/pokemon-tcg-data commit plus a verified supplement (Limitless card pages) for
printings that dataset lacks (MEE Basic Energy, MEP and SVP promos).

    ./bin/pdl check MYDECK.txt                 # import, finalize, eligibility, Basics and their opening odds
    ./bin/pdl repl --import MYDECK.txt=mine    # same, then keep asking questions about `mine`
    ./bin/pdl repl --catalog slice             # the 24-card Riley slice instead

`MYDECK.txt` is a normal tournament export, one row per card:

    4 Dreepy TWM 128
    3 Boss's Orders MEG 114
    8 Darkness Energy MEE 15

Inside the REPL (`paste(mine).` then the lines, then `end.`, also works):

    import(mine, 'MYDECK.txt').   finalize(mine).   describe(mine).
    basic(C), in_deck(mine, C).                          % your Basics
    prob(mine, kept_seven, in_hand(budew), P).
    coverage(mine, on_the_draw, reach_basic(budew)).     % what the pilot can execute, and what is merely legal
    printings(dreepy).                                   % every printing and whether it is Standard-eligible
    catalog_info.

Eligibility is per printing and every record carries its basis, first-eligible date and
source: a regulation mark of H or later; a Basic Energy of one of the eight current types;
or a *verified reprint* (same name, identical gameplay fields and deck restrictions such as
ACE SPEC, identical normalized rules text). A printing whose data matches but whose wording
differs without a verified erratum is **unverified**: refused, but not claimed ineligible.
Basic Fairy Energy is not eligible. `add` and `import` refuse an ineligible printing before it
enters a draft, an explicitly named printing is never replaced by another, and a pasted list
reports every failing row at once. A bare name with several printings is an error that lists
the candidates; add `SET number`. Unknown set codes, unknown numbers and promos the sources
lack each get a specific error.

Names keep gender signs (`nidoran_female` vs `nidoran_male`), collector numbers may be letters
(`Mew 30C R`), and two printings can never claim the same set and number except in the two sibling sets
that share a code. A source field the catalog cannot resolve (an evolution predecessor that is not a card,
for instance) is an error, never a silent zero: `pre(archen)` says so instead of returning 0.
`describe`/`check` state exactly what was checked: eligibility by mark/Basic-Energy/reprint rules, with the
ban list and first tournament-eligible dates reported as unchecked or unknown.

**Ban status is unverified.** No banned list is encoded; the sources carry none, and the live
Play! Pokémon list for 2026-11-28 was not independently checked (`describe` repeats this).

Every statement ends in `.`; variables start with a capital letter (Prolog style).
Card names are lowercase with underscores (`bosss_orders`, `lillies_determination`).
`riley` is preloaded (Riley McKay's Louisville list, `data/riley.txt`, with its real printings).

## Lists

    copy(riley, mine).                      % fork; the original never changes
    remove(mine, 1, crushing_hammer).
    add(mine, 1, bosss_orders).
    finalize(mine).                         % exactly 60 and a Basic
    add(mine, 1, crushing_hammer).          % error: Crushing Hammer would have 5 copies...
    import(x, 'data/riley.txt').            % rows like "4 Dreepy" or "2 Budew ASC 16"
    count(mine, supporter, N).              % filters: item, stage2, type(fire), and(...), or(...), not(...)
    in_deck(mine, C, N).                    % enumerate names; printings are aggregated

### Shared variables

    basic(C), in_deck(riley, C, N), N > 2.              % C = dreepy, N = 4
    basic(C), in_deck(riley, C, N), N > 4.              % false: no matching rows
    card(C), in_deck(riley, C, N).                       % C has incompatible roles in Standard

Every occurrence of a variable shares its binding. Here `basic(C)` and `in_deck` both bind
canonical card names. In Standard, `card(C)` binds a printing ID such as `asc_16`.
Use a name-based goal such as `basic(C)` to join against `in_deck`, or run
`printings(budew).` to inspect the printing IDs for a particular name. Exact probabilities
can share a numeric variable with counts in either goal order.

## Hand odds (exact fractions, percentages are display only)

    prob(mine, raw_seven, in_hand(bosss_orders), P).
    prob(mine, kept_seven, in_hand(budew), P).          % seven that holds a Basic
    prob(mine, raw_seven, at_least(2, crushing_hammer), P).
    prob(mine, draw(10), and(in_hand(budew), in_hand(dragapult_ex)), P).
    basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P), P > 3/10.   % -> Dreepy

## Prize odds

Import Andrew Hedrick’s Worlds list in the CLI, then ask for both copies of Budew in the six Prizes.
In the browser, the same question is available from Andrew’s Worlds story, and the deck and card
terms are editable.

    import(andrew_worlds, 'data/decks/andrew-hedrick-worlds-2026.txt').
    finalize(andrew_worlds).
    prob(andrew_worlds, prizes, exactly(2, budew), P).  % 1525380/195938509 (0.78%)
    prob(andrew_worlds, prizes, in_prizes(budew), P).    % at least one copy

The model redraws until it keeps a seven with a Basic Pokémon, then deals six Prizes from the
remaining cards. An optional condition restricts the kept seven. For two Budew in a 60-card deck
and neither in the kept seven, both are Prized with probability `(6/53) × (5/52) = 15/1378`.
With one already in hand, the probability is zero.

    prob(andrew_worlds, prizes(not(in_hand(budew))), exactly(2, budew), P).
    prob(andrew_worlds, prizes(exactly(1, budew)), exactly(2, budew), P).

Prize events accept `in_prizes`, `at_least`, `at_most`, `exactly`, and Boolean combinations.
A condition with no possible kept hand makes the probability undefined. Racket evaluates these
odds as exact fractions. For Prize queries, including those with an additional hand condition,
the workspace compares the resolved request and the exact outcome against the proved Lean evaluator.
A “Checked by Lean” badge means the checker agreed on both the request and the fraction.
Pilots observe only the hand and board.

## Metrics and policies

    metric(boss_access, prob(raw_seven, in_hand(bosss_orders))).
    policy(balance, clause(boss, value(boss_access) >= 30/100),
                    clause(hammer, value(hammer_access) >= 35/100)).
    check(mine, balance).                   % clause by clause, with margins
    compare(riley, mine, balance).

## Opening turn under a pilot (exact)

    report(riley, on_the_draw, in_play(budew), reach_basic(budew)).
    prob(riley, on_the_draw_pad, in_play(dreepy), reach_basic_with_pad(dreepy), P).

`report` prints the question, seat, pilot, enabled and excluded effects, the
exact result and the disjoint first-success routes. Pilots, scenarios and
procedures are ordinary source in `lib/pilots.pdl`; copy and edit them:

    procedure(find(T), unless(in_play(T), try(bench_from_hand(T))),
                       unless(in_play(T), try(poffin(prefer(T), limit(1))))).
    pilot(mine_pilot(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)),
                         turn(1, find(T), unless(in_play(T), try(lillie), find(T)))).

Pilots read only the hand and the board; naming `in_deck`, `in_prizes` or an
action the scenario does not enable is an error.

## Several turns (estimates)

    simulate_compare(riley, dragapult_by_three, in_play(dragapult_ex),
        dragapult_with_recon, dragapult_recon_unused, 20000, 2026).

Seeded simulation; prints trials, seed and 95% Wilson intervals for each rate. Each turn gets two
measures: `at end of turn n` (the event holds when turn n ends) and `ever reached by turn n` (it held at some
observed moment up to then: after setup, after each own-turn draw, after each completed action, after each
individual Recon activation, and at turn end).

The paired difference reports the raw gain (b-c)/n (b = matched trials where only A succeeded, c = only B)
with the interval [Lb-Uc, Ub-Lc] built from exact two-sided 97.5% Clopper-Pearson intervals for b/n and c/n,
endpoints rounded outward. Each marginal interval misses with probability at most 2.5%, so the chance that
either misses is at most 5%: at least 95% pointwise coverage for a fixed checkpoint under independent trial
pairs (b and c need not be independent). One trial gives "uncertainty unavailable".

Turn three is the earliest possible Dragapult ex, and the simulator enforces evolution timing.

### Ultra Ball on turn one

    simulate(riley, on_the_play_ultra, in_play(budew),
        reach_basic_with_ultra(budew), 10000, 2026).

The shipped pilot starts Budew Active when it is in the kept seven and leaves the
Bench empty. Going first, it draws for turn, then tries a Budew from hand,
Buddy-Buddy Poffin, Poké Pad, and Ultra Ball in that order. It stops looking
once Budew is in play. `on_the_draw_ultra` uses the same available actions going second.

In your own pilot, use `try(ultra_ball(discard(prefer(basic_energy, not(budew)),
search(prefer(budew)))))`. The discard priority is applied twice to the other
cards in hand. Ultra Ball stays in hand if two cards do not match that priority
list or if the deck is empty. After paying, the pilot can take a matching Pokémon
from the live deck, including an Evolution or a Pokémon with a Rule Box. It can
choose `search(none)` to take nothing. The deck is shuffled after either outcome.
The model puts a found Pokémon into hand and assumes the quiet opponent observes
it without reacting. The pilot cannot use hidden deck contents or Prizes to decide
whether to pay. [Ultra Ball card text](https://www.pokemon.com/uk/pokemon-tcg/pokemon-cards/series/me01/131/)
and [search rules](https://professorprogram.pokemon.com/news/11473085).

In the browser, open **Examples** and choose the Andrew Budew versus Ultra Ball
comparison. It makes a temporary copy of Andrew's Worlds list, swaps one Budew for
one Ultra Ball, and compares exact kept-seven odds and separate turn-one estimates.
Open **Full report** for the pilot steps, enabled effects, trial counts and seeds.
Choose **Edit and rerun** to change the swap, target, play order or pilot in the
query editor, then press **Run**.

## Deck discovery

    discover(name, core(card, n)..., candidate(card, min, max)..., fill(card),
             objective(Term), baseline(deck), top(k)).

Ranks distinct legal lists among the evaluated candidates for an exact
objective (a metric expression or `opening(Scenario, Event, Pilot)`).

## What is and is not covered

Exact: raw/kept hands, Boolean events over card filters, and own-turn-1 play
with bench placement, Buddy-Buddy Poffin, Poké Pad and Lillie's Determination.
Estimated: turn play with Ultra Ball, evolution timing or Recon Directive.
Meowth ex's ability, Judge, attacks and an acting opponent remain outside the
model. A card can be legal and searchable while its effect is unmodeled.
`coverage` lists these distinctions. The 24-card Riley slice (`--catalog slice`)
has its own narrower coverage. Its
HP/attack data was checked against the Standard snapshot (one correction: Dunsparce
HP 60, no result changes).
