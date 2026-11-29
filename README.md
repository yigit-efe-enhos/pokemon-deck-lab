# Pokémon Deck Lab

Ask exact questions about a 60-card list: "going second, how often is Budew in
play after my first turn, and how much of that is the fourth Lillie's
Determination?" Written in Racket (tested with v9.3 CS). No network, no keys.

    make          # build
    make test     # 105 tests (about two minutes)
    make demo     # the whole tour, ~15 s
    ./bin/pdl repl                        # type queries yourself
    ./bin/pdl run examples/accepted.pdl   # the five accepted examples

## Your own Standard deck

The default catalog is a dated English Standard snapshot (20,776 printings, 4,463
card names, legality as of 2026-11-28; provenance in `data/catalog/COVERAGE.md`).
It is read from a committed file: no network at build or query time.

    ./bin/pdl check MYDECK.txt                 # import, finalize, legality, Basics and their opening odds
    ./bin/pdl repl --import MYDECK.txt=mine    # same, then keep asking questions about `mine`
    ./bin/pdl repl --catalog slice             # the 24-card Riley slice instead

`MYDECK.txt` is a normal tournament export, one row per card:

    4 Dreepy TWM 128
    3 Boss's Orders MEG 114
    9 Fire Energy MEE 10          % Basic Energy printings are interchangeable

Inside the REPL (`paste(mine).` then the lines, then `end.`, also works):

    import(mine, 'MYDECK.txt').   finalize(mine).   describe(mine).
    basic(C), in_deck(mine, C).                          % your Basics
    prob(mine, kept_seven, in_hand(budew), P).
    coverage(mine, on_the_draw, reach_basic(budew)).     % what the pilot can execute, and what is merely legal
    printings(dreepy).                                   % every printing and whether it is Standard-legal
    catalog_info.

A bare name with several printings is an error that lists the candidates; add
`SET number`. Every failing row is reported with its line, the reason and the fix.
Not-legal printings import into a draft but `finalize` refuses them. Known gaps:
the source lacks the `MEE` (Mega Evolution Energy) and `MEP` (Mega promo) sets, and
no banned list is encoded.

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

## Hand odds (exact fractions, percentages are display only)

    prob(mine, raw_seven, in_hand(bosss_orders), P).
    prob(mine, kept_seven, in_hand(budew), P).          % seven that holds a Basic
    prob(mine, raw_seven, at_least(2, crushing_hammer), P).
    prob(mine, draw(10), and(in_hand(budew), in_hand(dragapult_ex)), P).
    basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P), P > 3/10.   % -> Dreepy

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

Seeded simulation; prints trials, seed and 95% intervals. The paired
difference gets its own interval. Turn three is the earliest possible
Dragapult ex, and the simulator enforces evolution timing.

## Deck discovery

    discover(name, core(card, n)..., candidate(card, min, max)..., fill(card),
             objective(Term), baseline(deck), top(k)).

Ranks distinct legal lists among the evaluated candidates for an exact
objective (a metric expression or `opening(Scenario, Event, Pilot)`).

## What is and is not covered

Exact: raw/kept hands, Boolean events over card filters, and own-turn-1 play
with bench placement, Buddy-Buddy Poffin, Poké Pad and Lillie's Determination.
Estimated: multi-turn play with evolution and Recon Directive. Not modeled:
Ultra Ball, Meowth ex, Judge, attacks, an acting opponent; the reports list
them. A card can be legal and searchable while its effect is unmodeled; `coverage`
says which. The 24-card Riley slice (`--catalog slice`) is NOT Standard coverage; its
HP/attack data was checked against the Standard snapshot (one correction: Dunsparce
HP 60, no result changes).
