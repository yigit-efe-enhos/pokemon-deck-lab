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
