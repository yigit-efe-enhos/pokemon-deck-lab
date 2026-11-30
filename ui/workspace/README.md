# Deck Lab workspace (UI prototype 2)

    ui/workspace/open.sh        # starts the bridge on http://127.0.0.1:4720/ and opens it

`server.py` serves the page and forwards normal queries and term edits to `bin/pdl explain`.
List checks and the legacy Why? endpoint use `bin/pdl repl`. The browser renders engine results.
Prototype 1 is tagged `ui-prototype-1` (5f0fc9e).

## Query animation (v5)

Every query in the console is shown as three rows: the query, each term's meaning in query order,
and the English sentence. The engine writes the description: `bin/pdl explain` (src/explain.rkt)
parses the query with source spans, gives every meaningful occurrence a stable id (its path in the
parse tree), an English phrase and its legal alternatives, composes the sentence from the same ids,
and binds output variables to the evaluated values (exact fractions; percentages are display only).
`stage.js` measures the rendered characters and animates them; it knows no query form.

Hover or focus an outlined term (or tap it) to see its choices; arrow keys browse, Enter selects,
Escape closes. A choice is re-validated by the engine against the alternatives it offered, applied
to that occurrence, and evaluated; rapid choices are resent together and only the newest reply is
shown. Only terms with a real alternative stay outlined: with only one list in the session the deck
name has none, so name the editor list something other than `riley` to make the deck switchable.

    ui/workspace/open.sh                          # restart an older server first: it lacks /api/explain
    raco test tests/explain.rkt                   # engine side: every form in examples/*.pdl and more
    node ui/workspace/tests/stage.test.js         # browser checks against the running server (Playwright)

Recordings: `demo/riley-budew-to-dreepy.webm` (28.48% → 51.38%) and
`demo/opening-turn-scenario-pilot-edits.webm` (prob/5: seat, pilot target and board condition edits).

## Lean comparison in the workspace API

Build the optional checker with `cd lean && lake build opening-eval`. See the Lean README for
toolchain and dependency setup. The workspace looks for `lean/.lake/build/bin/opening-eval` by
default. Set `PDL_OPENING_EVAL` before starting the server to use a different executable. An empty
value disables comparison. [Lean build instructions](../../lean/README.md)

`POST /api/explain` returns `result.openingChecks` for executed queries. Each opening probability
has a check ID, its observation and event, and the exact Racket outcome. When a row binds that
probability directly, its cell includes the ID as `openingCheck`. Probabilities evaluated inside
metrics appear as their own checks. Arithmetic, comparisons, and policy results have their own
ordinary Racket values.

| Check status | Meaning |
| --- | --- |
| `agreement` | The parsed requests match and both evaluators return the same exact rational or typed error. |
| `disagreement` | The parsed request or the exact outcome differs. The API includes both outcomes and the sent request and checker echo under `replay`. |
| `unsupported` | The query yielded no checkable opening-hand probability, as with an opening-turn pilot query. |
| `unavailable` | The executable is missing or disabled, failed, timed out, or returned an invalid protocol reply. The original Racket result is preserved. |

The checker runs on the same printing quantities and selector flags that Racket used, and builds its
own signature classes. Lean serializes the quantities, flags, observation, and event from its
parsed request. Racket compares the decoded structures with ordered arrays and compares exact
rationals before rounding display values. To replay a disagreement, write `replay.request` as one
JSON line and pipe it to `lean/.lake/build/bin/opening-eval workspace-json`.

`Eval.run_eq_spec` covers the Lean evaluator from resolved inputs to an exact result. Racket still
supplies the parsed query, any applied term edits, deck import and printing resolution, catalog
facts and selector matches, and the compiled event and keep condition. The comparison checks
transport identity for the resolved request. The two parsers, the Lean compiler and runtime,
the choice of executable, and the workspace response assembly remain trusted.

```sh
python3 ui/workspace/tests/opening-check.test.py
```

The HTTP tests start local workspace servers and exercise the browser's `/api/explain` route with
the compiled checker and with deliberately mismatching and unavailable checkers.

## Lean check in the answer display

`check.js` turns `result.openingChecks` into what the player sees, beside the answer each check covers:

| Status | Beside the exact value | Details (`Why?`) |
| --- | --- | --- |
| `agreement` | quiet `✓ Checked by Lean` (`Lean agrees` for a shared typed error) | what was checked in plain English, the exact fraction, and that Lean independently counted the qualifying hands for the deck and conditions the engine supplied; technical detail one level deeper |
| `disagreement` | `! Lean disagrees`, plus a full-border alert that is visible without opening anything | both outcomes; when the fractions agree but the requests differ, what differed (card groups, event, observation, deck rows) and the request to replay |
| `unavailable` | `– Lean check unavailable` | why (not built, disabled, failed, timed out, unreadable reply); the engine's result is shown as usual |
| `unsupported` | `– Not checked by Lean`, only beside a probability answer | the question is not an opening-hand probability, so there is no check |

A check is shown on the answer it was computed for. A probability cell shows it through `openingCheck`.
A probability inside a metric or arithmetic (`2 * prob(...)` → `392/885`) has no cell of its own, so it
gets an "Inside this answer" line with the inner `196/885`, and the panel says that only that part was
checked. When a term is edited the old check and its panel clear at once and a "Checking the new
answer" note stands in; the reply then rebuilds everything, and an open `Why?` stays open on the new
answer. Rapid edits keep the newest reply only.

```sh
node ui/workspace/tests/lean-check.test.js   # starts its own servers: real checker, two wrong ones, a missing one
```

The older binomial explanation is still available as `Show the counting`.

## First visit: moments from real matches

A first visit opens on a gallery of moments (on a phone, on the Queries tab). Picking one adds a story
card to the transcript: what happened, with its source links and timestamped footage, and a box
**What we can ask** that says exactly what the question does and does not cover (the Andrew story is
about Prize cards; the question runs on the opening seven). **Run the question** runs it on the
ordinary path (`/api/explain`, the Racket engine, the Lean check) in the animated query workspace.
Every outlined part can then be changed; **What you've tried** keeps each answer reached.

The player's own list is never touched. Story runs go to the engine with their own named lists
(`decks`), so they do not use the editor's revisions or its issue strip. **Try it on my list** reruns
the same question (same card, same hand) on the editor's list, offered only once the engine has
accepted exactly that text. The list also appears as a choice in the deck slot ("my list"). Typing a
story list's name in the console works too (`prob(andrew_worlds, kept_seven, in_hand(budew), P).`).

### Adding a moment is data

`data/stories.json` holds the decks (registered lists in `data/decks/`) and stories. A step is a DSL
question with slots, `"prob({deck}, kept_seven, in_hand({card}), P)."`, a starting binding, a
`moment` (kicker, paragraphs each with sources, and the distinction), and `expect` rows
(`bind`, exact `fraction`, rounded `percent`). `tests/stories.rkt` runs every `expect` row through the
real query path, checks that every list imports as 60 legal cards, and that each moment keeps its own
sources. The workspace needs no code change.

    raco test tests/stories.rkt                  # the data against the engine
    node ui/workspace/tests/stories.test.js      # the whole journey in a browser (own server, real checker)

Engine side: `bin/pdl explain` accepts `decks` (`[{name, text, label?, note?}]`) and `deckChoices`; a
list that cannot be imported is skipped and reported as `deckIssues`.

### Source notes (read before trusting a list)

- The three lists were read from the sources named in `data/stories.json` and each file's header.
  Both Limitless sites agree on every name and count for the two Worlds lists, but show different
  printings (for example Dreepy `TWM 128` against `ASC 158`). Neither page says its printings are the
  ones registered at the event, so printings are as displayed and only names and counts are relied on.
- Andrew's NAIC and Worlds lists differ in four cards, not two: Budew 1 to 2 and Ultra Ball 4 to 3, and
  also Psychic Energy 4 to 3 and Darkness Energy 2 to 3. The energy swap does not change any kept-seven
  Budew or Ultra Ball probability (those depend only on deck size, copies and Basic Pokémon).
- The Prize-card moment (both of Andrew's Budew Prized in Game 2 of the final) comes from the TCMG
  report. The PokeDojo recap agrees Andrew took no Prizes that game and won by deck-out.
- Brent's missing Poffin is Round 3, Game 2 (PokeDojo); Oscar Madsen chose to go second. The semifinal
  against Andrew is a different match.
- Footage timestamps are PokeDojo's; the three videos are the official 2026 Worlds broadcasts.
- The PokéBeach article could not be read (it sits behind a JavaScript challenge), so it is linked as
  further reading only; the list changes are verified from the lists themselves.

## Animate explanations

The switch in the header controls the step-by-step motion for every query: story questions, deck and
card switches, and the player's own queries. On a first visit it follows the device's reduced-motion
setting (and keeps following it, live, until the player chooses). Once the player changes the switch,
that choice is stored (`localStorage` key `dl.animate`) and wins over the device from then on; an
earlier "Reduce motion" tick counts as a choice.

With it off, the query, the final sentence, the result and the Lean check appear as soon as the engine
answers. There is no intermediate row, no arrows drawing in, no highlight sweep and no room reserved for
them (the sentence sits close under the query). Editable terms keep their outline and arrow and work by
hover, keyboard and touch. Turning it off during an introduction settles that introduction at once;
turning it on makes the next query animate, even one that was animated before.

    node ui/workspace/tests/motion.test.js       # both modes, mid-introduction, persistence (own server)
