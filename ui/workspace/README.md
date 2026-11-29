# Deck Lab workspace (UI prototype 2)

    ui/workspace/open.sh        # starts the bridge on http://127.0.0.1:4720/ and opens it

`server.py` serves the page and runs the existing Racket engine (`bin/pdl repl`, commit 9906f5a)
for every list check and every query. It only maps the editor text to the importer, reads the query's
structure to write its English, and formats the engine's own output. No probability is computed in the
browser. Prototype 1 is tagged `ui-prototype-1` (5f0fc9e).
