# Pokémon Deck Lab · Pokédex interface (direction B)

From the repository root, launch Direction B.

```sh
./ui/direction-b/open.sh
```

The launcher opens the **Chats** UI from this checkout and prints its URL. It reuses a verified Direction B server for this checkout or starts one on an available port. For a first session, follow [Using Deck Lab](USING_DECK_LAB.md).

`server.py` serves the page and forwards normal queries, term edits, and list checks to `bin/pdl explain`.
The legacy opening-turn Why? endpoint uses `bin/pdl repl`. The browser renders engine results.
Prototype 1 is tagged `ui-prototype-1` (5f0fc9e).

## Run the test suites

From the repository root, build the [pinned Lean checker](../../README.md#start-the-browser).
Use Python 3.9 or newer as `python3` on your `PATH`. The browser suites also need
Node.js with built-in `fetch` and Playwright with its Chromium browser. If
Playwright is installed elsewhere, set `PLAYWRIGHT` to its module directory.
Capture the launch URL so the suites that use a running preview reach this checkout.
The other suites start their own local servers from the same tree.

```sh
b_url=$(./ui/direction-b/open.sh)
(
  set -e
  make test
  python3 ui/tests/launcher.test.py
  for suite in ui/direction-b/tests/*.test.py; do python3 "$suite"; done
  for suite in ui/direction-b/tests/*.test.js; do node "$suite" "$b_url"; done
)
```

## Conversations

Run adds a question to the current conversation. The rail lists conversations, and **New chat**
opens another one. Earlier answers fold when a follow-up runs. Open one to inspect its saved
results, change an outlined term, or put its DSL back in the composer with **Edit and rerun**.
Returning to a chat restores its draft and reading position. Every run has its own evaluator
session, including follow-ups that use a temporary deck copy.

```sh
node ui/direction-b/tests/conversations.test.js "$b_url"
```

## Turn reports

Reports lead with the estimated or exact chance of reaching the goal. Comparable exact results
show the change in percentage points, calculated from the original fractions. Simulations
include trial counts and uncertainty. **Full report** opens the complete engine record for each
deck, including pilot steps, routes or simulation measures, and the seed for simulations.
The report reopens from the saved answer. A pre-upgrade report keeps its original engine text.

```sh
node ui/direction-b/tests/reports.test.js "$b_url"
```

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
shown. Only terms with a real alternative stay outlined; the deck term always has some (see Decks below).

From the same test shell at the repository root, run the engine and browser checks.

    raco test tests/explain.rkt
    node ui/direction-b/tests/stage.test.js "$b_url"

The baseline workspace recordings show the same query edits. [Budew to Dreepy](../workspace/demo/riley-budew-to-dreepy.webm) · [Seat, pilot target and board condition](../workspace/demo/opening-turn-scenario-pilot-edits.webm)

## Lean comparison in the workspace API

On a fresh checkout, follow the [root README’s checker setup](../../README.md#start-the-browser).
The workspace looks for `lean/.lake/build/bin/opening-eval` by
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
| `unsupported` | The requested observation or event is outside checker coverage, as with an opening-turn pilot query. |
| `unavailable` | The executable is missing or disabled, failed, timed out, or returned an invalid protocol reply. The original Racket result is preserved. |

For opening-hand queries, Racket sends the source event from the parsed, substituted DSL term alongside
the indexed event and printing flags it used for counting. Lean resolves names, card categories and
Trainer subtypes against the supplied printing catalog, checks each event selector against its flag
column, compiles the source operators and requires the resulting indexed event to match. It then builds
its own signature classes and counts the qualifying hands. Racket verifies the echo of the source,
catalog, indexed request and exact outcome before the UI can show **Checked by Lean**.
For a replay, write `replay.request` as one JSON line and pipe it to
`lean/.lake/build/bin/opening-eval workspace-json`. [Source and counting paths](../../lean/README.md#from-rileys-query-to-the-checker)

For a demonstration, choose Riley and the **Opening odds** example asking about two Items including
a Hammer. Its ten-card draw gives `525/53159` (0.99%). **Seven cards instead of ten** gives
`7/190` (3.68%). Each Hammer counts as both a Hammer and an Item. The dispatcher theorem
`WorkspaceRequest.evaluate_catalogDraw_sound` identifies the exact fraction with the share of
physical hands satisfying the decoded query on the supplied catalog. A genuine zero can
receive the badge when both evaluators compute zero and the structural checks pass.

The opening-hand proof starts from the typed source and supplied printing data.
DSL parsing, substitutions, term edits, imported quantities and catalog accuracy remain trusted.
For filters such as HP, Basic status and compound card filters, Racket supplies the matching printing
rows. The six-Prize evaluator keeps its existing proof from the indexed request and Basic keep condition,
including an optional event on the kept hand. The executable comparison also trusts JSON decoding,
Lean's compiler and runtime, the chosen checker executable and the workspace response assembly.

```sh
python3 ui/direction-b/tests/opening-check.test.py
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
| `unsupported` | `– Not checked by Lean`, only beside a probability answer | the observation or event is outside checker coverage |

A check is shown on the answer it was computed for. A probability cell shows it through `openingCheck`.
A probability inside a metric or arithmetic (`2 * prob(...)` → `392/885`) has no cell of its own, so it
gets an "Inside this answer" line with the inner `196/885`, and the panel says that only that part was
checked. When a term is edited the old check and its panel clear at once and a "Checking the new
answer" note stands in; the reply then rebuilds everything, and an open `Why?` stays open on the new
answer. Rapid edits keep the newest reply only.

```sh
node ui/direction-b/tests/lean-check.test.js   # starts its own servers: real checker, two wrong ones, a missing one
```

For an opening-hand probability, **Why?** opens **The counting** for that value,
including the answer’s saved deck source and resolved inputs. Opening requests
include the exact printing rows, selector flags, observation and event used by the checker. Name-only
selectors match canonical names. Tests such as HP, type, stage, Rule Box, and evolution predecessor
consult catalog data associated with printings, including inside Boolean selectors. The workspace names
the matching printings when such a selector is used in an opening probability or a deck count.
The automatic Basic requirement for kept hands is included in counting inputs.

## First visit: moments from real matches

A first visit opens on a gallery of moments (on a phone, on the **Queries** tab).
Pick a moment to read its question. **Match context and sources** opens the match
background and source links. In Andrew’s Ultra Ball story, choose whether to cut
the fourth Ultra Ball. The table compares exact odds in opening sevens kept
after mulligans and estimates of reaching Budew by the end of turn one. Open
**How the turn-one estimate was made** for the pilot and seed. **Edit and rerun**
puts the swap in the composer. After asking a follow-up, open the earlier
comparison in the same chat to revisit your choice and its evidence.

**Open as an editable question** starts a question about Budew in Andrew’s NAIC
opening hand. Change an outlined term to try another deck or card. **What
you’ve tried** keeps the answers you reach by changing that question.

Run `prob(andrew_worlds, prizes, exactly(2, budew), P).` in the query box or pick
**How rare is it for both Budew to be Prized?** under **Worlds moments** and press **Run the question**.
Racket and the Lean checker independently count this resolved query. **Why?** shows the exact
fraction and explains how six Prizes are dealt from the remainder after a Basic-containing seven.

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
    node ui/direction-b/tests/stories.test.js    # the whole journey in a browser (own server, real checker)

Engine side: `bin/pdl explain` accepts `decks` (`[{name, text, label?, note?}]`) and `deckChoices`; a
list that cannot be imported is skipped and reported as `deckIssues`.

### Source notes (read before trusting a list)

- The story lists are part of the example-deck collection; see "Example decks" below for what is and is
  not confirmed about every list.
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

    node ui/direction-b/tests/motion.test.js     # both modes, mid-introduction, persistence (own server)

## Two ways in, and decks

**First visit.** The Deck dropdown shows Riley’s example list. Choose **My deck** to paste a list.
On a phone, find the dropdown on the **List** tab. The **Queries** pane also has **Worlds moments**
and **Example decks**.

- **My deck** opens an editable list with the format in its placeholder. The
  player's text and name are saved on every keystroke, so a draft that is unfinished or invalid is
  recovered exactly as typed after a reload. The editor distinguishes readable rows from deck checks:
  60 cards, a Basic Pokémon, shared-name copy and special-card limits, and printing eligibility in the
  pinned catalog. The check reports unknown first tournament-eligible dates and the unverified ban list.
  A typo identified by set and number keeps the original source text and carries a structured correction
  with its row, original name, resolved name, and printing. The query composer also restores its draft
  after reload. A past answer's **Edit and rerun** puts its DSL into the composer.
- **Example decks** opens the collection. Picking a deck shows its read-only list, event,
  place and source, then focuses the query box and preserves any draft. Type your own
  question or open **Examples** to insert one for the selected deck.

**The deck dropdown** at the top of the editor (`DECK  Dragapult · Riley McKay ▾`) chooses what the
editor pane shows: *My deck* (the player's own text, editable) or any example deck (read-only). Choosing
an example never touches the player's text. Keyboard: arrows, Home/End, Enter, Escape, type-ahead.

**The deck inside a question.** Every question's deck term lists *my list* first, then every example
deck. Switching it changes only the deck: the rest of the question and the other choices stay, so the
effect of the deck alone is visible. A legitimate zero is shown as zero (Diego's Alakazam list holds no
Budew: 0.00%, checked by Lean) and a question with no solutions says `false`. *My list* follows the
editor live, even on a question asked earlier: ready, or shown but disabled with the reason (`empty`,
`28 of 60 cards`, `1 row the engine can't read`); a list pasted or finished afterwards becomes choosable
without asking again. Asking about an unusable list says why instead of "no deck named".

An example deck's id cannot be the player's list name (the field says so); an older saved list that used
one gets a `_mine` suffix, and an unmodified copy of the old built-in Riley sample is not treated as the
player's work. Engine side: `bin/pdl explain` takes `decks` with `lazy: true` (registered, imported only
when a query names them, so the whole collection costs nothing per question), `deckChoices` (order and
membership of the deck slot) and reports a list it cannot use as a disabled choice with its reason.

## Example decks

`data/collection.json` lists twelve sourced decks across nine archetypes (Dragapult, Alakazam
Dudunsparce, Crustle, Basic Box, N's Zoroark, Hydrapple, Slowking, Mega Excadrill, Raging Bolt Ogerpon);
the lists are in `data/decks/` (Riley's stays in `data/riley.txt`). Each has a name, archetype, player,
event, date, place and source link, and states two things separately:

| | meaning |
| --- | --- |
| **Card counts: confirmed** | Two pages on Limitless (the Worlds decklists page and that player's Limitless Labs page) agree on every card name and quantity, and it is 60 cards. Two views of one source: this guards against a parsing or page error, not a wrong registration. *Single source* is said when only one page was read (Riley's, and Andrew's NAIC list). |
| **Printings: unverified** | The sources omit the registered printings and often disagree on 2 to 8 cards per deck. Name-only counts combine all printings of that name. Filters on catalog fields such as HP can distinguish them, so those answers depend on the supplied printing rows. |

All twelve import and finalize on the supported catalog (every printing eligible, at least one Basic).

    python3 tools/fetch_collection.py            # rebuild the Worlds lists and the manifest (needs network once)
    python3 tools/fetch_collection.py --check    # compare with the committed files
    raco test tests/collection.rkt               # the collection against the catalog and the engine
    node ui/direction-b/tests/decks.test.js      # deck journeys on desktop and phone (own server)

Adding a deck is an entry in the tool's list (or, for a one-off, in `data/collection.json` with its file in
`data/decks/`); the dropdown, the grid, the menus and the tests pick it up.

## Examples: what can this language tell me about my deck?

**Examples** beside **Run** opens the question picker.
It leads with a relational query that returns several rows and groups the rest by what you want to know:
shared variables, opening-hand odds, expressions, the catalog, deck edits and legality, the opening turn,
simulations, coverage, discovery, metrics and policy comparisons, partial decks. Filter chips jump to any of
them. For each example the pane shows the **question** beside the **editable DSL** (variables colour-linked,
shared ones named), **what it needs**, **what you get**, and how it is labelled (exact odds, direct answer,
estimate, slow).

- **Insert into the query box** puts exactly that DSL in the box (Enter, or double-click, from the list too).
  Focus moves to the editable query, ready to run. The English description stays in the picker.
  A warning by the composer identifies a fallback deck or temporary copy when applicable.
  Successful answers offer **Run variation** buttons for changes that still apply to the query
  you ran. Each button runs its follow-up in the same chat and preserves your current draft.
- **Your deck.** *Ask about* in the picker starts on the deck you have selected in the deck dropdown. The
  examples were written for Riley's list; the picker rewrites the query *and the question* for the chosen
  deck (`riley` to `mine` or `diego_worlds`). The recorded result is only true for Riley's deck, so for
  another deck it is labelled "What Riley's deck gives (yours will differ)". If your own deck is not ready
  the picker says so and uses Riley's. Examples that name their own decks (Andrew's two lists) keep them.
- **Deck-changing examples run on a temporary copy.** A workspace run is its own evaluator session, so the
  `copy`/`remove`/`add` an example does is gone when the run ends. The picker says which copy it edits, your
  list in the editor and in storage is never touched, and if your deck is named like the example's copy the
  copy is renamed.
- **Command-line recipes** are their own section: seven terminal sessions (editing a fork, mixed printings,
  importing a file, pasting a list, a partial deck on the slice catalog, a metric, a policy). They are not one
  query, so they are not inserted; each shows what it needs and a **Copy command** that is the exact
  `./bin/pdl repl [--catalog slice] <<'PDL' ... PDL` to run from the project folder, with the session as
  recorded.

The data is `data/examples.json` (31 entries, with the result each recorded when it
was first executed, groups, `{deck}` question templates and the suggested changes). It does not depend on
the temporary inventory file. Add an entry and the picker, the chips and the tests pick it up.

    raco test tests/examples.rkt                 # all 24 workspace examples and all 7 recipes against this commit
    node ui/direction-b/tests/examples.test.js   # the picker, deck rewriting, temporary copies, recipes, all 24 in the browser

The **Andrew Budew versus Ultra Ball** comparison keeps Andrew's Worlds list and changes one card
in a temporary copy. It returns exact odds for the kept seven and two turn-one estimates, each
with a deck label, trial count and 95% Wilson interval. Open **Full report** for both seeds,
the actions each pilot attempts, other modeled effects and relevant effects outside the model.
Exact turn reports use this disclosure for the original fractions, routes and engine statistics.
A saved answer reopens with the report produced by that run.

`tests/examples.rkt` reruns every workspace example through the explainer the browser calls and compares status,
variables, exact rows, printed output and diagnostics with the recorded result; runs every recipe as the exact
copyable command; and checks that every suggested change is still a valid question. The browser test inserts
each example through the picker and runs it in the page, and fails if the reply differs or any Lean check
disagrees. Recorded timings differ run to run and are ignored.

## Deck identity and labels

A list revision is the alias plus the exact pasted text, so a row the engine cannot read, a typo or a comment
makes a new revision, and a revision is never merged with another because its card counts or answers match.
Every run reads the editor as it is when Run is pressed; a rerun never reuses an older revision's text. A run
whose list the engine did not use produces no answer and no revision.

Each opening check from `pdl explain` names the deck it was computed on (`deck`), so an answer, its Lean panel
and its footer are labeled with that deck even when one question names several. When Riley stands in because
the player's list is not ready, the answer says so. A seeded simulation shows its trial count and interval in the answer. **Full report** includes its
seed and the interval of each measure. Rows the importer read differently from the pasted text (a mistyped name
resolved from its set and number) are marked in the editor and noted with the answer; the text itself is never
edited. Questions that read HP or the Rule Box list the imported printings they matched.

    node ui/direction-b/tests/identity.test.js "$b_url"  # needs a running server and Playwright
