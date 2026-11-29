# Deck Lab workspace (UI prototype 2)

    ui/workspace/open.sh        # starts the bridge on http://127.0.0.1:4720/ and opens it

`server.py` serves the page and runs the existing Racket engine (`bin/pdl repl`, commit 9906f5a)
for every list check and every query. It only maps the editor text to the importer, reads the query's
structure to write its English, and formats the engine's own output. No probability is computed in the
browser. Prototype 1 is tagged `ui-prototype-1` (5f0fc9e).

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
